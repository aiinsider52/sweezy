from __future__ import annotations

import uuid
from datetime import datetime, timedelta

from fastapi.testclient import TestClient
from sqlalchemy import delete, select

from backend.app.core.database import SessionLocal
from backend.app.main import app
from backend.app.models.event_listing import EventListing
from backend.app.services.events_seed import PHOTO_BASE_URL, build_event, load_public_events, seed_public_events

client = TestClient(app)


def _entry(**overrides: object) -> dict[str, object]:
    entry: dict[str, object] = {
        "title": f"Test Wintermarkt {uuid.uuid4().hex[:6]}",
        "description": "Різдвяний ярмарок біля вокзалу: глінтвейн, подарунки та ремесла.",
        "category": "culture",
        "country": "CH",
        "region": "ZH",
        "city": "Zürich",
        "venue": "Hauptbahnhof",
        "address": "Bahnhofplatz",
        "starts_at": "2026-11-20",
        "ends_at": "2026-12-24",
        "is_free": True,
        "url": "https://example.org/market",
        "organizer": "Market organiser",
    }
    entry.update(overrides)
    return entry


def _cleanup(titles: list[str]) -> None:
    with SessionLocal() as db:
        db.execute(delete(EventListing).where(EventListing.title.in_(titles)))
        db.commit()


def test_seed_inserts_once_and_skips_finished_events():
    running = _entry()
    finished = _entry(starts_at="2026-11-01", ends_at="2026-11-30")
    now = datetime(2026, 12, 18, 12, 0)
    try:
        with SessionLocal() as db:
            assert seed_public_events(db, now=now, entries=[running, finished]) == 1
            assert seed_public_events(db, now=now, entries=[running, finished]) == 0
            row = db.scalar(select(EventListing).where(EventListing.title == running["title"]))
            assert row is not None
            assert row.status == "approved"
            assert row.is_verified is True
            assert row.author_id is None
            assert row.contact_type == "website"
            assert row.contact_value == "https://example.org/market"
            assert row.subdivision_code == "ZH"
            assert row.currency_code == "CHF"
    finally:
        _cleanup([str(running["title"]), str(finished["title"])])


def test_running_market_is_listed_as_upcoming():
    """A market that opened in November still shows while it runs."""
    start = datetime.utcnow() - timedelta(days=20)
    end = datetime.utcnow() + timedelta(days=5)
    entry = _entry(starts_at=start.strftime("%Y-%m-%d"), ends_at=end.strftime("%Y-%m-%d"))
    try:
        with SessionLocal() as db:
            assert seed_public_events(db, entries=[entry]) == 1
        response = client.get("/api/v1/events/", params={"country_code": "CH", "per_page": 100})
        assert response.status_code == 200
        titles = [item["title"] for item in response.json()["items"]]
        assert entry["title"] in titles
        item = next(i for i in response.json()["items"] if i["title"] == entry["title"])
        assert item["contact_type"] == "website"
        assert item["website_url"] == "https://example.org/market"
        assert "contact_value" not in item
        detail = client.get(f"/api/v1/events/{item['id']}").json()
        assert detail["website_url"] == "https://example.org/market"
    finally:
        _cleanup([str(entry["title"])])


def test_german_and_austrian_regions_and_local_times():
    berlin = build_event(_entry(country="DE", region="BE", city="Berlin", start_time="19:30", starts_at="2026-12-27", ends_at="2026-12-27", end_time="22:00"))
    assert berlin.subdivision_code == "DE-BE"
    assert berlin.currency_code == "EUR"
    # 19:30 in Berlin in winter is 18:30 UTC.
    assert berlin.starts_at == datetime(2026, 12, 27, 18, 30)
    vienna = build_event(_entry(country="AT", region="9", city="Wien"))
    assert vienna.subdivision_code == "AT-9"


def test_bundled_events_are_valid():
    entries = load_public_events()
    assert entries, "public_events.json should list events"
    titles = set()
    for entry in entries:
        event = build_event(entry)
        assert event.contact_value.startswith("https://")
        assert event.category in {"community", "kids", "education", "career", "legal", "health", "language", "culture", "sports", "other"}
        assert len(event.description) >= 40
        key = (event.title, event.city, event.starts_at)
        assert key not in titles, f"duplicate {key}"
        titles.add(key)


def test_users_cannot_post_website_contact():
    import pytest
    from pydantic import ValidationError

    from backend.app.schemas.events import EventListingCreate

    with pytest.raises(ValidationError):
        EventListingCreate(
            title="Community evening",
            description="Meet other Ukrainians in Zürich over tea.",
            category="community",
            country_code="CH",
            subdivision_code="ZH",
            city="Zürich",
            starts_at=datetime(2027, 1, 10, 18, 0),
            contact_type="website",
            contact_value="https://example.org",
            organizer_name="Someone",
        )


def test_cover_photo_is_set_and_backfilled_once():
    plain = _entry()
    with_photo = dict(plain, image="zurich-polarzauber", image_credit="A. Author · CC BY-SA 4.0 · Wikimedia Commons")
    now = datetime(2026, 12, 18, 12, 0)
    try:
        with SessionLocal() as db:
            # Seeded before photos existed.
            assert seed_public_events(db, now=now, entries=[plain]) == 1
            row = db.scalar(select(EventListing).where(EventListing.title == plain["title"]))
            assert row.image_url is None
            # The next start fills the photo in, once.
            assert seed_public_events(db, now=now, entries=[with_photo]) == 1
            assert seed_public_events(db, now=now, entries=[with_photo]) == 0
            db.refresh(row)
            photo = f"{PHOTO_BASE_URL}/zurich-polarzauber.webp"
            assert row.image_url == photo
            assert row.image_credit.startswith("A. Author")
            # A row with the address that Sunrise blocks moves to the new one, once.
            row.image_url = "https://www.sweezy.world/event-photos/zurich-polarzauber.webp"
            db.commit()
            assert seed_public_events(db, now=now, entries=[with_photo]) == 1
            assert seed_public_events(db, now=now, entries=[with_photo]) == 0
            db.refresh(row)
            assert row.image_url == photo
            # An admin's own photo is not replaced.
            row.image_url = "https://example.org/own.jpg"
            db.commit()
            assert seed_public_events(db, now=now, entries=[with_photo]) == 0
            db.refresh(row)
            assert row.image_url == "https://example.org/own.jpg"
        listed = client.get(f"/api/v1/events/{row.id}").json()
        assert listed["image_url"] == "https://example.org/own.jpg"
        assert "image_credit" in listed
    finally:
        _cleanup([str(plain["title"])])


def test_image_slug_is_checked():
    import pytest

    with pytest.raises(ValueError):
        build_event(_entry(image="../etc/passwd"))
