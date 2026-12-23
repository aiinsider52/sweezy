from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient
from sqlalchemy import select

from backend.app.core.database import SessionLocal
from backend.app.core.event_promotion import extended_promotion
from backend.app.core.security import create_access_token, decode_token
from backend.app.main import app
from backend.app.models.audit_log import AuditLog
from backend.app.models.event_listing import EventListing
from backend.app.services.users import UserService


client = TestClient(app)


def _headers(*, admin: bool = False) -> dict[str, str]:
    with SessionLocal() as db:
        user = UserService.create(
            db,
            email=f"promo_{uuid.uuid4().hex}@example.test",
            password="StrongPass1!",
            is_superuser=admin,
            role="admin" if admin else "user",
            email_verified=True,
        )
        token = create_access_token(subject=user.id, is_admin=admin, role=user.role)
    return {"Authorization": f"Bearer {token}"}


def _event(
    subdivision: str,
    *,
    starts_in: timedelta,
    ends_in: timedelta | None = None,
    title: str = "Community evening",
    is_free: bool = True,
    status: str = "approved",
    promoted_until: datetime | None = None,
) -> str:
    """Insert straight into the table so tests control status and promotion dates."""
    with SessionLocal() as db:
        event = EventListing(
            title=title,
            description="A community evening for newcomers with tea and questions.",
            category="community",
            canton=subdivision,
            country_code="CH",
            subdivision_code=subdivision,
            currency_code="CHF",
            city="Test town",
            starts_at=datetime.now(timezone.utc) + starts_in,
            ends_at=datetime.now(timezone.utc) + ends_in if ends_in is not None else None,
            is_free=is_free,
            price_info=None if is_free else "CHF 20",
            contact_type="email",
            contact_value="host@example.test",
            organizer_name="Host",
            status=status,
            promoted_until=promoted_until,
        )
        db.add(event)
        db.commit()
        return event.id


def _listed_ids(subdivision: str, mine: set[str], **params) -> list[str]:
    response = client.get(
        "/api/v1/events/",
        params={"country_code": "CH", "subdivision_code": subdivision, "per_page": 100, **params},
    )
    assert response.status_code == 200, response.text
    return [item["id"] for item in response.json()["items"] if item["id"] in mine]


def _aware(value: str) -> datetime:
    parsed = datetime.fromisoformat(value)
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def test_promoted_event_is_listed_first_and_flagged() -> None:
    soon = _event("UR", starts_in=timedelta(days=2), title="Soon, not promoted")
    later = _event(
        "UR",
        starts_in=timedelta(days=20),
        title="Later, promoted",
        promoted_until=datetime.now(timezone.utc) + timedelta(days=5),
    )
    mine = {soon, later}

    assert _listed_ids("UR", mine) == [later, soon]
    # Opting out keeps the historical starts_at order.
    assert _listed_ids("UR", mine, promoted_first="false") == [soon, later]

    items = {
        item["id"]: item
        for item in client.get("/api/v1/events/", params={"subdivision_code": "UR", "per_page": 100}).json()["items"]
    }
    assert items[later]["is_promoted"] is True
    assert items[later]["promoted_until"] is not None
    assert items[soon]["is_promoted"] is False
    assert items[soon]["promoted_until"] is None

    detail = client.get(f"/api/v1/events/{later}")
    assert detail.status_code == 200, detail.text
    assert detail.json()["is_promoted"] is True


def test_promotion_lasts_while_the_event_is_running() -> None:
    longer = _event("NW", starts_in=timedelta(days=-20), ends_in=timedelta(days=9), title="Open longer, not promoted")
    running = _event(
        "NW",
        starts_in=timedelta(days=-3),
        ends_in=timedelta(days=4),
        title="Running market, promoted",
        promoted_until=datetime.now(timezone.utc) + timedelta(days=2),
    )

    assert _listed_ids("NW", {longer, running}) == [running, longer]
    assert _listed_ids("NW", {longer, running}, promoted_first="false") == [longer, running]


def test_expired_promotion_is_not_ordered_first() -> None:
    soon = _event("GL", starts_in=timedelta(days=2))
    expired = _event(
        "GL",
        starts_in=timedelta(days=20),
        promoted_until=datetime.now(timezone.utc) - timedelta(hours=1),
    )

    assert _listed_ids("GL", {soon, expired}) == [soon, expired]
    items = client.get("/api/v1/events/", params={"subdivision_code": "GL", "per_page": 100}).json()["items"]
    assert next(item for item in items if item["id"] == expired)["is_promoted"] is False


def test_promotion_of_past_event_does_not_jump_the_queue() -> None:
    past = _event(
        "OW",
        starts_in=-timedelta(days=1),
        promoted_until=datetime.now(timezone.utc) + timedelta(days=5),
    )
    upcoming = _event("OW", starts_in=timedelta(days=3))

    assert _listed_ids("OW", {past, upcoming}, upcoming_only="false") == [past, upcoming]
    # Default upcoming_only still hides it entirely.
    assert _listed_ids("OW", {past, upcoming}) == [upcoming]


def test_free_only_filter() -> None:
    free = _event("NW", starts_in=timedelta(days=2), is_free=True)
    paid = _event("NW", starts_in=timedelta(days=3), is_free=False)
    mine = {free, paid}

    assert _listed_ids("NW", mine) == [free, paid]
    assert _listed_ids("NW", mine, free_only="true") == [free]

    response = client.get("/api/v1/events/", params={"subdivision_code": "NW", "free_only": "true", "per_page": 100})
    body = response.json()
    assert body["total"] == len(body["items"])
    assert all(item["is_free"] for item in body["items"])


def test_admin_promote_sets_extends_and_stops_promotion() -> None:
    admin = _headers(admin=True)
    event_id = _event("AI", starts_in=timedelta(days=10))

    before = datetime.now(timezone.utc)
    first = client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": 7})
    assert first.status_code == 200, first.text
    assert first.json()["is_promoted"] is True
    first_until = _aware(first.json()["promoted_until"])
    assert before + timedelta(days=7) <= first_until <= datetime.now(timezone.utc) + timedelta(days=7)

    # A second purchase stacks on the running promotion instead of restarting it.
    second = client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": 14})
    assert second.status_code == 200, second.text
    assert _aware(second.json()["promoted_until"]) == first_until + timedelta(days=14)

    with SessionLocal() as db:
        actions = db.execute(
            select(AuditLog.action).where(AuditLog.entity == "event_listing", AuditLog.entity_id == event_id)
        ).scalars().all()
    assert actions.count("event_promote") == 2

    stopped = client.delete(f"/api/v1/admin/events/{event_id}/promote", headers=admin)
    assert stopped.status_code == 200, stopped.text
    assert stopped.json()["promoted_until"] is None
    assert stopped.json()["is_promoted"] is False

    with SessionLocal() as db:
        assert db.get(EventListing, event_id).promoted_until is None
        assert db.execute(
            select(AuditLog.id).where(AuditLog.entity_id == event_id, AuditLog.action == "event_unpromote")
        ).first() is not None


def test_promote_after_expiry_starts_from_now() -> None:
    admin = _headers(admin=True)
    event_id = _event(
        "JU",
        starts_in=timedelta(days=10),
        promoted_until=datetime.now(timezone.utc) - timedelta(days=3),
    )

    before = datetime.now(timezone.utc)
    response = client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": 30})
    assert response.status_code == 200, response.text
    until = _aware(response.json()["promoted_until"])
    assert before + timedelta(days=30) <= until <= datetime.now(timezone.utc) + timedelta(days=30)


def test_extended_promotion_helper() -> None:
    now = datetime(2026, 1, 1, 12, tzinfo=timezone.utc)
    assert extended_promotion(None, 7, now) == now + timedelta(days=7)
    assert extended_promotion(now - timedelta(days=1), 7, now) == now + timedelta(days=7)
    assert extended_promotion(now + timedelta(days=2), 7, now) == now + timedelta(days=9)
    # Naive values come back from SQLite and are UTC.
    assert extended_promotion(datetime(2026, 1, 3, 12), 1, now) == now + timedelta(days=3)


def test_only_approved_events_can_be_promoted() -> None:
    admin = _headers(admin=True)
    for status in ("pending", "rejected"):
        event_id = _event("BS", starts_in=timedelta(days=5), status=status)
        response = client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": 7})
        assert response.status_code == 409, response.text
        with SessionLocal() as db:
            assert db.get(EventListing, event_id).promoted_until is None

    missing = client.patch(f"/api/v1/admin/events/{uuid.uuid4()}/promote", headers=admin, json={"days": 7})
    assert missing.status_code == 404


def test_promotion_days_are_validated() -> None:
    admin = _headers(admin=True)
    event_id = _event("BS", starts_in=timedelta(days=5))
    for days in (0, 91, -1):
        response = client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": days})
        assert response.status_code == 422, response.text
    assert client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={}).status_code == 422
    assert client.patch(f"/api/v1/admin/events/{event_id}/promote", headers=admin, json={"days": 90}).status_code == 200


def test_promotion_endpoints_are_admin_only() -> None:
    event_id = _event("SH", starts_in=timedelta(days=5))
    user = _headers()

    for method in ("patch", "delete"):
        kwargs = {"json": {"days": 7}} if method == "patch" else {}
        as_user = getattr(client, method)(f"/api/v1/admin/events/{event_id}/promote", headers=user, **kwargs)
        assert as_user.status_code == 403, as_user.text
        anonymous = getattr(client, method)(f"/api/v1/admin/events/{event_id}/promote", **kwargs)
        assert anonymous.status_code in (401, 403), anonymous.text

    with SessionLocal() as db:
        assert db.get(EventListing, event_id).promoted_until is None


def test_owner_cannot_set_promotion_through_update() -> None:
    owner = _headers()
    owner_id = decode_token(owner["Authorization"].split(" ", 1)[1])["sub"]
    with SessionLocal() as db:
        event = db.get(EventListing, _event("SH", starts_in=timedelta(days=5)))
        event.author_id = owner_id
        db.add(event)
        db.commit()
        event_id = event.id

    forged = (datetime.now(timezone.utc) + timedelta(days=30)).isoformat()
    response = client.patch(
        f"/api/v1/events/{event_id}",
        headers=owner,
        json={"title": "Updated title", "promoted_until": forged, "is_promoted": True},
    )
    assert response.status_code == 200, response.text
    assert response.json()["is_promoted"] is False
    with SessionLocal() as db:
        assert db.get(EventListing, event_id).promoted_until is None
