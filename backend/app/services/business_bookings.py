"""The calendar of a business: free times, moving and changing a booking, and who hears about it.

Everything that takes or frees a time calls `lock_calendar` first and reads the bookings after it. Two requests for
the same time then come one after the other, and the second one sees the booking of the first."""

from __future__ import annotations

from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..models.business import (
    BusinessAvailabilityRule,
    BusinessBooking,
    BusinessClient,
    BusinessClosedDay,
    BusinessLead,
    BusinessProfile,
    BusinessService,
)
from ..schemas.business import BusinessBookingUpdate, PublicBookingSlot
from . import push_texts
from .push_notifications import enqueue_account_push

ACTIVE = ("requested", "confirmed")
DAYS_AHEAD = 93
SHORTEST_NOTICE = timedelta(minutes=15)
# The longest pause a service can have after itself, see BusinessServiceCreate.buffer_minutes.
LONGEST_BUFFER = timedelta(minutes=240)

Interval = tuple[datetime, datetime]


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(value: datetime) -> datetime:
    return value.astimezone(timezone.utc) if value.tzinfo else value.replace(tzinfo=timezone.utc)


def business_timezone(name: str | None) -> ZoneInfo:
    try:
        return ZoneInfo(name or "Europe/Zurich")
    except (ZoneInfoNotFoundError, ValueError, OSError):
        return ZoneInfo("Europe/Zurich")


def calendar_lock(owner_id: str):
    """FOR NO KEY UPDATE: other rows may still point to the business in the meantime, only the calendar waits."""
    return (
        select(BusinessProfile)
        .where(BusinessProfile.user_id == owner_id)
        .with_for_update(key_share=True)
        .execution_options(populate_existing=True)
    )


def lock_calendar(db: Session, owner_id: str) -> BusinessProfile:
    profile = db.execute(calendar_lock(owner_id)).scalar_one_or_none()
    if profile is None:
        raise HTTPException(status_code=404, detail={"code": "business_profile_required"})
    return profile


def booking_after_lock(db: Session, booking_id: str) -> BusinessBooking | None:
    """The row as it is now, not as this session saw it before it got the lock."""
    return db.get(BusinessBooking, booking_id, populate_existing=True)


def overlaps(db: Session, owner_id: str, starts_at: datetime, ends_at: datetime, excluding: str | None = None) -> bool:
    """For the business itself: it may shorten its own pauses, but not be in two places at once."""
    stmt = select(func.count()).select_from(BusinessBooking).where(
        BusinessBooking.business_user_id == owner_id,
        BusinessBooking.status.in_(ACTIVE),
        BusinessBooking.starts_at < ends_at,
        BusinessBooking.ends_at > starts_at,
    )
    if excluding:
        stmt = stmt.where(BusinessBooking.id != excluding)
    return (db.scalar(stmt) or 0) > 0


def busy_times(db: Session, owner_id: str, start: datetime, end: datetime, excluding: str | None = None) -> list[Interval]:
    """For customers: every booking together with the pause its own service needs afterwards."""
    stmt = (
        select(BusinessBooking.starts_at, BusinessBooking.ends_at, func.coalesce(BusinessService.buffer_minutes, 0))
        .outerjoin(BusinessService, BusinessService.id == BusinessBooking.service_id)
        .where(
            BusinessBooking.business_user_id == owner_id,
            BusinessBooking.status.in_(ACTIVE),
            BusinessBooking.starts_at < as_utc(end) + LONGEST_BUFFER,
            BusinessBooking.ends_at > as_utc(start) - LONGEST_BUFFER,
        )
    )
    if excluding:
        stmt = stmt.where(BusinessBooking.id != excluding)
    return [(as_utc(starts), as_utc(ends) + timedelta(minutes=buffer)) for starts, ends, buffer in db.execute(stmt)]


def _is_free(busy: list[Interval], starts_at: datetime, blocked_until: datetime) -> bool:
    return not any(start < blocked_until and end > starts_at for start, end in busy)


def _working_hours(db: Session, profile: BusinessProfile, day: date) -> list[Interval]:
    if db.get(BusinessClosedDay, (profile.user_id, day)):
        return []
    zone = business_timezone(profile.timezone)
    rules = db.execute(
        select(BusinessAvailabilityRule).where(
            BusinessAvailabilityRule.business_user_id == profile.user_id,
            BusinessAvailabilityRule.weekday == day.weekday(),
            BusinessAvailabilityRule.is_active.is_(True),
        )
    ).scalars().all()
    return [
        (
            # In UTC, so that adding minutes also counts right in the night the clocks change.
            as_utc(datetime.combine(day, time.fromisoformat(rule.start_time), tzinfo=zone)),
            as_utc(datetime.combine(day, time.fromisoformat(rule.end_time), tzinfo=zone)),
        )
        for rule in rules
    ]


def available_slots(db: Session, profile: BusinessProfile, service: BusinessService, day: date) -> list[PublicBookingSlot]:
    zone = business_timezone(profile.timezone)
    day_start = datetime.combine(day, time.min, tzinfo=zone)
    now = utcnow()
    if day_start > now.astimezone(zone) + timedelta(days=DAYS_AHEAD):
        raise HTTPException(status_code=422, detail={"code": "booking_too_far_ahead", "max_days": DAYS_AHEAD})
    hours = _working_hours(db, profile, day)
    if not hours:
        return []
    busy = busy_times(db, profile.user_id, day_start, day_start + timedelta(days=1))
    slots: list[PublicBookingSlot] = []
    duration = timedelta(minutes=service.duration_minutes)
    step = duration + timedelta(minutes=service.buffer_minutes)
    for cursor, window_end in hours:
        while cursor + duration <= window_end and len(slots) < 96:
            starts_at = as_utc(cursor)
            if starts_at > now + SHORTEST_NOTICE and _is_free(busy, starts_at, as_utc(cursor + step)):
                slots.append(PublicBookingSlot(starts_at=starts_at, ends_at=as_utc(cursor + duration)))
            cursor += step
    return slots


def reschedule_for_customer(db: Session, booking: BusinessBooking, starts_at: datetime) -> None:
    """A new time for the customer's own booking. The business has to confirm it again. The calendar is locked."""
    if booking.status not in ACTIVE:
        raise HTTPException(status_code=409, detail={"code": "booking_cannot_be_moved"})
    now = utcnow()
    if as_utc(booking.starts_at) <= now:
        raise HTTPException(status_code=409, detail={"code": "past_booking_cannot_be_moved"})
    starts_at = as_utc(starts_at)
    if starts_at == as_utc(booking.starts_at):
        return
    if starts_at > now + timedelta(days=DAYS_AHEAD):
        raise HTTPException(status_code=422, detail={"code": "booking_too_far_ahead", "max_days": DAYS_AHEAD})
    profile = db.get(BusinessProfile, booking.business_user_id)
    service = db.get(BusinessService, booking.service_id) if booking.service_id else None
    # The business may have given this customer more time than the service usually takes.
    ends_at = starts_at + (as_utc(booking.ends_at) - as_utc(booking.starts_at))
    blocked_until = ends_at + timedelta(minutes=service.buffer_minutes if service else 0)
    day = starts_at.astimezone(business_timezone(profile.timezone)).date()
    if (
        starts_at <= now + SHORTEST_NOTICE
        or not any(opens <= starts_at and ends_at <= closes for opens, closes in _working_hours(db, profile, day))
        or not _is_free(busy_times(db, booking.business_user_id, starts_at, blocked_until, booking.id), starts_at, blocked_until)
    ):
        raise HTTPException(status_code=409, detail={"code": "booking_slot_unavailable"})
    booking.starts_at, booking.ends_at, booking.status = starts_at, ends_at, "requested"
    _follow_with_lead(db, booking, waiting=True)
    tell_business(db, booking, "booking_moved_by_customer", "business_booking_request")


def change_by_business(db: Session, booking: BusinessBooking, payload: BusinessBookingUpdate) -> None:
    """What the owner or the team changes. The calendar is locked."""
    values = {
        key: value
        for key, value in payload.model_dump(exclude_unset=True).items()
        if value is not None or key in {"location", "price_cents"}
    }
    old_start, old_end, old_status = as_utc(booking.starts_at), as_utc(booking.ends_at), booking.status
    starts_at = as_utc(values["starts_at"]) if "starts_at" in values else old_start
    if "ends_at" in values:
        ends_at = as_utc(values["ends_at"])
    else:
        ends_at = starts_at + (old_end - old_start)
    if ends_at <= starts_at:
        raise HTTPException(status_code=422, detail="ends_at must be after starts_at")
    status = values.get("status", old_status)
    check_no_show(status, starts_at)
    moved = (starts_at, ends_at) != (old_start, old_end)
    # Notes and prices of bookings that overlap already can still be written.
    if status in ACTIVE and (moved or old_status not in ACTIVE) and overlaps(
        db, booking.business_user_id, starts_at, ends_at, booking.id
    ):
        raise HTTPException(status_code=409, detail={"code": "booking_conflict"})
    for key, value in values.items():
        setattr(booking, key, value)
    booking.starts_at, booking.ends_at = starts_at, ends_at

    client = _client_of(booking, db)
    if client:
        client.last_activity_at = utcnow()
        if old_status != "completed" and status == "completed":
            client.completed_count += 1
            client.total_spend_cents += booking.price_cents or 0
    if starts_at != old_start and status in ACTIVE:
        _follow_with_lead(db, booking, waiting=False)
        if starts_at > utcnow():
            tell_customer(db, booking, "booking_moved")
    elif status != old_status and status != "no_show":
        kind = "booking_requested_again" if status == "requested" else f"booking_{status}"
        tell_customer(db, booking, kind)


def check_no_show(status: str, starts_at: datetime) -> None:
    if status == "no_show" and as_utc(starts_at) > utcnow():
        raise HTTPException(status_code=409, detail={"code": "booking_not_started"})


def _client_of(booking: BusinessBooking, db: Session) -> BusinessClient | None:
    client = db.get(BusinessClient, booking.client_id) if booking.client_id else None
    return client if client and client.business_user_id == booking.business_user_id else None


def _follow_with_lead(db: Session, booking: BusinessBooking, *, waiting: bool) -> None:
    lead = db.get(BusinessLead, booking.lead_id) if booking.lead_id else None
    if lead and lead.business_user_id == booking.business_user_id:
        lead.desired_at = booking.starts_at
        if waiting:
            lead.next_action = push_texts.CONFIRM_BOOKING[push_texts.locale_of(db, booking.business_user_id)]


def tell_business(db: Session, booking: BusinessBooking, kind: str, event_type: str) -> None:
    owner_id = booking.business_user_id
    enqueue_account_push(
        db,
        event_key=f"{kind}:{booking.id}:{int(utcnow().timestamp())}",
        recipient_id=owner_id,
        event_type=event_type,
        kind=kind,
        params={"customer": booking.customer_name, **booking_words(db, booking, owner_id)},
        target_type="business_booking",
        target_id=booking.id,
        data={"booking_id": booking.id, "service_id": booking.service_id, "status": booking.status},
    )


def customer_push_key(booking_id: str) -> str:
    return f"business-booking-status:{booking_id}:"


def tell_customer(db: Session, booking: BusinessBooking, kind: str) -> None:
    client = _client_of(booking, db)
    if client is None or not client.customer_user_id:
        return
    enqueue_account_push(
        db,
        # The time belongs to it: a booking can be moved or confirmed more than once.
        event_key=f"{customer_push_key(booking.id)}{kind}:{int(utcnow().timestamp())}",
        recipient_id=client.customer_user_id,
        event_type="business_booking_status",
        kind=kind,
        params=booking_words(db, booking, client.customer_user_id),
        target_type="booking",
        target_id=booking.id,
        data={"booking_id": booking.id, "business_user_id": booking.business_user_id, "status": booking.status},
    )


def booking_words(db: Session, booking: BusinessBooking, reader_id: str, *, read_at: datetime | None = None) -> dict[str, str]:
    """The names and the time in a push. Times are those of the business: that is where the clock hangs."""
    locale = push_texts.locale_of(db, reader_id)
    profile = db.get(BusinessProfile, booking.business_user_id)
    service = db.get(BusinessService, booking.service_id) if booking.service_id else None
    zone = business_timezone(profile.timezone if profile else None)
    return {
        "business": profile.display_name if profile else "Sweezy",
        "service": push_texts.service_name(service.title if service else None, locale),
        "when": push_texts.moment(as_utc(booking.starts_at), zone, locale, read_at=read_at),
    }
