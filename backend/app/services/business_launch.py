"""Launch price of the business plans and the free boost, once per business."""

from __future__ import annotations

from calendar import monthrange
from datetime import date, datetime, time, timedelta, timezone

from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..models.business import BusinessProfile, BusinessPurchase
from ..models.user import User
from ..schemas.business import BusinessFreeBoost, BusinessLaunchItem, BusinessLaunchOffer, BusinessLaunchPrice
from . import apple_iap_service, business_claims
from .business_plans import ZURICH, _aware, billing_period, business_product_ids, now_utc


FREE_BOOST_DAYS = 3

# Constants on purpose: a change of a price is a reviewed commit. The amounts are the prices of the offer codes in
# App Store Connect and must be the same there. The app shows them only where the storefront and its currency match.
PERCENT = {"month": 80, "year": 90}
_CODES = {
    "sweezy_business_pro_monthly": "START80PRO",
    "sweezy_business_pro_yearly": "START90PROYEAR",
    "sweezy_business_max_monthly": "START80BIZ",
    "sweezy_business_max_yearly": "START90BIZYEAR",
}
_AMOUNTS = {
    "CHF": ("3.80", "19.00", "5.80", "29.00"),
    "EUR": ("3.99", "19.99", "5.99", "29.99"),
    "USD": ("3.99", "19.99", "5.99", "29.99"),
}
# Storefronts whose price is set by hand in App Store Connect. The Ukrainian App Store charges in US dollars.
# Others (Poland, Czechia, United Kingdom ...) need the amount in their own currency from App Store Connect first.
_STOREFRONTS = {
    "CHF": ("CHE",),
    "EUR": (
        "DEU", "AUT", "BEL", "BGR", "HRV", "CYP", "EST", "FIN", "FRA", "GRC", "IRL", "ITA",
        "LVA", "LTU", "LUX", "MLT", "NLD", "PRT", "SVK", "SVN", "ESP",
    ),
    "USD": ("UKR",),
}
# product id -> (code, storefront -> (amount, currency))
OFFERS = {
    product_id: (code, {
        storefront: (_AMOUNTS[currency][index], currency)
        for currency, storefronts in _STOREFRONTS.items()
        for storefront in storefronts
    })
    for index, (product_id, code) in enumerate(_CODES.items())
}


# MARK: - Launch price


def _midnight(day: date) -> datetime:
    return datetime.combine(day, time.min, tzinfo=ZURICH).astimezone(timezone.utc)


def _two_months_after(day: date) -> date:
    year, month = (day.year, day.month + 2) if day.month <= 10 else (day.year + 1, day.month - 10)
    return date(year, month, min(day.day, monthrange(year, month)[1]))


def _days(period: str) -> tuple[date, date]:
    """First and last day on which the price is shown. The yearly end moves with the start, the monthly one is fixed."""
    settings = get_settings()
    first = settings.BUSINESS_LAUNCH_STARTS_ON
    if period == "year":
        return first, first + timedelta(days=settings.BUSINESS_LAUNCH_YEARLY_DAYS - 1)
    return first, settings.BUSINESS_LAUNCH_MONTHLY_ENDS_ON


def window_problem(period: str) -> str | None:
    first, last = _days(period)
    if last < first:
        return f"The {period} offer ends on {last} before it starts on {first}"
    if last >= _two_months_after(first):
        return f"The {period} offer from {first} to {last} is shown for more than two months (PBV Art. 16)"
    return None


def launch_window(period: str) -> tuple[datetime, datetime] | None:
    """Start and end of the offer. None if the dates in the settings are not allowed: then it is never shown."""
    if window_problem(period):
        return None
    first, last = _days(period)
    return _midnight(first), _midnight(last + timedelta(days=1))


def settings_problems() -> list[str]:
    """For the log at startup: the server runs, but what these settings turn on stays hidden."""
    settings = get_settings()
    problems = []
    if settings.BUSINESS_LAUNCH_OFFER_ENABLED:
        problems += [problem for period in PERCENT if (problem := window_problem(period))]
        if not apple_iap_service.is_configured():
            problems.append("The launch offer needs the APPLE_IAP_* settings")
    if settings.FREE_CLAIM_HASH_KEY and not business_claims.is_configured():
        problems.append("FREE_CLAIM_HASH_KEY is shorter than 32 bytes")
    return problems


def launch_offer(db: Session, profile: BusinessProfile, now: datetime | None = None) -> BusinessLaunchOffer | None:
    settings = get_settings()
    if not settings.BUSINESS_LAUNCH_OFFER_ENABLED or not apple_iap_service.is_configured():
        return None
    now = now or now_utc()
    items = []
    for product_id, (code, prices) in OFFERS.items():
        period = billing_period(product_id) or ""
        window = launch_window(period)
        if product_id not in business_product_ids() or window is None or not window[0] <= now < window[1]:
            continue
        items.append(BusinessLaunchItem(
            product_id=product_id,
            code=code,
            percent=PERCENT[period],
            ends_at=window[1],
            redeem_url=(
                "https://apps.apple.com/redeem"
                f"?ctx=offercodes&id={settings.APPLE_IAP_APP_APPLE_ID}&code={code}"
            ),
            prices={
                storefront: BusinessLaunchPrice(amount=amount, currency=currency)
                for storefront, (amount, currency) in prices.items()
            },
        ))
    if not items:
        return None
    # Codes are for new subscribers only, and a business that had its free days before is not new.
    bought = db.scalar(select(BusinessPurchase.id).where(
        BusinessPurchase.business_user_id == profile.user_id, BusinessPurchase.kind == "plan"
    ).limit(1))
    if bought or business_claims.trial_used(db, profile):
        return None
    return BusinessLaunchOffer(items=items)


# MARK: - Free boost


def _free_boost_configured() -> bool:
    return business_claims.is_configured() and apple_iap_service.is_configured()


def free_boost(profile: BusinessProfile) -> BusinessFreeBoost:
    if profile.free_boost_used_at is not None:
        state = "used"
    elif not _free_boost_configured():
        state = "unavailable"
    else:
        state = "available" if profile.status == "approved" else "needs_approval"
    return BusinessFreeBoost(
        days=FREE_BOOST_DAYS, state=state, contact_required=not business_claims.has_contact(profile)
    )


def _error(status: int, code: str, **extra) -> HTTPException:
    return HTTPException(status_code=status, detail={"code": code, **extra})


def _check_claim(profile: BusinessProfile | None) -> BusinessProfile:
    if profile is None:
        raise _error(404, "business_profile_required")
    if profile.status != "approved":
        raise _error(409, "business_not_approved")
    if profile.free_boost_used_at is not None:
        raise _error(409, "business_free_boost_used")
    if not _free_boost_configured():
        raise _error(503, "free_boost_unavailable")
    if not business_claims.has_contact(profile):
        raise _error(409, "business_contact_required", required_one_of=["uid_number", "phone"])
    return profile


def claim_free_boost(db: Session, user: User, signed_app_transaction: str) -> BusinessProfile:
    _check_claim(db.get(BusinessProfile, user.id))
    try:
        app = apple_iap_service.verify_app_transaction(signed_app_transaction)
    except apple_iap_service.AppleIAPNotConfigured as exc:
        raise _error(503, "free_boost_unavailable") from exc
    except apple_iap_service.AppleIAPError as exc:
        raise _error(422, "app_transaction_invalid") from exc
    apple = business_claims.apple_key(app.receiptType.value if app.receiptType else None, app.appTransactionId)
    if apple is None:
        raise _error(422, "app_transaction_invalid")

    # Locked only now: the check above can wait for Apple. Things may have changed meanwhile, so look again.
    profile = _check_claim(db.get(BusinessProfile, user.id, with_for_update=True, populate_existing=True))
    now = now_utc()
    try:
        business_claims.claim_free_boost(db, business_claims.identity_keys(profile) | {apple}, now)
        profile.boost_until = max(filter(None, (_aware(profile.boost_until), now))) + timedelta(days=FREE_BOOST_DAYS)
        profile.free_boost_used_at = now
        db.add(profile)
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        # Which of the marks was known stays our secret.
        raise _error(409, "business_free_boost_used") from exc
    db.refresh(profile)
    return profile
