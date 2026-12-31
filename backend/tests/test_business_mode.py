"""What the business mode of the app needs on top of the cabinet: closed days, free times to offer, leads that answer themselves."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

from backend.app.core.database import SessionLocal
from backend.app.main import app
from backend.app.models.business import BusinessClosedDay, BusinessLead, BusinessProfile
from backend.app.models.chat import ChatConversation
from backend.app.models.marketplace import ServiceListing
from backend.app.models.user import User
from backend.app.services.users import UserService
from backend.tests.test_business_pro import _headers, _profile, _subject

client = TestClient(app)


def _owner_with_hours() -> tuple[dict[str, str], str]:
    headers = _headers(premium=False)
    _profile(headers)
    service = client.post("/api/v1/business/services", headers=headers, json={"title": "Haircut", "duration_minutes": 60, "price_cents": 7500})
    assert service.status_code == 201, service.text
    rules = [{"weekday": day, "start_time": "09:00", "end_time": "18:00", "is_active": True} for day in range(7)]
    assert client.put("/api/v1/business/availability", headers=headers, json=rules).status_code == 200
    return headers, service.json()["id"]


def _conversation(owner_id: str, buyer_id: str, *, last_sender: str, text: str) -> str:
    with SessionLocal() as db:
        listing = ServiceListing(
            author_id=owner_id, author_name="Züri Clean", listing_type="service", title="Haircut at home",
            description="Haircuts", category="beauty", canton="ZH", contact_type="in_app", contact_value="", status="approved",
        )
        db.add(listing)
        db.flush()
        row = ChatConversation(
            listing_id=listing.id, buyer_id=buyer_id, seller_id=owner_id, listing_type="service",
            listing_title="Haircut at home", listing_price="75 CHF", seller_name="Züri Clean",
            last_message_preview=text, last_message_sender_id=last_sender, last_message_at=datetime.now(timezone.utc),
        )
        db.add(row)
        db.commit()
        return row.id


def test_closed_days_take_the_day_out_of_booking_and_give_it_back() -> None:
    headers, service_id = _owner_with_hours()
    owner_id = _subject(headers)
    with SessionLocal() as db:
        db.get(BusinessProfile, owner_id).status = "approved"
        db.commit()
    day = (datetime.now(timezone.utc) + timedelta(days=5)).date().isoformat()

    def slots() -> int:
        response = client.get(f"/api/v1/businesses/{owner_id}/slots", params={"service_id": service_id, "date": day})
        assert response.status_code == 200, response.text
        return len(response.json())

    assert slots() == 9
    closed = client.put("/api/v1/business/closed-days", headers=headers, json={"days": [day, day], "closed": True})
    assert closed.status_code == 200, closed.text
    assert closed.json() == [day]
    # Closing a closed day changes nothing.
    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": [day], "closed": True}).json() == [day]
    assert client.get("/api/v1/business/closed-days", headers=headers).json() == [day]
    assert slots() == 0

    customer = _headers(premium=False)
    refused = client.post(f"/api/v1/businesses/{owner_id}/bookings", headers=customer, json={"service_id": service_id, "starts_at": f"{day}T09:00:00+00:00"})
    assert refused.status_code == 409

    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": [day], "closed": False}).json() == []
    assert slots() == 9


def test_closed_days_reject_the_past_and_belong_to_their_owner() -> None:
    headers, _ = _owner_with_hours()
    other, _ = _owner_with_hours()
    yesterday = (datetime.now(timezone.utc) - timedelta(days=2)).date().isoformat()
    far = (datetime.now(timezone.utc) + timedelta(days=500)).date().isoformat()
    soon = (datetime.now(timezone.utc) + timedelta(days=3)).date().isoformat()
    for day in (yesterday, far):
        assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": [day]}).status_code == 422
    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": []}).status_code == 422
    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": [soon]}).status_code == 200
    assert client.get("/api/v1/business/closed-days", headers=other).json() == []
    assert client.get("/api/v1/business/closed-days").status_code in {401, 403}
    assert client.get("/api/v1/business/closed-days", headers=_headers(premium=False)).status_code == 404


def test_free_slots_skip_closed_days_and_work_before_the_page_is_approved() -> None:
    headers, service_id = _owner_with_hours()
    first = client.get("/api/v1/business/free-slots", headers=headers, params={"service_id": service_id, "limit": 4})
    assert first.status_code == 200, first.text
    assert len(first.json()) == 4
    starts = [datetime.fromisoformat(item["starts_at"].replace("Z", "+00:00")) for item in first.json()]
    assert starts == sorted(starts)
    assert all(start > datetime.now(timezone.utc) for start in starts)

    # The server counts days in the business's own time zone, which is a day ahead of UTC around midnight.
    today = datetime.now(ZoneInfo("Europe/Zurich")).date()
    week = [(today + timedelta(days=offset)).isoformat() for offset in range(7)]
    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": week}).status_code == 200
    later = client.get("/api/v1/business/free-slots", headers=headers, params={"service_id": service_id}).json()
    assert len(later) == 3
    assert all(item["starts_at"][:10] > week[-1] for item in later)

    assert client.put("/api/v1/business/availability", headers=headers, json=[]).status_code == 200
    assert client.get("/api/v1/business/free-slots", headers=headers).json() == []


def test_lead_shows_the_last_message_and_moves_on_once_answered() -> None:
    headers, _ = _owner_with_hours()
    buyer = _headers(premium=False)
    owner_id, buyer_id = _subject(headers), _subject(buyer)
    conversation_id = _conversation(owner_id, buyer_id, last_sender=buyer_id, text="Is there a slot before Christmas?")

    lead = client.get("/api/v1/business/leads", headers=headers).json()[0]
    assert lead["status"] == "new"
    assert lead["subject"] == "Haircut at home"
    assert lead["subject_price"] == "75 CHF"
    assert lead["last_message"] == "Is there a slot before Christmas?"
    assert lead["last_message_mine"] is False
    assert client.get("/api/v1/business/dashboard", headers=headers).json()["leads"][0]["last_message"] == lead["last_message"]

    with SessionLocal() as db:
        row = db.get(ChatConversation, conversation_id)
        row.last_message_sender_id = owner_id
        row.last_message_preview = "Yes, Wednesday at ten"
        db.commit()
    answered = client.get("/api/v1/business/leads", headers=headers).json()[0]
    assert answered["status"] == "replied"
    assert answered["last_message_mine"] is True


def test_booking_from_a_lead_reaches_the_customer_without_their_email() -> None:
    headers, service_id = _owner_with_hours()
    buyer = _headers(premium=False)
    owner_id, buyer_id = _subject(headers), _subject(buyer)
    _conversation(owner_id, buyer_id, last_sender=buyer_id, text="Yes, please")
    lead = client.get("/api/v1/business/leads", headers=headers).json()[0]
    slot = client.get("/api/v1/business/free-slots", headers=headers, params={"service_id": service_id}).json()[0]

    booking = client.post("/api/v1/business/bookings", headers=headers, json={
        "lead_id": lead["id"], "service_id": service_id, "customer_name": lead["customer_name"],
        "starts_at": slot["starts_at"], "ends_at": slot["ends_at"], "status": "confirmed",
    })
    assert booking.status_code == 201, booking.text
    assert booking.json()["client_id"]
    assert client.get("/api/v1/business/leads", headers=headers).json()[0]["status"] == "booked"
    mine = client.get("/api/v1/businesses/me/bookings", headers=buyer).json()
    assert [item["id"] for item in mine] == [booking.json()["id"]]
    assert client.get("/api/v1/business/clients", headers=headers).json()[0]["email"] is None

    # The time is taken now.
    free = client.get("/api/v1/business/free-slots", headers=headers, params={"service_id": service_id}).json()
    assert slot["starts_at"] not in [item["starts_at"] for item in free]


def test_a_business_cannot_reach_strangers_or_read_their_chats() -> None:
    headers, service_id = _owner_with_hours()
    other_headers, other_service = _owner_with_hours()
    stranger = _headers(premium=False)
    stranger_id = _subject(stranger)
    foreign_chat = _conversation(_subject(other_headers), stranger_id, last_sender=stranger_id, text="My private words")

    for payload in ({"conversation_id": foreign_chat}, {"customer_user_id": stranger_id}, {"service_id": other_service}):
        refused = client.post("/api/v1/business/leads", headers=headers, json={"customer_name": "Someone", **payload})
        assert refused.status_code == 404, payload
    refused = client.post("/api/v1/business/clients", headers=headers, json={"display_name": "Someone", "customer_user_id": stranger_id})
    assert refused.status_code == 404

    # A row that already carries foreign ids stays harmless: no chat text, no booking or notice for the stranger.
    with SessionLocal() as db:
        row = BusinessLead(business_user_id=_subject(headers), conversation_id=foreign_chat, customer_user_id=stranger_id, customer_name="Someone")
        db.add(row)
        db.commit()
        lead_id = row.id
    lead = next(item for item in client.get("/api/v1/business/leads", headers=headers).json() if item["id"] == lead_id)
    assert lead["last_message"] is None and lead["subject"] is None
    slot = client.get("/api/v1/business/free-slots", headers=headers, params={"service_id": service_id}).json()[0]
    booking = client.post("/api/v1/business/bookings", headers=headers, json={
        "lead_id": lead_id, "service_id": service_id, "customer_name": "Someone",
        "starts_at": slot["starts_at"], "ends_at": slot["ends_at"], "status": "confirmed",
    })
    assert booking.status_code == 201, booking.text
    assert booking.json()["client_id"] is None
    assert client.get("/api/v1/businesses/me/bookings", headers=stranger).json() == []


def test_deleting_the_account_removes_closed_days() -> None:
    headers, _ = _owner_with_hours()
    owner_id = _subject(headers)
    day = (datetime.now(timezone.utc) + timedelta(days=3)).date().isoformat()
    assert client.put("/api/v1/business/closed-days", headers=headers, json={"days": [day]}).status_code == 200
    with SessionLocal() as db:
        assert db.query(BusinessClosedDay).filter_by(business_user_id=owner_id).count() == 1
        UserService.delete_account(db, user=db.get(User, owner_id))
        assert db.query(BusinessClosedDay).filter_by(business_user_id=owner_id).count() == 0


def test_a_customer_who_writes_again_opens_the_closed_lead() -> None:
    headers, _ = _owner_with_hours()
    buyer = _headers(premium=False)
    owner_id, buyer_id = _subject(headers), _subject(buyer)
    conversation_id = _conversation(owner_id, buyer_id, last_sender=owner_id, text="See you on Monday")
    lead = client.get("/api/v1/business/leads", headers=headers).json()[0]

    def status() -> str:
        return client.get("/api/v1/business/leads", headers=headers).json()[0]["status"]

    def customer_writes(when: datetime) -> None:
        with SessionLocal() as db:
            row = db.get(ChatConversation, conversation_id)
            row.last_message_sender_id, row.last_message_at = buyer_id, when
            db.commit()

    for closed in ("booked", "lost"):
        assert client.patch(f"/api/v1/business/leads/{lead['id']}", headers=headers, json={"status": closed}).status_code == 200
        # Closed without an answer to an older message: that stays closed.
        customer_writes(datetime.now(timezone.utc) - timedelta(hours=1))
        assert status() == closed
        customer_writes(datetime.now(timezone.utc) + timedelta(seconds=5))
        assert status() == "new"
