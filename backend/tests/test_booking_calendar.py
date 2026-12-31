"""One time belongs to one customer, both sides hear about changes in their own language, and reminders come on time."""

from __future__ import annotations

import json
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.dialects import postgresql

from backend.app.core.config import get_settings
from backend.app.core.database import SessionLocal
from backend.app.main import app
from backend.app.models.business import BusinessBooking, BusinessProfile, BusinessService
from backend.app.models.chat import NotificationOutbox
from backend.app.models.notification import NotificationPreference
from backend.app.services import booking_reminders, business_bookings
from backend.tests.test_business_mode import _owner_with_hours
from backend.tests.test_business_pro import _headers, _subject

client = TestClient(app)
ZURICH = ZoneInfo("Europe/Zurich")


@pytest.fixture(autouse=True)
def pushes_on(monkeypatch):
    monkeypatch.setattr(get_settings(), "PUSH_NOTIFICATIONS_ENABLED", True)


def _open_business(*, buffer: int = 0) -> tuple[dict[str, str], str, str]:
    headers, service_id = _owner_with_hours()
    owner_id = _subject(headers)
    with SessionLocal() as db:
        db.get(BusinessProfile, owner_id).status = "approved"
        db.get(BusinessService, service_id).buffer_minutes = buffer
        db.commit()
    return headers, owner_id, service_id


def _speaks(user_id: str, locale: str) -> None:
    with SessionLocal() as db:
        row = db.get(NotificationPreference, user_id) or NotificationPreference(user_id=user_id)
        row.locale, row.timezone = locale, "Europe/Zurich"
        db.add(row)
        db.commit()


def _at(hour: int, *, days: int = 5) -> str:
    day = (datetime.now(ZURICH) + timedelta(days=days)).date()
    return datetime.combine(day, time(hour), tzinfo=ZURICH).isoformat()


def _moment(value: str) -> datetime:
    # SQLite forgets the time zone.
    return business_bookings.as_utc(datetime.fromisoformat(value.replace("Z", "+00:00")))


def _book(owner_id: str, service_id: str, starts_at: str, headers: dict[str, str] | None = None):
    return client.post(
        f"/api/v1/businesses/{owner_id}/bookings",
        headers=headers or _headers(premium=False),
        json={"service_id": service_id, "starts_at": starts_at},
    )


def _payloads(*conditions) -> list[dict]:
    with SessionLocal() as db:
        rows = db.scalars(select(NotificationOutbox).where(*conditions).order_by(NotificationOutbox.created_at)).all()
        return [json.loads(row.payload_json) for row in rows]


def _pushes(user_id: str, kind: str) -> list[dict]:
    return _payloads(NotificationOutbox.recipient_id == user_id, NotificationOutbox.event_type == kind)


def _words(push: dict) -> str:
    return " ".join(push["aps"]["alert"].values())


def test_requests_for_one_calendar_wait_for_each_other_on_postgres() -> None:
    # SQLite has no row locks, so the statement itself is checked.
    sql = str(business_bookings.calendar_lock("owner").compile(dialect=postgresql.dialect()))
    assert "FOR NO KEY UPDATE" in sql


def test_every_way_into_the_calendar_takes_the_lock_first(monkeypatch) -> None:
    headers, owner_id, service_id = _open_business()
    locked: list[str] = []
    real = business_bookings.lock_calendar

    def spy(db, owner):
        locked.append(owner)
        return real(db, owner)

    monkeypatch.setattr(business_bookings, "lock_calendar", spy)
    customer = _headers(premium=False)
    booked = _book(owner_id, service_id, _at(10), customer)
    assert booked.status_code == 201, booked.text
    booking_id = booked.json()["id"]
    moved = client.post(f"/api/v1/business/bookings/{booking_id}/reschedule", headers=customer, json={"starts_at": _at(11)})
    assert moved.status_code == 200, moved.text
    changed = client.patch(f"/api/v1/business/bookings/{booking_id}", headers=headers, json={"starts_at": _at(12)})
    assert changed.status_code == 200, changed.text
    assert locked == [owner_id] * 3


def test_a_taken_time_and_the_pause_after_it_cannot_be_booked() -> None:
    headers, owner_id, service_id = _open_business(buffer=30)
    assert _book(owner_id, service_id, _at(9)).status_code == 201
    # A shorter service without a pause of its own still has to leave the first one its half hour.
    short = client.post("/api/v1/business/services", headers=headers, json={"title": "Beard", "duration_minutes": 30, "price_cents": 3000})
    assert short.status_code == 201, short.text
    for taken in (_at(9), _at(10)):
        assert _book(owner_id, short.json()["id"], taken).status_code == 409
    assert _book(owner_id, short.json()["id"], _at(11)).status_code == 201


def test_a_customer_moves_the_own_booking_and_the_owner_hears_it_in_german() -> None:
    _headers_of_owner, owner_id, service_id = _open_business()
    _speaks(owner_id, "de")
    customer, stranger = _headers(premium=False), _headers(premium=False)
    booking_id = _book(owner_id, service_id, _at(9), customer).json()["id"]
    assert _book(owner_id, service_id, _at(12)).status_code == 201
    client.patch(f"/api/v1/business/bookings/{booking_id}", headers=_headers_of_owner, json={"status": "confirmed"})
    url = f"/api/v1/business/bookings/{booking_id}/reschedule"

    assert client.post(url, headers=stranger, json={"starts_at": _at(14)}).status_code == 404
    taken = client.post(url, headers=customer, json={"starts_at": _at(12)})
    assert (taken.status_code, taken.json()["detail"]["code"]) == (409, "booking_slot_unavailable")
    # Overlapping with itself is no conflict.
    moved = client.post(url, headers=customer, json={"starts_at": _at(10)})
    assert moved.status_code == 200, moved.text
    assert moved.json()["status"] == "requested"
    assert _moment(moved.json()["starts_at"]) == _moment(_at(10))

    push = _pushes(owner_id, "business_booking_request")[-1]
    assert (push["target_type"], push["target_id"]) == ("business_booking", booking_id)
    assert "10:00" in _words(push) and "Neue Zeit" in _words(push)

    assert client.post(f"/api/v1/businesses/me/bookings/{booking_id}/cancel", headers=customer).status_code == 200
    assert client.post(url, headers=customer, json={"starts_at": _at(15)}).status_code == 409


def test_the_owner_moves_a_booking_and_the_customer_is_told() -> None:
    headers, owner_id, service_id = _open_business()
    customer = _headers(premium=False)
    customer_id = _subject(customer)
    _speaks(customer_id, "en")
    booking_id = _book(owner_id, service_id, _at(9), customer).json()["id"]
    url = f"/api/v1/business/bookings/{booking_id}"
    changed = client.patch(url, headers=headers, json={"starts_at": _at(16), "status": "confirmed"})
    assert changed.status_code == 200, changed.text
    # Only the start was sent, so the booking keeps its length.
    assert _moment(changed.json()["ends_at"]) == _moment(_at(17))
    pushes = _pushes(customer_id, "business_booking_status")
    assert len(pushes) == 1
    assert "16:00" in _words(pushes[0]) and pushes[0]["target_type"] == "booking"

    early = client.patch(url, headers=headers, json={"status": "no_show"})
    assert (early.status_code, early.json()["detail"]["code"]) == (409, "booking_not_started")


def _reminded(booking_id: str) -> list[tuple[int, str]]:
    pushes = _payloads(NotificationOutbox.event_key.like(f"business-booking-reminder:{booking_id}:%"))
    return sorted((push["reminder_minutes"], _words(push)) for push in pushes)


def test_reminders_come_a_day_and_two_hours_before_but_not_at_night() -> None:
    headers, owner_id, service_id = _open_business()
    customer = _headers(premium=False)
    _speaks(_subject(customer), "de")
    booking_id = _book(owner_id, service_id, _at(15), customer).json()["id"]
    start = datetime.fromisoformat(_at(15)).astimezone(timezone.utc)

    # Not confirmed yet: there is nothing to remind of.
    booking_reminders.run_booking_jobs(start - timedelta(hours=24))
    assert _reminded(booking_id) == []
    client.patch(f"/api/v1/business/bookings/{booking_id}", headers=headers, json={"status": "confirmed"})

    booking_reminders.run_booking_jobs(start - timedelta(hours=25))
    assert _reminded(booking_id) == []
    for _ in range(2):
        booking_reminders.run_booking_jobs(start - timedelta(hours=24))
    assert [lead for lead, _ in _reminded(booking_id)] == [1440]
    assert "15:00" in _reminded(booking_id)[0][1]
    booking_reminders.run_booking_jobs(start - timedelta(hours=2))
    assert [lead for lead, _ in _reminded(booking_id)] == [120, 1440]

    # Moved to 08:00: two hours before is 06:00, so this one waits until 07:00.
    early = start - timedelta(hours=7)
    with SessionLocal() as db:
        db.get(BusinessBooking, booking_id).starts_at = early
        db.commit()
    before = len(_reminded(booking_id))
    booking_reminders.run_booking_jobs(early - timedelta(hours=2))
    assert len(_reminded(booking_id)) == before
    booking_reminders.run_booking_jobs(early - timedelta(hours=1))
    assert len(_reminded(booking_id)) == before + 1


def test_the_owner_gets_one_summary_in_the_morning() -> None:
    _, owner_id, service_id = _open_business()
    _speaks(owner_id, "uk")
    first = _book(owner_id, service_id, _at(9)).json()["id"]
    _book(owner_id, service_id, _at(14))
    morning = datetime.fromisoformat(_at(9)).astimezone(timezone.utc)
    booking_reminders.run_booking_jobs(morning - timedelta(hours=2, minutes=30))
    assert _pushes(owner_id, "business_day_summary") == []
    booking_reminders.run_booking_jobs(morning - timedelta(minutes=50))
    booking_reminders.run_booking_jobs(morning - timedelta(minutes=30))
    summary = _pushes(owner_id, "business_day_summary")
    assert len(summary) == 1
    assert summary[0]["target_id"] == first
    assert "2" in _words(summary[0]) and "09:00" in _words(summary[0])


def test_no_summary_when_everything_was_booked_the_same_morning() -> None:
    _, owner_id, service_id = _open_business()
    booking_id = _book(owner_id, service_id, _at(14)).json()["id"]
    morning = datetime.fromisoformat(_at(9)).astimezone(timezone.utc)
    with SessionLocal() as db:
        db.get(BusinessBooking, booking_id).created_at = morning - timedelta(minutes=30)
        db.commit()
    booking_reminders.run_booking_jobs(morning)
    assert _pushes(owner_id, "business_day_summary") == []
    with SessionLocal() as db:
        db.get(BusinessBooking, booking_id).created_at = morning - timedelta(hours=12)
        db.commit()
    booking_reminders.run_booking_jobs(morning)
    assert len(_pushes(owner_id, "business_day_summary")) == 1


@pytest.mark.parametrize(("day", "hours"), [(date(2027, 3, 28), 5), (date(2027, 10, 31), 7)])
def test_every_slot_is_a_full_hour_in_the_night_the_clocks_change(monkeypatch, day: date, hours: int) -> None:
    headers, owner_id, service_id = _open_business()
    rules = [{"weekday": 6, "start_time": "00:00", "end_time": "06:00", "is_active": True}]
    assert client.put("/api/v1/business/availability", headers=headers, json=rules).status_code == 200
    now = datetime.combine(day, time(12), tzinfo=timezone.utc) - timedelta(days=2)
    monkeypatch.setattr(business_bookings, "utcnow", lambda: now)
    with SessionLocal() as db:
        slots = business_bookings.available_slots(
            db, db.get(BusinessProfile, owner_id), db.get(BusinessService, service_id), day
        )
    assert len({slot.starts_at for slot in slots}) == len(slots) == hours
    assert all(slot.ends_at - slot.starts_at == timedelta(hours=1) for slot in slots)


def test_a_very_long_list_of_bookings_loses_the_oldest_and_not_the_next() -> None:
    headers, owner_id, service_id = _open_business()
    long_ago = datetime.now(timezone.utc) - timedelta(days=3000)
    with SessionLocal() as db:
        db.add_all(
            BusinessBooking(
                business_user_id=owner_id, customer_name="Earlier", status="completed",
                starts_at=long_ago + timedelta(days=number), ends_at=long_ago + timedelta(days=number, hours=1),
            )
            for number in range(2000)
        )
        db.commit()
    next_id = _book(owner_id, service_id, _at(9)).json()["id"]
    rows = client.get("/api/v1/business/bookings", headers=headers).json()
    assert rows[-1]["id"] == next_id
    starts = [_moment(row["starts_at"]) for row in rows]
    assert starts == sorted(starts)


def test_the_cabinet_shows_the_next_customers_even_after_many_old_bookings() -> None:
    headers, owner_id, service_id = _open_business()
    with SessionLocal() as db:
        for number in range(25):
            start = datetime.now(timezone.utc) - timedelta(days=30 + number)
            db.add(BusinessBooking(
                business_user_id=owner_id, service_id=service_id, customer_name="Earlier", status="completed",
                starts_at=start, ends_at=start + timedelta(hours=1),
            ))
        db.commit()
    next_id = _book(owner_id, service_id, _at(9)).json()["id"]
    dashboard = client.get("/api/v1/business/dashboard", headers=headers).json()
    assert [item["id"] for item in dashboard["bookings"]] == [next_id]
    assert dashboard["upcoming_bookings"] == 1
