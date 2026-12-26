from __future__ import annotations

import math
import uuid
from dataclasses import asdict, dataclass
from datetime import date, datetime, timedelta, timezone
from typing import Any
from zoneinfo import ZoneInfo

from appstoreserverlibrary.models.OfferDiscountType import OfferDiscountType
from appstoreserverlibrary.models.OfferType import OfferType
from fastapi import HTTPException
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.database import insert_missing
from ..models.business import BusinessAIUsage, BusinessProfile, BusinessPurchase, BusinessReview, BusinessStatDaily
from ..models.user import User
from . import business_claims
from .apple_iap_service import account_is_active


PLANS = ("free", "pro", "business")
BOOST_DAYS = 7
ZURICH = ZoneInfo("Europe/Zurich")

BUSINESS_KINDS = ("business", "specialist", "club")
BUSINESS_CATEGORIES = (
    "beauty",
    "food",
    "health",
    "legal",
    "translation",
    "finance",
    "education",
    "it",
    "repair",
    "cleaning",
    "moving",
    "auto",
    "retail",
    "events",
    "community",
    "other",
)
# Guide / checklist topics → business categories that help with that step.
CONTEXT_TOPICS: dict[str, tuple[str, ...]] = {
    "documents": ("translation", "legal"),
    "legal": ("legal", "translation"),
    "finance": ("finance",),
    "taxes": ("finance",),
    "housing": ("moving", "repair", "cleaning"),
    "health": ("health",),
    "work": ("education", "it", "legal"),
    "education": ("education",),
    "language": ("education", "translation"),
    "family": ("education", "health"),
    "transport": ("auto",),
    "community": ("community", "events"),
}
STAT_METRICS = ("view", "call", "website", "route", "message", "booking", "offer", "share")
PLAN_RANK = {"free": 0, "pro": 1, "business": 2}


@dataclass(frozen=True)
class PlanLimits:
    services: int
    offers: int
    quick_replies: int
    stats_days: int
    documents: bool
    ai_receptionist: bool
    team_members: int


PLAN_LIMITS: dict[str, PlanLimits] = {
    "free": PlanLimits(services=3, offers=0, quick_replies=5, stats_days=7, documents=False, ai_receptionist=False, team_members=0),
    "pro": PlanLimits(services=20, offers=5, quick_replies=50, stats_days=90, documents=True, ai_receptionist=False, team_members=0),
    "business": PlanLimits(services=50, offers=20, quick_replies=50, stats_days=365, documents=True, ai_receptionist=True, team_members=10),
}


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime | None) -> datetime | None:
    if value is None:
        return None
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def effective_plan(profile: BusinessProfile | None) -> str:
    if profile is None or profile.plan not in PLAN_RANK or profile.plan == "free":
        return "free"
    expires = _aware(profile.plan_expires_at)
    if expires is None or expires <= now_utc():
        return "free"
    return profile.plan


def limits_for(profile: BusinessProfile | None) -> PlanLimits:
    return PLAN_LIMITS[effective_plan(profile)]


def limits_dict(plan: str) -> dict[str, Any]:
    return asdict(PLAN_LIMITS[plan])


def is_boosted(profile: BusinessProfile) -> bool:
    until = _aware(profile.boost_until)
    return until is not None and until > now_utc()


def require_plan(profile: BusinessProfile, minimum: str) -> None:
    if PLAN_RANK[effective_plan(profile)] < PLAN_RANK[minimum]:
        raise HTTPException(
            status_code=402,
            detail={"code": "business_plan_required", "required_plan": minimum},
        )


def ranking_key(profile: BusinessProfile) -> tuple:
    """Higher sorts first: sponsored, paid plan, verified, then a review-weighted score."""
    rating = profile.average_rating or 0.0
    score = rating * math.log1p(profile.review_count or 0)
    updated = _aware(profile.updated_at) or datetime.min.replace(tzinfo=timezone.utc)
    return (
        is_boosted(profile),
        PLAN_RANK[effective_plan(profile)],
        bool(profile.is_verified),
        score,
        updated,
    )


def record_stat(db: Session, business_user_id: str, metric: str, *, day: date | None = None) -> None:
    day = day or now_utc().date()
    for _ in range(2):
        row = db.execute(
            select(BusinessStatDaily).where(
                BusinessStatDaily.business_user_id == business_user_id,
                BusinessStatDaily.day == day,
                BusinessStatDaily.metric == metric,
            ).with_for_update()
        ).scalar_one_or_none()
        if row is None:
            db.add(BusinessStatDaily(business_user_id=business_user_id, day=day, metric=metric, count=1))
        else:
            row.count += 1
        try:
            db.commit()
            return
        except IntegrityError:
            # A concurrent request created today's counter first; retry as an update.
            db.rollback()


def refresh_rating(db: Session, business_user_id: str) -> None:
    profile = db.get(BusinessProfile, business_user_id)
    if profile is None:
        return
    average, count = db.execute(
        select(func.avg(BusinessReview.rating), func.count(BusinessReview.id)).where(
            BusinessReview.business_user_id == business_user_id,
            BusinessReview.status == "published",
        )
    ).one()
    profile.review_count = int(count or 0)
    profile.average_rating = round(float(average), 1) if average is not None else None
    db.add(profile)


# MARK: - Apple In-App Purchases


OTHER_ACCOUNT = "business_purchase_other_account"


class BusinessPurchaseError(RuntimeError):
    def __init__(self, message: str, *, code: str | None = None) -> None:
        super().__init__(message)
        self.code = code


def business_product_ids() -> set[str]:
    return set(get_settings().parsed_apple_business_product_ids())


def is_business_product(product_id: str | None) -> bool:
    return bool(product_id) and product_id in business_product_ids()


def product_effect(product_id: str) -> tuple[str, str | None]:
    """Returns (purchase kind, plan) for a configured business product."""
    if "boost" in product_id:
        return "boost", None
    if "_max_" in product_id:
        return "plan", "business"
    if "_pro_" in product_id:
        return "plan", "pro"
    raise BusinessPurchaseError("Unknown business product")


def _from_ms(value: int | None) -> datetime | None:
    if value is None:
        return None
    return datetime.fromtimestamp(value / 1000, tz=timezone.utc)


def billing_period(product_id: str | None) -> str | None:
    for ending, period in (("_monthly", "month"), ("_yearly", "year")):
        if product_id and product_id.endswith(ending):
            return period
    return None


def _environment(decoded: Any) -> str | None:
    return decoded.environment.value if decoded.environment else getattr(decoded, "rawEnvironment", None)


def _offer(decoded: Any) -> str | None:
    if getattr(decoded, "offerDiscountType", None) == OfferDiscountType.FREE_TRIAL:
        return "trial"
    return "launch" if getattr(decoded, "offerType", None) == OfferType.OFFER_CODE else None


def _replaces_plan(profile: BusinessProfile, plan: str, same_subscription: bool, purchased_at: datetime | None, expires_at: datetime) -> bool:
    current = _aware(profile.plan_expires_at)
    if same_subscription:
        carried = _aware(profile.plan_purchased_at)
        if carried is not None and purchased_at is not None:
            # The later purchase counts, not the later end: an upgrade from a year to a month ends earlier.
            return purchased_at > carried
        return current is None or expires_at >= current
    # Another subscription: late news about an old one changes nothing, and nobody loses a better plan.
    if expires_at <= now_utc():
        return False
    if effective_plan(profile) == "free":
        return True
    if profile.plan_source == "apple":
        return (PLAN_RANK[plan], expires_at) >= (PLAN_RANK[profile.plan], current)
    return PLAN_RANK[plan] >= PLAN_RANK[profile.plan]


def _apply_plan(profile: BusinessProfile, plan: str, decoded: Any, renewal: Any, *, refunded: bool) -> None:
    purchased_at = _from_ms(getattr(decoded, "purchaseDate", None))
    carried = _aware(profile.plan_purchased_at)
    same_subscription = (
        profile.plan_source == "apple"
        and profile.plan_original_transaction_id is not None
        and profile.plan_original_transaction_id == decoded.originalTransactionId
    )
    if refunded or bool(getattr(decoded, "isUpgraded", False)):
        # Only the transaction that carries the plan (or a newer one) can end it, an older one cannot.
        if same_subscription and (carried is None or purchased_at is None or purchased_at >= carried):
            profile.plan_expires_at = min(filter(None, (_aware(profile.plan_expires_at), now_utc())))
            profile.plan_purchased_at = purchased_at or carried
        return
    # Apple keeps the plan running for some days while it retries a failed payment.
    ends = (_from_ms(decoded.expiresDate), _from_ms(getattr(renewal, "gracePeriodExpiresDate", None)))
    if ends[0] is None:
        return
    expires_at = max(filter(None, ends))
    if _replaces_plan(profile, plan, same_subscription, purchased_at, expires_at):
        profile.plan = plan
        profile.plan_expires_at = expires_at
        profile.plan_source = "apple"
        profile.plan_original_transaction_id = decoded.originalTransactionId
        profile.plan_product_id = decoded.productId
        profile.plan_offer = _offer(decoded)
        profile.plan_purchased_at = purchased_at
    elif same_subscription and purchased_at is not None and purchased_at == carried:
        # The app sends the same transaction at every start, without the grace period that Apple told us about.
        profile.plan_expires_at = max(filter(None, (_aware(profile.plan_expires_at), expires_at)))


def apply_business_transaction(
    db: Session,
    user: User,
    decoded: Any,
    renewal: Any | None = None,
    *,
    refund_reversed: bool = False,
) -> BusinessProfile:
    """Applies a verified App Store transaction for a business product to the user's profile.

    `refund_reversed` is only for Apple's own REFUND_REVERSED notification, never for what an app sends.
    """
    settings = get_settings()
    if decoded.bundleId != settings.APPLE_IAP_BUNDLE_ID:
        raise BusinessPurchaseError("Apple transaction bundle does not match")
    if not is_business_product(decoded.productId):
        raise BusinessPurchaseError("Unknown business product")
    if not decoded.transactionId:
        raise BusinessPurchaseError("Apple transaction identifiers are missing")
    kind, plan = product_effect(decoded.productId)
    token = str(uuid.UUID(decoded.appAccountToken)) if decoded.appAccountToken else None
    is_buyer = token == str(uuid.UUID(user.id))
    # A subscription outlives a deleted account and goes to the one its buyer uses now. A boost does not:
    # the deletion also erased the record that it was used, so it could be started again and again.
    if token and not is_buyer and (kind == "boost" or account_is_active(db, token)):
        raise BusinessPurchaseError("Apple purchase belongs to another Sweezy account", code=OTHER_ACCOUNT)
    # Locked: the app and Apple often report the same purchase at the same moment.
    profile = db.get(BusinessProfile, user.id, with_for_update=True, populate_existing=True)
    if profile is None:
        raise BusinessPurchaseError("Business profile required")

    purchase = db.execute(
        select(BusinessPurchase).where(BusinessPurchase.transaction_id == decoded.transactionId)
    ).scalar_one_or_none()
    linked = [purchase] if purchase else []
    if not is_buyer and decoded.originalTransactionId:
        # Every renewal has a new id: the account that has the subscription keeps those too.
        linked += db.execute(
            select(BusinessPurchase).where(BusinessPurchase.original_transaction_id == decoded.originalTransactionId)
        ).scalars().all()
    others = [row for row in linked if row.business_user_id != user.id]
    if any(account_is_active(db, row.business_user_id) for row in others):
        raise BusinessPurchaseError("Apple purchase is already linked to another business", code=OTHER_ACCOUNT)
    for row in others:
        row.business_user_id = user.id

    environment = _environment(decoded)
    is_new = purchase is None
    if purchase is None:
        purchase = BusinessPurchase(
            business_user_id=user.id,
            product_id=decoded.productId,
            kind=kind,
            transaction_id=decoded.transactionId,
            original_transaction_id=decoded.originalTransactionId,
            environment=environment,
            expires_at=_from_ms(decoded.expiresDate) if kind == "plan" else None,
        )
        db.add(purchase)

    refunded = _from_ms(getattr(decoded, "revocationDate", None)) is not None and not refund_reversed
    if refund_reversed:
        purchase.revoked_at = None
        business_claims.forget_refund(db, environment, decoded.transactionId)
    elif refunded:
        purchase.revoked_at = _aware(purchase.revoked_at) or _from_ms(decoded.revocationDate)
        business_claims.remember_refund(db, environment, decoded.transactionId)
    elif purchase.revoked_at is not None or business_claims.was_refunded(db, environment, decoded.transactionId):
        # A copy that was signed before the refund. It still passes the signature check, but gives nothing.
        purchase.revoked_at = _aware(purchase.revoked_at) or now_utc()
        db.commit()
        db.refresh(profile)
        return profile

    if kind == "plan":
        _apply_plan(profile, plan or "free", decoded, renewal, refunded=refunded)
        if is_new and not refunded and _offer(decoded) == "trial":
            business_claims.record_trial(
                db, profile, business_claims.apple_key(environment, getattr(decoded, "appTransactionId", None))
            )
    elif purchase.expires_at is None and not refunded:
        start = max(filter(None, (_aware(profile.boost_until), now_utc())))
        profile.boost_until = start + timedelta(days=BOOST_DAYS)
        purchase.expires_at = profile.boost_until
    db.add(profile)
    db.commit()
    db.refresh(profile)
    return profile


def note_refund_without_account(db: Session, decoded: Any, *, refund_reversed: bool) -> None:
    """The buyer deleted the Sweezy account first. A new account must not start the refunded plan again."""
    if not decoded.transactionId:
        return
    if refund_reversed:
        business_claims.forget_refund(db, _environment(decoded), decoded.transactionId)
    elif getattr(decoded, "revocationDate", None) is not None:
        business_claims.remember_refund(db, _environment(decoded), decoded.transactionId)


# MARK: - Monthly limit of automatic AI answers


def _ai_month() -> str:
    return now_utc().astimezone(ZURICH).strftime("%Y-%m")


def ai_replies_used(db: Session, business_user_id: str) -> int:
    row = db.get(BusinessAIUsage, (business_user_id, _ai_month()), populate_existing=True)
    return row.replies if row else 0


def take_ai_reply(db: Session, business_user_id: str) -> str | None:
    """Counts one automatic answer and returns its month, or None when the month's limit is reached.

    The check and the count are one statement, so two messages at the same moment cannot both take the last one.
    """
    month = _ai_month()
    insert_missing(db, BusinessAIUsage, [{"business_user_id": business_user_id, "month": month, "replies": 0}])
    taken = db.execute(
        update(BusinessAIUsage)
        .where(
            BusinessAIUsage.business_user_id == business_user_id,
            BusinessAIUsage.month == month,
            BusinessAIUsage.replies < get_settings().BUSINESS_AI_REPLIES_PER_MONTH,
        )
        .values(replies=BusinessAIUsage.replies + 1)
        .execution_options(synchronize_session=False)
    ).rowcount
    db.commit()
    return month if taken else None


def give_back_ai_reply(db: Session, business_user_id: str, month: str) -> None:
    db.execute(
        update(BusinessAIUsage)
        .where(
            BusinessAIUsage.business_user_id == business_user_id,
            BusinessAIUsage.month == month,
            BusinessAIUsage.replies > 0,
        )
        .values(replies=BusinessAIUsage.replies - 1)
        .execution_options(synchronize_session=False)
    )
    db.commit()


def resolve_business_purchase_user(db: Session, decoded: Any) -> User | None:
    original_id = getattr(decoded, "originalTransactionId", None)
    if original_id:
        purchase = db.execute(
            select(BusinessPurchase).where(BusinessPurchase.original_transaction_id == original_id).limit(1)
        ).scalar_one_or_none()
        if purchase:
            return db.get(User, purchase.business_user_id)
    token = getattr(decoded, "appAccountToken", None)
    if token:
        try:
            user = db.get(User, str(uuid.UUID(token)))
        except ValueError:
            return None
        return user if user and user.is_active else None
    return None
