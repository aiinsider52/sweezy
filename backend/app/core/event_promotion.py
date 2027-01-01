from __future__ import annotations

from datetime import datetime, timedelta, timezone

MIN_PROMOTION_DAYS = 1
MAX_PROMOTION_DAYS = 90


def now_utc() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(value: datetime | None) -> datetime | None:
    """SQLite hands back naive datetimes; they are stored in UTC."""
    if value is None:
        return None
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def is_promotion_active(promoted_until: datetime | None, now: datetime | None = None) -> bool:
    until = as_utc(promoted_until)
    return until is not None and until > (now or now_utc())


def extended_promotion(promoted_until: datetime | None, days: int, now: datetime | None = None) -> datetime:
    """Add days on top of a running promotion, or start a new one from now."""
    now = now or now_utc()
    current = as_utc(promoted_until)
    start = current if current is not None and current > now else now
    return start + timedelta(days=days)
