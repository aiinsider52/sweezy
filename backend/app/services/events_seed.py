"""Idempotent seed for public events Sweezy lists itself.

Christmas markets and Ukrainian community events in CH/DE/AT, researched by hand
and kept in ``backend/seeds/public_events.json``. Called from app startup:
every entry is inserted once (matched by title, city and first day), already
finished entries are skipped, and rows admins edited or removed later are not
touched again.
"""
from __future__ import annotations

import json
from datetime import datetime, time, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.orm import Session

from ..core.countries import default_currency, default_timezone, normalize_country_code, normalize_subdivision_code
from ..models.event_listing import EventListing

SEED_PATH = Path(__file__).resolve().parents[2] / "seeds" / "public_events.json"
ORGANIZER_FALLBACK = "Sweezy"
# Cover photos are freely licensed (Wikimedia Commons) and served by the website. Its Vercel address
# is used because Sunrise, a large Swiss provider, wrongly blocks sweezy.world as malware.
PHOTO_BASE_URL = "https://sweezylanding.vercel.app/event-photos"
OLD_PHOTO_BASE_URLS = ("https://www.sweezy.world/event-photos/",)


def _photo(entry: dict[str, Any]) -> tuple[str | None, str | None]:
    slug = entry.get("image")
    if not slug:
        return None, None
    if not all(ch.isalnum() or ch == "-" for ch in slug):
        raise ValueError(f"bad image slug for {entry['title']}: {slug}")
    credit = (entry.get("image_credit") or None) and entry["image_credit"][:200]
    return f"{PHOTO_BASE_URL}/{slug}.webp", credit


def load_public_events(path: Path = SEED_PATH) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    data = json.loads(path.read_text(encoding="utf-8"))
    return list(data.get("events", []))


def _local_to_utc(day: str, clock: str | None, tz: ZoneInfo, *, end_of_day: bool = False) -> datetime:
    date = datetime.strptime(day, "%Y-%m-%d").date()
    if clock:
        local_time = datetime.strptime(clock, "%H:%M").time()
    else:
        local_time = time(23, 0) if end_of_day else time(10, 0)
    local = datetime.combine(date, local_time, tzinfo=tz)
    # Stored naive in UTC, like the rest of the events table is compared.
    return local.astimezone(ZoneInfo("UTC")).replace(tzinfo=None)


def build_event(entry: dict[str, Any]) -> EventListing:
    country = normalize_country_code(entry["country"])
    subdivision = normalize_subdivision_code(country, entry["region"])
    if subdivision is None:
        raise ValueError(f"missing region for {entry['title']}")
    tz = ZoneInfo(default_timezone(country))
    starts_at = _local_to_utc(entry["starts_at"], entry.get("start_time"), tz)
    ends_at = _local_to_utc(entry["ends_at"], entry.get("end_time"), tz, end_of_day=True) if entry.get("ends_at") else None
    if ends_at is not None and ends_at < starts_at:
        ends_at = starts_at + timedelta(hours=3)
    url = entry["url"]
    if not url.startswith("https://"):
        raise ValueError(f"event link must be https: {url}")
    image_url, image_credit = _photo(entry)
    return EventListing(
        title=entry["title"][:120],
        description=entry["description"][:2000],
        category=entry.get("category", "culture"),
        canton=subdivision,
        country_code=country,
        subdivision_code=subdivision,
        currency_code=default_currency(country),
        city=entry["city"][:120],
        venue_name=(entry.get("venue") or None) and entry["venue"][:150],
        address=(entry.get("address") or None) and entry["address"][:255],
        starts_at=starts_at,
        ends_at=ends_at,
        is_free=bool(entry.get("is_free", True)),
        is_private=False,
        price_info=(entry.get("price") or None) and entry["price"][:100],
        contact_type="website",
        contact_value=url[:255],
        organizer_name=(entry.get("organizer") or ORGANIZER_FALLBACK)[:100],
        author_id=None,
        status="approved",
        is_verified=True,
        image_url=image_url,
        image_credit=image_credit,
    )


def seed_public_events(db: Session, *, now: datetime | None = None, entries: list[dict[str, Any]] | None = None) -> int:
    """Insert listed events that are still running and not yet in the table.

    Rows seeded before cover photos existed get their photo once, and photos on an old
    address move to the new one; a photo an admin set or removed later is left alone.
    """
    now = now or datetime.utcnow()
    changed = 0
    for entry in entries if entries is not None else load_public_events():
        event = build_event(entry)
        last_moment = event.ends_at or event.starts_at
        if last_moment < now:
            continue
        existing = db.scalar(
            select(EventListing).where(
                EventListing.title == event.title,
                EventListing.city == event.city,
                EventListing.starts_at == event.starts_at,
            )
        )
        if existing is not None:
            if event.image_url and not existing.image_url:
                existing.image_url = event.image_url
                existing.image_credit = event.image_credit
                changed += 1
            elif existing.image_url and existing.image_url.startswith(OLD_PHOTO_BASE_URLS):
                existing.image_url = f"{PHOTO_BASE_URL}/{existing.image_url.rsplit('/', 1)[-1]}"
                changed += 1
            continue
        db.add(event)
        changed += 1
    if changed:
        db.commit()
    return changed
