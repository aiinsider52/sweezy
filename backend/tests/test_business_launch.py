from __future__ import annotations

import base64
import logging
import os
import subprocess
import sys
import threading
import uuid
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from types import SimpleNamespace

import jwt
import pytest
from appstoreserverlibrary.models.Environment import Environment
from appstoreserverlibrary.models.OfferDiscountType import OfferDiscountType
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, select, text
from sqlalchemy.orm import Session

from backend.app.core.config import Settings, get_settings
from backend.app.core.database import SessionLocal, engine
from backend.app.core.security import create_access_token, decode_token
from backend.app.main import app
from backend.app.models.business import BusinessAIUsage, BusinessFreeClaim, BusinessLead, BusinessProfile, BusinessPurchase
from backend.app.models.chat import ChatConversation, ChatMessage, ChatParticipant
from backend.app.models.marketplace import ServiceListing
from backend.app.models.user import User
from backend.app.schemas.business import AIReceptionistDraftResponse
from backend.app.services import apple_iap_service, business_claims, business_launch, business_plans, business_receptionist
from backend.app.services.business_plans import (
    BusinessPurchaseError,
    ai_replies_used,
    apply_business_transaction,
    effective_plan,
    give_back_ai_reply,
    take_ai_reply,
)
from backend.app.services.users import UserService


client = TestClient(app)
postgres_only = pytest.mark.skipif(engine.dialect.name != "postgresql", reason="needs real row locks")

PRO_MONTH = "sweezy_business_pro_monthly"
PRO_YEAR = "sweezy_business_pro_yearly"
MAX_MONTH = "sweezy_business_max_monthly"
MAX_YEAR = "sweezy_business_max_yearly"
NOW = datetime.now(timezone.utc).replace(microsecond=0)
DAY = timedelta(days=1)
IN_LAUNCH = datetime(2027, 1, 15, 12, 0, tzinfo=timezone.utc)

# Section 5 of the design, with the storefronts added later: what App Store Connect has to charge.
NORMAL_PRICES = {
    "CHF": {PRO_MONTH: "19.00", PRO_YEAR: "190.00", MAX_MONTH: "29.00", MAX_YEAR: "290.00"},
    "EUR": {PRO_MONTH: "19.99", PRO_YEAR: "199.99", MAX_MONTH: "29.99", MAX_YEAR: "299.99"},
    "USD": {PRO_MONTH: "19.99", PRO_YEAR: "199.99", MAX_MONTH: "29.99", MAX_YEAR: "299.99"},
}


# MARK: - Helpers


def _headers(*, admin: bool = False) -> dict[str, str]:
    with SessionLocal() as db:
        user = UserService.create(
            db,
            email=f"launch_{uuid.uuid4().hex}@example.test",
            password="StrongPass1!",
            is_superuser=admin,
            role="admin" if admin else "user",
            email_verified=True,
        )
        token = create_access_token(subject=user.id, is_admin=admin, role=user.role)
    return {"Authorization": f"Bearer {token}"}


def _id(headers: dict[str, str]) -> str:
    return decode_token(headers["Authorization"].split(" ", 1)[1])["sub"]


ADMIN: dict[str, str] = {}


def _admin() -> dict[str, str]:
    if not ADMIN:
        ADMIN.update(_headers(admin=True))
    return ADMIN


def _phone() -> str:
    return f"+4179{uuid.uuid4().int % 10**7:07d}"


def _uid() -> str:
    return f"CHE-{uuid.uuid4().int % 10**9:09d}"


def _save(headers: dict[str, str], **fields) -> dict:
    response = client.put("/api/v1/business/profile", headers=headers, json={
        "display_name": f"Launch {_id(headers)[:8]}",
        "description": "Serves the Ukrainian community.",
        "category": "beauty",
        "country_code": "CH",
        "subdivision_code": "ZH",
        "city": "Zürich",
        "languages": ["uk"],
        "delivery_modes": ["onsite"],
        **fields,
    })
    assert response.status_code == 200, response.text
    return response.json()


def _approve(headers: dict[str, str]) -> dict:
    assert client.post("/api/v1/business/profile/submit", headers=headers).status_code == 200
    response = client.patch(
        f"/api/v1/admin/businesses/{_id(headers)}/review", headers=_admin(), json={"decision": "approve"}
    )
    assert response.status_code == 200, response.text
    return response.json()


def _business(*, approve: bool = True, **fields) -> dict[str, str]:
    headers = _headers()
    _save(headers, **fields)
    if approve:
        _approve(headers)
    return headers


def _transaction(user_id: str | None, product: str, purchased: datetime, expires: datetime, **fields) -> SimpleNamespace:
    return SimpleNamespace(**{
        "bundleId": "com.sweezy.mobile",
        "productId": product,
        "transactionId": f"t-{uuid.uuid4().hex}",
        "originalTransactionId": f"orig-{user_id}",
        "appAccountToken": user_id,
        "purchaseDate": int(purchased.timestamp() * 1000),
        "expiresDate": int(expires.timestamp() * 1000),
        "revocationDate": None,
        "isUpgraded": False,
        "offerType": None,
        "offerDiscountType": None,
        "appTransactionId": f"app-{user_id}",
        "environment": Environment.SANDBOX,
        "rawEnvironment": "Sandbox",
        **fields,
    })


def _trial(user_id: str, **fields) -> SimpleNamespace:
    return _transaction(
        user_id, MAX_MONTH, NOW - DAY, NOW + 13 * DAY, offerType=1, offerDiscountType=OfferDiscountType.FREE_TRIAL, **fields
    )


def _changed(transaction: SimpleNamespace, **fields) -> SimpleNamespace:
    return SimpleNamespace(**{**vars(transaction), **fields})


def _apply(user_id: str, *transactions: SimpleNamespace, renewal=None, **options) -> BusinessProfile:
    with SessionLocal() as db:
        for transaction in transactions:
            apply_business_transaction(db, db.get(User, user_id), transaction, renewal, **options)
        return db.get(BusinessProfile, user_id)


def _ends(profile: BusinessProfile) -> datetime:
    value = profile.plan_expires_at
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _plan(headers: dict[str, str]) -> dict:
    response = client.get("/api/v1/business/plan", headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


def _delete_account(user_id: str) -> None:
    with SessionLocal() as db:
        UserService.delete_account(db, user=db.get(User, user_id))


@pytest.fixture()
def configured(monkeypatch):
    """Apple purchases and the ledger are set up. The App Store itself is replaced: the proof is its download number."""
    settings = get_settings()
    monkeypatch.setattr(settings, "APPLE_IAP_ENABLED", True)
    monkeypatch.setattr(settings, "APPLE_IAP_APP_APPLE_ID", 1234567890)
    monkeypatch.setattr(settings, "APPLE_IAP_ROOT_CERTIFICATES_BASE64", "eA==")
    monkeypatch.setattr(settings, "FREE_CLAIM_HASH_KEY", "test-only-" + "k" * 32)
    monkeypatch.setattr(apple_iap_service, "verify_app_transaction", lambda signed: SimpleNamespace(
        receiptType=Environment.PRODUCTION, appTransactionId=signed.removeprefix("download-")
    ))
    return settings


def _claim(headers: dict[str, str], download: str | None = None):
    return client.post(
        "/api/v1/business/boost/free",
        headers=headers,
        json={"app_transaction": f"download-{download or uuid.uuid4().hex}"},
    )


def _code(response) -> tuple[int, str]:
    return response.status_code, response.json()["detail"]["code"]


# MARK: - Which transaction carries the plan


def test_upgrade_wins_although_it_ends_earlier() -> None:
    user_id = _id(_business())
    year = _transaction(user_id, PRO_YEAR, NOW - 30 * DAY, NOW + 335 * DAY)
    upgrade = _transaction(user_id, MAX_MONTH, NOW, NOW + 30 * DAY)
    profile = _apply(user_id, year, upgrade)
    assert (effective_plan(profile), _ends(profile)) == ("business", NOW + 30 * DAY)


@pytest.mark.parametrize("old_first", [True, False])
def test_the_replaced_transaction_does_not_end_the_upgrade(old_first: bool) -> None:
    user_id = _id(_business())
    year = _transaction(user_id, PRO_YEAR, NOW - 30 * DAY, NOW + 335 * DAY)
    upgrade = _transaction(user_id, MAX_MONTH, NOW, NOW + 30 * DAY)
    replaced = _changed(year, isUpgraded=True)
    _apply(user_id, year)
    profile = _apply(user_id, *((replaced, upgrade) if old_first else (upgrade, replaced)))
    assert effective_plan(profile) == "business"
    # The copy from before the upgrade changes nothing either.
    assert effective_plan(_apply(user_id, year)) == "business"


def test_only_the_refund_of_the_carrying_period_ends_the_plan() -> None:
    user_id = _id(_business())
    first = _transaction(user_id, PRO_MONTH, NOW - 31 * DAY, NOW - DAY)
    second = _transaction(user_id, PRO_MONTH, NOW - DAY, NOW + 29 * DAY)
    refund = int(NOW.timestamp() * 1000)
    assert effective_plan(_apply(user_id, first, second, _changed(first, revocationDate=refund))) == "pro"
    assert effective_plan(_apply(user_id, _changed(second, revocationDate=refund))) == "free"


def test_trial_then_launch_price_then_normal_price() -> None:
    headers = _business()
    user_id = _id(headers)
    start = NOW - DAY
    steps = [
        (_transaction(user_id, PRO_YEAR, start, start + 14 * DAY, offerType=1, offerDiscountType=OfferDiscountType.FREE_TRIAL), "trial"),
        (_transaction(user_id, PRO_YEAR, start + 14 * DAY, start + 379 * DAY, offerType=3, offerDiscountType=OfferDiscountType.PAY_UP_FRONT), "launch"),
        (_transaction(user_id, PRO_YEAR, start + 379 * DAY, start + 744 * DAY), None),
    ]
    for transaction, offer in steps:
        assert _apply(user_id, transaction).plan_offer == offer
    plan = _plan(headers)
    assert (plan["effective_plan"], plan["plan_offer"], plan["billing_period"]) == ("pro", None, "year")

    month = _transaction(user_id, PRO_MONTH, start + 380 * DAY, start + 410 * DAY, offerType=3)
    _apply(user_id, month)
    plan = _plan(headers)
    assert (plan["plan_offer"], plan["billing_period"]) == ("launch", "month")


def test_another_subscription_does_not_replace_a_better_plan() -> None:
    user_id = _id(_business())
    business = _transaction(user_id, MAX_MONTH, NOW - DAY, NOW + 29 * DAY)
    other_pro = _transaction(user_id, PRO_YEAR, NOW, NOW + 365 * DAY, originalTransactionId=f"other-{user_id}")
    profile = _apply(user_id, business, other_pro)
    assert (effective_plan(profile), _ends(profile)) == ("business", NOW + 29 * DAY)

    # Once the better plan is over, the other one that still runs takes its place.
    with SessionLocal() as db:
        db.get(BusinessProfile, user_id).plan_expires_at = NOW - DAY
        db.commit()
    assert effective_plan(_apply(user_id, other_pro)) == "pro"


# MARK: - Grace period


def _notify(monkeypatch, transaction: SimpleNamespace, event: str, renewal=None) -> None:
    notification = SimpleNamespace(
        notificationUUID=f"event-{uuid.uuid4().hex}",
        rawNotificationType=event,
        notificationType=None,
        rawSubtype=None,
        data=SimpleNamespace(signedTransactionInfo="t", signedRenewalInfo="r" if renewal else None, status=None),
    )
    verifier = SimpleNamespace(
        verify_and_decode_signed_transaction=lambda _value: transaction,
        verify_and_decode_renewal_info=lambda _value: renewal,
    )
    monkeypatch.setattr(apple_iap_service, "verify_notification", lambda _payload: (notification, Environment.SANDBOX))
    monkeypatch.setattr(apple_iap_service, "_verifier", lambda _environment: verifier)
    with SessionLocal() as db:
        assert apple_iap_service.process_notification(db, "signed")[0] == "processed"


def test_grace_period_survives_the_same_transaction_from_the_app(monkeypatch) -> None:
    headers = _business()
    user_id = _id(headers)
    failed = _transaction(user_id, MAX_MONTH, NOW - 15 * DAY, NOW - DAY, offerDiscountType=OfferDiscountType.FREE_TRIAL)
    assert effective_plan(_apply(user_id, failed)) == "free"

    grace = NOW + 10 * DAY
    renewal = SimpleNamespace(gracePeriodExpiresDate=int(grace.timestamp() * 1000), autoRenewStatus=None)
    _notify(monkeypatch, failed, "DID_FAIL_TO_RENEW", renewal)
    assert _plan(headers)["effective_plan"] == "business"

    # The app reports what it has at every start, without the renewal data.
    monkeypatch.setattr(apple_iap_service, "verify_signed_transaction", lambda _signed: failed)
    synced = client.post("/api/v1/business/plan/apple", headers=headers, json={"signed_transaction": "a.b.c.d.e.f"})
    assert synced.status_code == 200, synced.text
    assert synced.json()["effective_plan"] == "business"
    with SessionLocal() as db:
        assert _ends(db.get(BusinessProfile, user_id)) == grace


def test_without_grace_period_the_plan_ends(monkeypatch) -> None:
    headers = _business()
    failed = _transaction(_id(headers), MAX_MONTH, NOW - 15 * DAY, NOW - DAY)
    _notify(monkeypatch, failed, "DID_FAIL_TO_RENEW", SimpleNamespace(gracePeriodExpiresDate=None, autoRenewStatus=None))
    assert _plan(headers)["effective_plan"] == "free"


# MARK: - Refund memory


def test_a_copy_from_before_the_refund_gives_nothing(monkeypatch) -> None:
    headers = _business()
    user_id = _id(headers)
    saved = _transaction(user_id, MAX_YEAR, NOW - DAY, NOW + 364 * DAY)
    refunded = _changed(saved, revocationDate=int(NOW.timestamp() * 1000))
    _apply(user_id, saved)
    _notify(monkeypatch, refunded, "REFUND")
    assert effective_plan(_apply(user_id, saved)) == "free"

    # Only Apple itself can take the refund back.
    _notify(monkeypatch, saved, "REFUND_REVERSED")
    profile = _apply(user_id, saved)
    assert (effective_plan(profile), _ends(profile)) == ("business", NOW + 364 * DAY)


@pytest.mark.parametrize("refund_after_deletion", [True, False])
def test_the_refund_is_remembered_after_the_account_is_deleted(monkeypatch, refund_after_deletion: bool) -> None:
    old_id, new_id = _id(_business()), _id(_business())
    saved = _transaction(old_id, MAX_YEAR, NOW - DAY, NOW + 364 * DAY)
    refunded = _changed(saved, revocationDate=int(NOW.timestamp() * 1000))
    _apply(old_id, saved)
    if refund_after_deletion:
        _delete_account(old_id)
        _notify(monkeypatch, refunded, "REFUND")
    else:
        _notify(monkeypatch, refunded, "REFUND")
        _delete_account(old_id)
    assert effective_plan(_apply(new_id, saved)) == "free"
    # The next period was paid for.
    renewed = _changed(saved, transactionId=f"t-{uuid.uuid4().hex}", purchaseDate=int((NOW + DAY).timestamp() * 1000))
    assert effective_plan(_apply(new_id, renewed)) == "business"


def test_a_boost_refunded_before_it_was_credited_stays_refunded() -> None:
    user_id = _id(_business())
    boost = _transaction(user_id, "sweezy_business_boost_7d", NOW, NOW, expiresDate=None)
    refunded = _changed(boost, revocationDate=int(NOW.timestamp() * 1000))
    assert _apply(user_id, refunded, boost).boost_until is None
    assert _apply(user_id, boost, refund_reversed=True).boost_until is not None


# MARK: - Admin grant and Apple


def test_late_news_about_an_old_subscription_leaves_the_grant() -> None:
    headers = _business()
    user_id = _id(headers)
    old = _transaction(user_id, PRO_MONTH, NOW - 60 * DAY, NOW - 30 * DAY)
    _apply(user_id, old)
    granted = client.patch(
        f"/api/v1/admin/businesses/{user_id}/plan", headers=_admin(), json={"plan": "business", "days": 300}
    )
    assert granted.status_code == 200, granted.text
    profile = _apply(user_id, old)
    assert (effective_plan(profile), profile.plan_source) == ("business", "admin")
    assert _ends(profile) > NOW + 299 * DAY

    # A lower plan does not push the grant away, the same one does: it is paid for.
    pro = _transaction(user_id, PRO_MONTH, NOW, NOW + 30 * DAY)
    assert _apply(user_id, pro).plan_source == "admin"
    paid = _transaction(user_id, MAX_MONTH, NOW, NOW + 30 * DAY)
    assert _apply(user_id, paid).plan_source == "apple"


def test_admin_cannot_overwrite_a_plan_paid_through_apple() -> None:
    headers = _business()
    user_id = _id(headers)
    trial = _trial(user_id)
    _apply(user_id, trial)
    url = f"/api/v1/admin/businesses/{user_id}/plan"
    for plan in ("pro", "free"):
        assert _code(client.patch(url, headers=_admin(), json={"plan": plan})) == (409, "business_plan_paid_by_apple")
    assert _plan(headers)["plan_offer"] == "trial"

    with SessionLocal() as db:
        db.get(BusinessProfile, user_id).plan_expires_at = NOW - DAY
        db.commit()
    granted = client.patch(url, headers=_admin(), json={"plan": "pro"})
    assert granted.status_code == 200, granted.text
    assert (granted.json()["plan_source"], granted.json()["plan_offer"]) == ("admin", None)
    with SessionLocal() as db:
        profile = db.get(BusinessProfile, user_id)
        assert (profile.plan_product_id, profile.plan_purchased_at, profile.plan_original_transaction_id) == (None, None, None)


def test_a_purchase_of_another_account_has_its_own_code(monkeypatch) -> None:
    owner, stranger = _business(), _business()
    transaction = _transaction(_id(owner), PRO_MONTH, NOW, NOW + 30 * DAY)
    _apply(_id(owner), transaction)
    for decoded in (transaction, _changed(transaction, appAccountToken=None)):
        monkeypatch.setattr(apple_iap_service, "verify_signed_transaction", lambda _signed, decoded=decoded: decoded)
        response = client.post("/api/v1/business/plan/apple", headers=stranger, json={"signed_transaction": "a.b.c.d.e.f"})
        assert _code(response) == (422, "business_purchase_other_account")
        with pytest.raises(BusinessPurchaseError, match="another"):
            _apply(_id(stranger), decoded)


# MARK: - Launch offer


def _offer(user_id: str, now: datetime = IN_LAUNCH) -> dict[str, dict]:
    with SessionLocal() as db:
        offer = business_launch.launch_offer(db, db.get(BusinessProfile, user_id), now)
    return {item["product_id"]: item for item in offer.model_dump(mode="json")["items"]} if offer else {}


def test_launch_offer_follows_the_switch_and_the_dates(configured, monkeypatch) -> None:
    user_id = _id(_business())
    assert _offer(user_id) == {}
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_OFFER_ENABLED", True)

    utc = timezone.utc
    assert _offer(user_id, datetime(2026, 12, 31, 22, 59, 59, tzinfo=utc)) == {}
    assert set(_offer(user_id, datetime(2026, 12, 31, 23, 0, tzinfo=utc))) == {PRO_MONTH, PRO_YEAR, MAX_MONTH, MAX_YEAR}
    # 1 January is day 1, so 30 January is day 30 and the last one with the yearly price.
    assert set(_offer(user_id, datetime(2027, 1, 30, 22, 59, 59, tzinfo=utc))) == {PRO_MONTH, PRO_YEAR, MAX_MONTH, MAX_YEAR}
    assert set(_offer(user_id, datetime(2027, 1, 30, 23, 0, tzinfo=utc))) == {PRO_MONTH, MAX_MONTH}
    assert set(_offer(user_id, datetime(2027, 2, 28, 22, 59, 59, tzinfo=utc))) == {PRO_MONTH, MAX_MONTH}
    assert _offer(user_id, datetime(2027, 2, 28, 23, 0, tzinfo=utc)) == {}

    items = _offer(user_id)
    month, year = items[PRO_MONTH], items[MAX_YEAR]
    assert (month["percent"], month["ends_at"], month["code"]) == (80, "2027-02-28T23:00:00Z", "START80PRO")
    assert (year["percent"], year["ends_at"], year["code"]) == (90, "2027-01-30T23:00:00Z", "START90BIZYEAR")
    assert month["redeem_url"] == "https://apps.apple.com/redeem?ctx=offercodes&id=1234567890&code=START80PRO"
    assert month["prices"]["CHE"] == {"amount": "3.80", "currency": "CHF"}
    assert year["prices"]["UKR"] == {"amount": "29.99", "currency": "USD"}

    monkeypatch.setattr(configured, "APPLE_IAP_BUSINESS_PRODUCT_IDS", PRO_MONTH)
    assert set(_offer(user_id)) == {PRO_MONTH}
    monkeypatch.setattr(configured, "APPLE_IAP_APP_APPLE_ID", None)
    assert _offer(user_id) == {}


def test_yearly_offer_moves_with_the_start_of_sales(configured, monkeypatch) -> None:
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_OFFER_ENABLED", True)
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_STARTS_ON", date(2027, 1, 12))
    user_id = _id(_business())
    zurich = business_plans.ZURICH
    yearly = {PRO_YEAR, MAX_YEAR}

    assert _offer(user_id, datetime(2027, 1, 11, 23, 59, 59, tzinfo=zurich)) == {}
    first = _offer(user_id, datetime(2027, 1, 12, 0, 0, tzinfo=zurich))
    assert yearly <= set(first)
    assert {first[product]["ends_at"] for product in yearly} == {"2027-02-10T23:00:00Z"}
    assert yearly <= set(_offer(user_id, datetime(2027, 2, 10, 23, 59, 59, tzinfo=zurich)))
    assert set(_offer(user_id, datetime(2027, 2, 11, 0, 0, tzinfo=zurich))) == {PRO_MONTH, MAX_MONTH}
    # The monthly offer keeps its fixed last day.
    assert first[PRO_MONTH]["ends_at"] == "2027-02-28T23:00:00Z"

    # Counted in days of Zurich, also over the change of the clock on 28 March.
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_STARTS_ON", date(2027, 3, 15))
    start, end = business_launch.launch_window("year")
    assert (start.isoformat(), end.isoformat()) == ("2027-03-14T23:00:00+00:00", "2027-04-13T22:00:00+00:00")
    assert business_launch.launch_window("month") is None


def test_no_launch_offer_after_a_plan_was_bought(configured, monkeypatch) -> None:
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_OFFER_ENABLED", True)
    user_id = _id(_business())
    boost = _transaction(user_id, "sweezy_business_boost_7d", NOW, NOW, expiresDate=None)
    _apply(user_id, boost)
    assert _offer(user_id)
    _apply(user_id, _transaction(user_id, PRO_MONTH, NOW - 60 * DAY, NOW - 30 * DAY))
    assert _offer(user_id) == {}


def test_launch_offer_is_never_shown_for_more_than_two_months(configured, monkeypatch) -> None:
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_OFFER_ENABLED", True)
    user_id = _id(_business())
    assert business_launch.settings_problems() == []

    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_MONTHLY_ENDS_ON", date(2027, 3, 1))
    assert set(_offer(user_id)) == {PRO_YEAR, MAX_YEAR}
    assert ["two months" in problem for problem in business_launch.settings_problems()] == [True]

    # A start before 29 December makes the monthly offer too long. The yearly one moves along and stays allowed.
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_MONTHLY_ENDS_ON", date(2027, 2, 28))
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_STARTS_ON", date(2026, 12, 28))
    assert set(_offer(user_id)) == {PRO_YEAR, MAX_YEAR}
    assert ["The month offer" in problem for problem in business_launch.settings_problems()] == [True]
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_STARTS_ON", date(2027, 1, 1))
    assert len(_offer(user_id)) == 4

    # Too many days hide the yearly price only.
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_YEARLY_DAYS", 60)
    assert set(_offer(user_id)) == {PRO_MONTH, MAX_MONTH}
    assert ["The year offer" in problem for problem in business_launch.settings_problems()] == [True]

    # A start after the last day of the monthly offer leaves the yearly one.
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_YEARLY_DAYS", 30)
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_STARTS_ON", date(2027, 3, 1))
    assert len(business_launch.settings_problems()) == 1
    assert set(_offer(user_id, datetime(2027, 3, 1, 12, 0, tzinfo=timezone.utc))) == {PRO_YEAR, MAX_YEAR}


@pytest.mark.parametrize(("first", "last", "allowed"), [
    (date(2027, 1, 1), date(2027, 2, 28), True),
    (date(2027, 1, 20), date(2027, 3, 19), True),
    (date(2027, 1, 20), date(2027, 3, 20), False),
    (date(2026, 12, 31), date(2027, 2, 27), True),
    (date(2026, 12, 31), date(2027, 2, 28), False),
    (date(2027, 11, 15), date(2028, 1, 14), True),
    (date(2027, 11, 15), date(2028, 1, 15), False),
])
def test_two_months_are_counted_in_the_calendar(monkeypatch, first: date, last: date, allowed: bool) -> None:
    monkeypatch.setattr(get_settings(), "BUSINESS_LAUNCH_STARTS_ON", first)
    monkeypatch.setattr(get_settings(), "BUSINESS_LAUNCH_MONTHLY_ENDS_ON", last)
    assert (business_launch.window_problem("month") is None) is allowed
    # The same days for the yearly offer give the same answer.
    monkeypatch.setattr(get_settings(), "BUSINESS_LAUNCH_YEARLY_DAYS", (last - first).days + 1)
    assert (business_launch.window_problem("year") is None) is allowed


def test_dates_come_from_the_environment(monkeypatch) -> None:
    monkeypatch.setenv("BUSINESS_LAUNCH_STARTS_ON", "2027-01-20")
    monkeypatch.setenv("BUSINESS_LAUNCH_MONTHLY_ENDS_ON", "")
    monkeypatch.setenv("BUSINESS_LAUNCH_YEARLY_DAYS", "")
    settings = Settings()
    assert settings.BUSINESS_LAUNCH_YEARLY_DAYS == 30
    assert settings.BUSINESS_LAUNCH_STARTS_ON == date(2027, 1, 20)
    assert settings.BUSINESS_LAUNCH_MONTHLY_ENDS_ON == date(2027, 2, 28)
    assert (settings.BUSINESS_LAUNCH_OFFER_ENABLED, settings.BUSINESS_AI_REPLIES_PER_MONTH) == (False, 300)
    assert {PRO_YEAR, MAX_YEAR} <= set(settings.parsed_apple_business_product_ids())


def test_launch_prices_are_as_low_as_the_percentage_says() -> None:
    share = {"month": Decimal("0.20"), "year": Decimal("0.10")}
    assert set(business_launch.OFFERS) == {PRO_MONTH, PRO_YEAR, MAX_MONTH, MAX_YEAR}
    assert len({code for code, _prices in business_launch.OFFERS.values()}) == 4
    for product_id, (_code_text, prices) in business_launch.OFFERS.items():
        assert {"CHE", "DEU", "AUT", "UKR"} <= set(prices)
        period = business_plans.billing_period(product_id)
        assert share[period] == 1 - Decimal(business_launch.PERCENT[period]) / 100
        for storefront, (amount, currency) in prices.items():
            assert Decimal(amount) <= share[period] * Decimal(NORMAL_PRICES[currency][product_id]), (product_id, storefront)


# MARK: - Free boost


def test_free_boost_works_once(configured) -> None:
    headers = _business(phone=_phone())
    assert _plan(headers)["free_boost"] == {"days": 3, "state": "available", "contact_required": False}
    claimed = _claim(headers)
    assert claimed.status_code == 200, claimed.text
    body = claimed.json()
    assert body["is_boosted"] is True and body["free_boost"]["state"] == "used"
    until = datetime.fromisoformat(body["boost_until"].replace("Z", "+00:00"))
    until = until if until.tzinfo else until.replace(tzinfo=timezone.utc)
    assert abs(until - datetime.now(timezone.utc) - 3 * DAY) < timedelta(minutes=1)
    assert _code(_claim(headers)) == (409, "business_free_boost_used")
    assert _plan(headers)["boost_until"] == body["boost_until"]


def test_free_boost_makes_a_running_boost_longer(configured) -> None:
    headers = _business(phone=_phone())
    boost = _transaction(_id(headers), "sweezy_business_boost_7d", NOW, NOW, expiresDate=None)
    before = _apply(_id(headers), boost).boost_until
    assert _claim(headers).status_code == 200
    with SessionLocal() as db:
        assert db.get(BusinessProfile, _id(headers)).boost_until - before == 3 * DAY


def test_free_boost_refusals(configured, monkeypatch) -> None:
    assert client.post("/api/v1/business/boost/free", json={"app_transaction": "x" * 20}).status_code in {401, 403}
    assert _code(_claim(_headers())) == (404, "business_profile_required")
    waiting = _business(approve=False, phone=_phone())
    assert _plan(waiting)["free_boost"]["state"] == "needs_approval"
    assert _code(_claim(waiting)) == (409, "business_not_approved")

    empty = _business()
    assert _plan(empty)["free_boost"] == {"days": 3, "state": "available", "contact_required": True}
    refused = _claim(empty)
    assert refused.status_code == 409
    assert refused.json()["detail"] == {"code": "business_contact_required", "required_one_of": ["uid_number", "phone"]}
    # Words instead of a number are no contact.
    assert _code(_claim(_business(uid_number="none", phone="-"))) == (409, "business_contact_required")

    good = _business(phone=_phone())
    assert client.post("/api/v1/business/boost/free", headers=good, json={}).status_code == 422
    too_long = client.post("/api/v1/business/boost/free", headers=good, json={"app_transaction": "x" * 100_001})
    assert too_long.status_code == 422
    assert _code(_claim(good, "0")) == (422, "app_transaction_invalid")


def test_free_boost_needs_a_real_secret(configured, monkeypatch) -> None:
    headers = _business(phone=_phone())
    for secret in (None, "", "short"):
        monkeypatch.setattr(configured, "FREE_CLAIM_HASH_KEY", secret)
        assert _plan(headers)["free_boost"]["state"] == "unavailable"
        assert _code(_claim(headers)) == (503, "free_boost_unavailable")
    assert business_launch.settings_problems() == ["FREE_CLAIM_HASH_KEY is shorter than 32 bytes"]


def test_free_boost_allows_five_tries_an_hour(configured) -> None:
    headers = _business(approve=False)
    assert [_claim(headers).status_code for _ in range(6)] == [409] * 5 + [429]


def test_free_boost_survives_deleting_the_account(configured) -> None:
    phone, download = _phone(), uuid.uuid4().hex
    headers = _business(phone=phone, uid_number=_uid())
    assert _claim(headers, download).status_code == 200
    _delete_account(_id(headers))
    # The same Apple Account with all other data changed, then the same phone with another Apple Account.
    assert _code(_claim(_business(phone=_phone()), download)) == (409, "business_free_boost_used")
    again = _business(phone=phone)
    assert _code(_claim(again)) == (409, "business_free_boost_used")
    assert _plan(again)["is_boosted"] is False
    assert _claim(_business(phone=_phone())).status_code == 200


@pytest.mark.parametrize(("first", "second"), [
    ({"uid_number": "che123{n}"}, {"uid_number": "CHE-123.{n} MWST"}),
    ({"uid_number": "CHE-124.{n} TVA"}, {"uid_number": "124 {n}"}),
    ({"phone": "079 {n}1"}, {"phone": "+41 79 {n}1"}),
    ({"phone": "0041 78 {n}1"}, {"phone": "+41 (0)78 {n}1"}),
    ({"phone": "4177{n}1"}, {"phone": "77 {n} 1"}),
])
def test_the_same_contact_written_differently(configured, first: dict, second: dict) -> None:
    number = f"{uuid.uuid4().int % 10**6:06d}"
    one, two = ({key: value.format(n=number) for key, value in fields.items()} for fields in (first, second))
    assert _claim(_business(**one)).status_code == 200
    assert _code(_claim(_business(**two))) == (409, "business_free_boost_used")


def test_the_same_place_counts_too(configured) -> None:
    street = f"Bahnhofstrasse {uuid.uuid4().hex[:6]}"
    assert _claim(_business(phone=_phone(), display_name="Salon Mriya", address=street)).status_code == 200
    copy = _business(phone=_phone(), display_name="salon  MRIYA!", address=f" {street.upper()}, ")
    assert _code(_claim(copy)) == (409, "business_free_boost_used")
    neighbour = _business(phone=_phone(), display_name="Bakery Sonce", address=street)
    assert _claim(neighbour).status_code == 200


def test_changing_the_contact_after_the_approval_does_not_help(configured) -> None:
    phone, uid = _phone(), _uid()
    assert _claim(_business(phone=phone, uid_number=uid)).status_code == 200

    # Phone changed after our check: the page stays approved, the approved number still counts.
    changed = _business(phone=phone)
    assert _save(changed, phone=_phone())["status"] == "approved"
    assert _code(_claim(changed)) == (409, "business_free_boost_used")
    emptied = _business(phone=phone)
    assert _save(emptied, phone=None)["status"] == "approved"
    assert _code(_claim(emptied)) == (409, "business_free_boost_used")

    # UID removed: needs a new approval, and the number that was approved before is not forgotten.
    removed = _business(phone=_phone(), uid_number=uid)
    assert _save(removed, phone=_phone(), uid_number=None)["status"] == "draft"
    assert _code(_claim(removed)) == (409, "business_not_approved")
    _approve(removed)
    assert _code(_claim(removed)) == (409, "business_free_boost_used")


def test_a_page_approved_before_the_snapshot_existed(configured) -> None:
    phone = _phone()
    assert _claim(_business(phone=phone)).status_code == 200
    old_page = _business(phone=phone)
    with SessionLocal() as db:
        db.get(BusinessProfile, _id(old_page)).approved_phone = None
        db.commit()
    _save(old_page, phone=_phone())
    assert _code(_claim(old_page)) == (409, "business_free_boost_used")


def test_the_new_contact_is_used_up_as_well(configured) -> None:
    second_phone = _phone()
    page = _business(phone=_phone())
    _save(page, phone=second_phone)
    assert _claim(page).status_code == 200
    assert _code(_claim(_business(phone=second_phone))) == (409, "business_free_boost_used")


def test_the_ledger_and_the_log_hold_no_raw_data(configured, caplog, capfd) -> None:
    phone, uid, download = _phone(), _uid(), uuid.uuid4().hex
    street = f"Seestrasse {uuid.uuid4().hex[:8]}"
    headers = _business(phone=phone, uid_number=uid, address=street)
    with caplog.at_level(logging.DEBUG):
        assert _claim(headers, download).status_code == 200
        _apply(_id(headers), _trial(_id(headers), appTransactionId=download))
    printed = capfd.readouterr()
    with SessionLocal() as db:
        rows = db.execute(select(BusinessFreeClaim)).scalars().all()
        stored = " ".join(str(value) for row in rows for value in (row.claim_id, row.benefit, row.key_kind, row.key_hash))
        assert {"uid", "phone", "place", "apple"} <= {row.key_kind for row in rows}
        assert all(len(row.key_hash) == 64 for row in rows)
    digits = "".join(filter(str.isdigit, uid))
    for secret in (phone, phone[1:], uid, digits, download, street, _id(headers)):
        assert secret not in stored
    for secret in (phone, uid, download, street, configured.FREE_CLAIM_HASH_KEY):
        assert secret not in caplog.text + printed.out + printed.err


def test_marks_are_deleted_after_two_years(configured) -> None:
    phone = _phone()
    first = _business(phone=phone)
    assert _claim(first).status_code == 200
    with SessionLocal() as db:
        digest = dict(business_claims._hashed("boost_3d", [("phone", phone[1:])]))["phone"]
        row = db.execute(select(BusinessFreeClaim).where(BusinessFreeClaim.key_hash == digest)).scalar_one()
        for item in db.execute(select(BusinessFreeClaim).where(BusinessFreeClaim.claim_id == row.claim_id)).scalars():
            item.created_at = datetime.now(timezone.utc) - timedelta(days=731)
        db.commit()
    assert _claim(_business(phone=phone)).status_code == 200


def _at_the_same_moment(*calls) -> list:
    results: list = [None] * len(calls)
    barrier = threading.Barrier(len(calls))

    def run(index: int, call) -> None:
        barrier.wait()
        try:
            results[index] = call()
        except Exception as exc:  # noqa: BLE001 - the test compares what came back
            results[index] = exc

    threads = [threading.Thread(target=run, args=item) for item in enumerate(calls)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=60)
    return results


@postgres_only
def test_two_claims_at_the_same_moment(configured) -> None:
    def claim(user_id: str, download: str):
        def run() -> str:
            with SessionLocal() as db:
                try:
                    business_launch.claim_free_boost(db, db.get(User, user_id), f"download-{download}")
                    return "ok"
                except Exception as exc:
                    return exc.detail["code"]
        return run

    for _ in range(3):
        phone, uid = _phone(), _uid()
        same_business = [_id(_business(phone=phone, uid_number=uid)) for _ in range(2)]
        results = _at_the_same_moment(*(claim(user_id, uuid.uuid4().hex) for user_id in same_business))
        assert sorted(results) == ["business_free_boost_used", "ok"]
        one_page = _id(_business(phone=_phone()))
        results = _at_the_same_moment(*(claim(one_page, uuid.uuid4().hex) for _ in range(3)))
        assert sorted(results) == ["business_free_boost_used", "business_free_boost_used", "ok"]


# MARK: - The proof from the App Store


@pytest.fixture(scope="module")
def app_store() -> SimpleNamespace:
    """An own certificate chain with Apple's marks, so that the real library checks real signatures."""
    start, end = NOW - DAY, NOW + 365 * DAY

    def certificate(name: str, issuer, issuer_key, marker: str | None, ca: bool):
        key = ec.generate_private_key(ec.SECP256R1())
        subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)])
        signer = issuer_key or key
        builder = (
            x509.CertificateBuilder()
            .subject_name(subject)
            .issuer_name(issuer.subject if issuer else subject)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(start.replace(tzinfo=None))
            .not_valid_after(end.replace(tzinfo=None))
            .add_extension(x509.BasicConstraints(ca=ca, path_length=None), critical=True)
            .add_extension(x509.KeyUsage(
                digital_signature=not ca, key_cert_sign=ca, crl_sign=ca, content_commitment=False,
                key_encipherment=False, data_encipherment=False, key_agreement=False,
                encipher_only=False, decipher_only=False,
            ), critical=True)
            .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), critical=False)
            .add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(signer.public_key()), critical=False)
        )
        if marker:
            builder = builder.add_extension(
                x509.UnrecognizedExtension(x509.ObjectIdentifier(marker), b"\x05\x00"), critical=False
            )
        return builder.sign(signer, hashes.SHA256()), key

    def der(item) -> str:
        return base64.b64encode(item.public_bytes(serialization.Encoding.DER)).decode()

    root, root_key = certificate("Test Root", None, None, None, True)
    middle, middle_key = certificate("Test Middle", root, root_key, "1.2.840.113635.100.6.2.1", True)
    leaf, leaf_key = certificate("Test Leaf", middle, middle_key, "1.2.840.113635.100.6.11.1", False)
    chain = [der(leaf), der(middle), der(root)]

    def sign(payload: dict, key=leaf_key) -> str:
        return jwt.encode(payload, key, algorithm="ES256", headers={"x5c": chain})

    return SimpleNamespace(root=der(root), sign=sign)


def test_the_signed_app_transaction_is_checked(app_store, monkeypatch) -> None:
    settings = get_settings()
    monkeypatch.setattr(settings, "APPLE_IAP_ENABLED", True)
    monkeypatch.setattr(settings, "APPLE_IAP_APP_APPLE_ID", 1234567890)
    monkeypatch.setattr(settings, "APPLE_IAP_ENABLE_ONLINE_CHECKS", False)
    monkeypatch.setattr(settings, "APPLE_IAP_ROOT_CERTIFICATES_BASE64", app_store.root)
    monkeypatch.setattr(settings, "FREE_CLAIM_HASH_KEY", "test-only-" + "k" * 32)
    apple_iap_service._verifier.cache_clear()
    good = {
        "receiptType": "Production",
        "bundleId": "com.sweezy.mobile",
        "appAppleId": 1234567890,
        "receiptCreationDate": int(NOW.timestamp() * 1000),
        "appTransactionId": f"7{uuid.uuid4().int % 10**17}",
    }
    headers = _business(phone=_phone())

    def claim(signed: str):
        return client.post("/api/v1/business/boost/free", headers=headers, json={"app_transaction": signed})

    try:
        bad = [
            app_store.sign(good, ec.generate_private_key(ec.SECP256R1())),
            app_store.sign({**good, "bundleId": "com.example.other"}),
            app_store.sign({**good, "appAppleId": 1}),
            app_store.sign({**good, "appTransactionId": "0"}),
            # A signed purchase is no proof of the download.
            app_store.sign({"environment": "Production", "bundleId": "com.sweezy.mobile", "transactionId": "1"}),
        ]
        for signed in bad:
            assert _code(claim(signed)) == (422, "app_transaction_invalid")
        # And a proof of the download is no purchase.
        synced = client.post(
            "/api/v1/business/plan/apple", headers=headers, json={"signed_transaction": app_store.sign(good)}
        )
        assert synced.status_code == 422
        from backend.app.core.rate_limit import limiter
        limiter._storage.reset()
        claimed = claim(app_store.sign(good))
        assert claimed.status_code == 200, claimed.text
        monkeypatch.setattr(settings, "APPLE_IAP_ALLOW_SANDBOX", False)
        with pytest.raises(apple_iap_service.AppleIAPError):
            apple_iap_service.verify_app_transaction(app_store.sign({**good, "receiptType": "Sandbox"}))
        with pytest.raises(apple_iap_service.AppleIAPError):
            apple_iap_service.verify_app_transaction("not-a-signed-text")
    finally:
        apple_iap_service._verifier.cache_clear()


# MARK: - A used trial


def test_a_used_trial_is_remembered_and_shown(configured, monkeypatch) -> None:
    monkeypatch.setattr(configured, "BUSINESS_LAUNCH_OFFER_ENABLED", True)
    uid = _uid()
    first = _business(uid_number=uid)
    assert _plan(first)["trial_used"] is False
    _apply(_id(first), _trial(_id(first)))
    plan = _plan(first)
    assert (plan["plan_offer"], plan["trial_used"]) == ("trial", True)

    def admin_row(headers: dict[str, str]) -> dict:
        rows = client.get("/api/v1/admin/businesses", headers=_admin()).json()
        return next(row for row in rows if row["user_id"] == _id(headers))

    # The page's own trial is nothing suspicious.
    assert admin_row(first)["trial_used_before"] is False
    _delete_account(_id(first))

    second = _business(uid_number=uid.replace("-", " ").lower())
    assert _plan(second)["trial_used"] is True
    assert admin_row(second)["trial_used_before"] is True
    assert _offer(_id(second)) == {}
    assert _offer(_id(_business(uid_number=_uid()))) != {}

    # A second Apple Account gets its trial from Apple. We never refuse what Apple sold, we only show it.
    profile = _apply(_id(second), _trial(_id(second)))
    assert effective_plan(profile) == "business"
    assert admin_row(second)["trial_used_before"] is True


def test_the_same_trial_on_a_new_account_is_not_a_second_one(configured) -> None:
    uid = _uid()
    old, new = _business(uid_number=uid), _business(uid_number=uid)
    trial = _trial(_id(old))
    _apply(_id(old), trial)
    _delete_account(_id(old))
    assert effective_plan(_apply(_id(new), trial)) == "business"
    rows = client.get("/api/v1/admin/businesses", headers=_admin()).json()
    assert next(row for row in rows if row["user_id"] == _id(new))["trial_used_before"] is False


def test_an_unapproved_page_cannot_use_up_the_trial_of_another_business(configured) -> None:
    uid = _uid()
    pretender = _business(approve=False, uid_number=uid)
    _apply(_id(pretender), _trial(_id(pretender)))
    honest = _business(uid_number=uid)
    assert _plan(honest)["trial_used"] is False
    # Once our team has approved a page, its trial counts for the UID.
    _approve(pretender)
    assert _plan(honest)["trial_used"] is True


# MARK: - Admin


def test_admin_sees_possible_duplicates(configured) -> None:
    uid, phone = _uid(), f"079{uuid.uuid4().int % 10**7:07d}"
    first = _business(display_name="Dup One", uid_number=uid)
    second = _business(display_name="Dup Two", uid_number=uid.replace("-", ""), phone=phone)
    third = _business(display_name="Dup Three", phone=f"+41{phone[1:]}")
    single = _business(display_name="Dup None", phone=_phone(), uid_number="none")
    rows = {row["user_id"]: row for row in client.get("/api/v1/admin/businesses", headers=_admin()).json()}
    assert rows[_id(first)]["possible_duplicates"] == ["Dup Two"]
    assert sorted(rows[_id(second)]["possible_duplicates"]) == ["Dup One", "Dup Three"]
    assert rows[_id(third)]["possible_duplicates"] == ["Dup Two"]
    assert rows[_id(single)]["possible_duplicates"] == []
    assert rows[_id(single)]["free_boost_used_at"] is None
    assert _claim(single).status_code == 200
    reviewed = _approve(single)
    assert reviewed["free_boost_used_at"] is not None


# MARK: - Automatic AI answers


def _conversation(headers: dict[str, str]) -> tuple[str, str]:
    """A customer wrote to the business. Returns the conversation and the message."""
    seller, buyer = _id(headers), _id(_headers())
    with SessionLocal() as db:
        listing = ServiceListing(
            listing_type="service", title="Haircut", description="Haircut", category="beauty", canton="ZH",
            contact_type="chat", contact_value="", author_id=seller, author_name="Salon", image_urls=[],
        )
        db.add(listing)
        db.flush()
        conversation = ChatConversation(
            listing_id=listing.id, buyer_id=buyer, seller_id=seller, listing_type="service",
            listing_title="Haircut", seller_name="Salon", last_message_sender_id=buyer,
        )
        db.add(conversation)
        db.flush()
        message = ChatMessage(
            conversation_id=conversation.id, sender_id=buyer, client_message_id=uuid.uuid4().hex, body="Is tomorrow free?"
        )
        db.add_all([
            ChatParticipant(conversation_id=conversation.id, user_id=buyer),
            ChatParticipant(conversation_id=conversation.id, user_id=seller),
            message,
        ])
        db.commit()
        return conversation.id, message.id


@pytest.fixture()
def receptionist(monkeypatch) -> SimpleNamespace:
    """The AI is replaced. `calls` counts what would have cost money."""
    state = SimpleNamespace(calls=0, by_ai=True, handoff=False)

    def draft(*_args, **_kwargs) -> AIReceptionistDraftResponse:
        state.calls += 1
        return AIReceptionistDraftResponse(
            reply="Yes, at 10.", detected_language="en", lead_summary="", suggested_status="qualifying",
            should_handoff=state.handoff, generated_by_ai=state.by_ai,
        )

    monkeypatch.setattr(business_receptionist, "generate_receptionist_draft", draft)
    return state


def _auto_reply(headers: dict[str, str]) -> bool:
    conversation_id, message_id = _conversation(headers)
    business_receptionist.maybe_send_auto_reply(conversation_id, message_id)
    with SessionLocal() as db:
        return db.execute(select(ChatMessage).where(
            ChatMessage.conversation_id == conversation_id, ChatMessage.kind == "assistant"
        )).scalar_one_or_none() is not None


def _receptionist_page(plan: str | None = "business") -> dict[str, str]:
    headers = _business()
    with SessionLocal() as db:
        profile = db.get(BusinessProfile, _id(headers))
        profile.ai_auto_reply = True
        if plan:
            profile.plan, profile.plan_expires_at = plan, NOW + 30 * DAY
        db.commit()
    return headers


def test_auto_reply_belongs_to_the_business_plan(receptionist) -> None:
    assert _auto_reply(_receptionist_page()) is True

    plus_only = _receptionist_page(plan=None)
    with SessionLocal() as db:
        user = db.get(User, _id(plus_only))
        user.subscription_status, user.subscription_expire_at = "premium", NOW + 30 * DAY
        db.commit()
    assert _auto_reply(plus_only) is False
    assert _auto_reply(_receptionist_page(plan="pro")) is False
    assert receptionist.calls == 1


def test_auto_reply_stops_when_the_trial_ends(receptionist) -> None:
    headers = _receptionist_page(plan=None)
    _apply(_id(headers), _trial(_id(headers)))
    assert _auto_reply(headers) is True
    with SessionLocal() as db:
        db.get(BusinessProfile, _id(headers)).plan_expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
        db.commit()
    assert _auto_reply(headers) is False


def test_auto_reply_stops_at_the_monthly_limit(receptionist, monkeypatch) -> None:
    monkeypatch.setattr(get_settings(), "BUSINESS_AI_REPLIES_PER_MONTH", 2)
    headers = _receptionist_page()
    assert _plan(headers)["ai_replies"] == {"used": 0, "limit": 2}
    assert [_auto_reply(headers) for _ in range(3)] == [True, True, False]
    assert receptionist.calls == 2
    assert _plan(headers)["ai_replies"] == {"used": 2, "limit": 2}
    # The customer who got no answer is in the list as new, and other businesses are not affected.
    leads = client.get("/api/v1/business/leads", headers=headers).json()
    assert [lead["status"] for lead in leads].count("new") == 1 and len(leads) == 3
    with SessionLocal() as db:
        assert db.query(BusinessLead).filter(BusinessLead.business_user_id == _id(headers)).count() == 3
    assert _auto_reply(_receptionist_page()) is True


def test_the_limit_starts_again_with_the_month_in_zurich(receptionist, monkeypatch) -> None:
    monkeypatch.setattr(get_settings(), "BUSINESS_AI_REPLIES_PER_MONTH", 1)
    user_id = _id(_receptionist_page())
    with SessionLocal() as db:
        # Still January in UTC and in Zurich, then already February in Zurich only.
        for now, month in (
            (datetime(2027, 1, 31, 22, 59, tzinfo=timezone.utc), "2027-01"),
            (datetime(2027, 1, 31, 23, 0, tzinfo=timezone.utc), "2027-02"),
        ):
            monkeypatch.setattr(business_plans, "now_utc", lambda now=now: now)
            assert ai_replies_used(db, user_id) == 0
            assert take_ai_reply(db, user_id) == month
            assert take_ai_reply(db, user_id) is None
            assert ai_replies_used(db, user_id) == 1


def test_only_answers_of_the_ai_are_counted(receptionist) -> None:
    headers = _receptionist_page()
    receptionist.by_ai = False
    assert _auto_reply(headers) is False
    assert _plan(headers)["ai_replies"]["used"] == 0
    # Handed over to the owner: nothing was sent, but the AI was asked and has to be paid.
    receptionist.by_ai, receptionist.handoff = True, True
    assert _auto_reply(headers) is False
    assert _plan(headers)["ai_replies"]["used"] == 1


def test_giving_back_never_goes_below_zero() -> None:
    user_id = _id(_receptionist_page())
    with SessionLocal() as db:
        month = take_ai_reply(db, user_id)
        give_back_ai_reply(db, user_id, month)
        give_back_ai_reply(db, user_id, month)
        assert ai_replies_used(db, user_id) == 0


def test_messages_at_the_same_moment_do_not_pass_the_limit(monkeypatch) -> None:
    monkeypatch.setattr(get_settings(), "BUSINESS_AI_REPLIES_PER_MONTH", 3)
    user_id = _id(_receptionist_page())

    def take() -> str | None:
        with SessionLocal() as db:
            return take_ai_reply(db, user_id)

    results = _at_the_same_moment(*[take] * 8)
    assert not [result for result in results if isinstance(result, Exception)], results
    assert len([result for result in results if result]) == 3
    with SessionLocal() as db:
        assert ai_replies_used(db, user_id) == 3


def test_deleting_the_account_deletes_the_counter() -> None:
    user_id = _id(_receptionist_page())
    with SessionLocal() as db:
        take_ai_reply(db, user_id)
    _delete_account(user_id)
    with SessionLocal() as db:
        assert db.query(BusinessAIUsage).filter(BusinessAIUsage.business_user_id == user_id).count() == 0
        assert db.query(BusinessPurchase).filter(BusinessPurchase.business_user_id == user_id).count() == 0


# MARK: - Migration


@postgres_only
def test_migration_up_and_down_keeps_the_pages() -> None:
    root = Path(__file__).resolve().parents[2]
    name = f"launch_migration_{uuid.uuid4().hex[:12]}"
    server = engine.execution_options(isolation_level="AUTOCOMMIT")
    with server.connect() as connection:
        connection.execute(text(f"CREATE DATABASE {name}"))
    url = engine.url.set(database=name)
    copy = create_engine(url)

    def alembic(*command: str) -> None:
        environment = {**os.environ, "DATABASE_URL": url.render_as_string(hide_password=False), "PYTHONPATH": str(root)}
        done = subprocess.run(
            [sys.executable, "-m", "alembic", "-c", "backend/alembic.ini", *command],
            cwd=root, env=environment, capture_output=True, text=True,
        )
        assert done.returncode == 0, done.stderr[-2000:]

    def page() -> dict:
        with copy.connect() as connection:
            return dict(connection.execute(text("SELECT * FROM business_profiles")).mappings().one())

    try:
        alembic("upgrade", "0051_business_launch")
        with Session(copy) as db:
            user = UserService.create(db, email="page@example.test", password="StrongPass1!", email_verified=True)
            db.add(BusinessProfile(
                user_id=user.id, display_name="Old page", canton="ZH", city="Zürich", plan="pro",
                plan_expires_at=NOW, plan_offer="trial", approved_phone="41791234567",
            ))
            db.commit()
        alembic("downgrade", "0051_business_launch-1")
        old = page()
        assert (old["display_name"], old["plan"]) == ("Old page", "pro")
        assert not {"plan_offer", "approved_phone", "trial_claim_id"} & set(old)
        alembic("upgrade", "0051_business_launch")
        assert (page()["display_name"], page()["plan_offer"]) == ("Old page", None)
    finally:
        copy.dispose()
        with server.connect() as connection:
            connection.execute(text(f"DROP DATABASE {name}"))


# MARK: - The live app 2.4


def test_plan_answer_keeps_every_old_field() -> None:
    plan = _plan(_business())
    assert {
        "plan", "effective_plan", "plan_expires_at", "plan_source", "boost_until", "is_boosted", "limits", "usage", "product_ids",
    } <= set(plan)
    assert (plan["launch_offer"], plan["free_boost"]["state"]) == (None, "unavailable")
