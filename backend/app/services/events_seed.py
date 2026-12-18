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
    )


def seed_public_events(db: Session, *, now: datetime | None = None, entries: list[dict[str, Any]] | None = None) -> int:
    """Insert listed events that are still running and not yet in the table."""
    now = now or datetime.utcnow()
    inserted = 0
    for entry in entries if entries is not None else load_public_events():
        event = build_event(entry)
        last_moment = event.ends_at or event.starts_at
        if last_moment < now:
            continue
        exists = db.scalar(
            select(EventListing.id).where(
                EventListing.title == event.title,
                EventListing.city == event.city,
                EventListing.starts_at == event.starts_at,
            )
        )
        if exists:
            continue
        db.add(event)
        inserted += 1
    if inserted:
        db.commit()
    return inserted
