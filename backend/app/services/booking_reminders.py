"""Reminders for customers a day and two hours before, and the morning summary for a business.

Nothing is planned ahead. Every run looks which reminder is due now and at the booking as it is now, so a cancelled or
moved booking never gets an old one."""

from __future__ import annotations

from collections import defaultdict
from collections.abc import Callable
from datetime import datetime, time, timedelta, timezone

from sqlalchemy import and_, or_, select
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.database import SessionLocal
from ..core.logging import get_logger
from ..models.business import BusinessBooking, BusinessClient, BusinessProfile
from ..models.chat import NotificationOutbox
from ..models.notification import NotificationPreference
from . import push_texts
from .business_bookings import ACTIVE, as_utc, booking_words, business_timezone, customer_push_key
from .push_notifications import enqueue_account_notification, enqueue_account_push

log = get_logger(module="booking_reminders")

SECOND_REMINDER_MINUTES = 120
# A reminder is something the person asked for by booking, so its night is shorter than that of a digest.
QUIET_START, QUIET_END = time(22, 0), time(7, 0)
# How late a reminder may come after a restart of the server, and how close to the start it still helps.
PATIENCE = timedelta(hours=3)
TOO_LATE = timedelta(minutes=30)


def _after_the_night(moment: datetime, zone) -> datetime:
    local = moment.astimezone(zone)
    if QUIET_END <= local.time() < QUIET_START:
        return moment
    day = local.date() if local.time() < QUIET_END else local.date() + timedelta(days=1)
    return datetime.combine(day, QUIET_END, tzinfo=zone).astimezone(timezone.utc)


def _due_lead(booking: BusinessBooking, zone, now: datetime) -> int | None:
    """Which reminder has to go out now: its minutes before the start."""
    if booking.reminder_minutes <= 0:
        return None
    starts_at = as_utc(booking.starts_at)
    if starts_at - now < TOO_LATE:
        return None
    # The nearest one first: after a long pause of the server one reminder is enough.
    for lead in sorted({booking.reminder_minutes, min(booking.reminder_minutes, SECOND_REMINDER_MINUTES)}):
        planned = starts_at - timedelta(minutes=lead)
        if as_utc(booking.created_at) > planned:
            continue
        send_at = _after_the_night(planned, zone)
        if send_at <= now < send_at + PATIENCE:
            return lead
    return None


def _just_told(db: Session, booking_id: str, now: datetime) -> bool:
    """Booked, confirmed or moved a moment ago: the person has just read the time."""
    return db.scalar(
        select(NotificationOutbox.id)
        .where(
            NotificationOutbox.event_key.like(f"{customer_push_key(booking_id)}%"),
            NotificationOutbox.created_at > now - PATIENCE,
        )
        .limit(1)
    ) is not None


def _customer_reminders(db: Session, now: datetime) -> int:
    rows = db.execute(
        select(BusinessBooking, BusinessClient.customer_user_id, BusinessProfile.timezone, NotificationPreference.timezone)
        .join(BusinessClient, BusinessClient.id == BusinessBooking.client_id)
        .join(BusinessProfile, BusinessProfile.user_id == BusinessBooking.business_user_id)
        .outerjoin(NotificationPreference, NotificationPreference.user_id == BusinessClient.customer_user_id)
        .where(
            BusinessBooking.status == "confirmed",
            BusinessClient.customer_user_id.is_not(None),
            BusinessBooking.starts_at > now,
            # Most remind a day ahead. The longer ones are rare enough to be looked at every time.
            or_(
                BusinessBooking.starts_at < now + timedelta(hours=36),
                and_(
                    BusinessBooking.reminder_minutes > 24 * 60,
                    BusinessBooking.starts_at < now + timedelta(days=31),
                ),
            ),
        )
    ).all()
    sent = 0
    for booking, customer_id, business_zone, own_zone in rows:
        lead = _due_lead(booking, business_timezone(own_zone or business_zone), now)
        if lead is None:
            continue
        starts = int(as_utc(booking.starts_at).timestamp())
        event_key = f"business-booking-reminder:{booking.id}:{lead}:{starts}"
        if _just_told(db, booking.id, now):
            continue
        sent += enqueue_account_push(
            db,
            event_key=event_key,
            recipient_id=customer_id,
            # The type every published app already opens with "My bookings".
            event_type="business_booking_status",
            kind="booking_reminder",
            params=booking_words(db, booking, customer_id, read_at=now),
            target_type="booking",
            target_id=booking.id,
            data={
                "booking_id": booking.id,
                "business_user_id": booking.business_user_id,
                "status": booking.status,
                "reminder_minutes": lead,
            },
        )
    return sent


def _business_mornings(db: Session, now: datetime) -> int:
    calendars: dict[tuple[str, str], list[BusinessBooking]] = defaultdict(list)
    for booking, zone_name in db.execute(
        select(BusinessBooking, BusinessProfile.timezone)
        .join(BusinessProfile, BusinessProfile.user_id == BusinessBooking.business_user_id)
        .where(
            BusinessBooking.status.in_(ACTIVE),
            BusinessBooking.starts_at > now - timedelta(hours=14),
            BusinessBooking.starts_at < now + timedelta(hours=26),
        )
        .order_by(BusinessBooking.starts_at)
    ):
        calendars[(booking.business_user_id, zone_name)].append(booking)
    sent = 0
    for (owner_id, zone_name), bookings in calendars.items():
        zone = business_timezone(zone_name)
        local = now.astimezone(zone)
        today = [item for item in bookings if as_utc(item.starts_at).astimezone(zone).date() == local.date()]
        if not today or not time(6, 0) <= local.time() < time(11, 0):
            continue
        first = as_utc(today[0].starts_at).astimezone(zone)
        # An hour before the first customer, between seven and eight.
        send_at = min(max((first - timedelta(hours=1)).time(), time(7, 0)), time(8, 0)) if first.hour >= 1 else time(7, 0)
        if local.time() < send_at:
            continue
        # All of them were booked after that moment: the owner has just heard about each one.
        since = as_utc(datetime.combine(local.date(), send_at, tzinfo=zone))
        if all(as_utc(item.created_at) >= since for item in today):
            continue
        event_key = f"business-day:{owner_id}:{local.date().isoformat()}"
        if db.scalar(select(NotificationOutbox.id).where(NotificationOutbox.event_key == event_key)):
            continue
        title, body = push_texts.business_day(
            push_texts.locale_of(db, owner_id),
            bookings=len(today),
            first=f"{first:%H:%M}",
            waiting=sum(item.status == "requested" for item in today),
        )
        enqueue_account_notification(
            db,
            event_key=event_key,
            recipient_id=owner_id,
            event_type="business_day_summary",
            title=title,
            body=body,
            data={"target_type": "business_booking", "target_id": today[0].id, "booking_id": today[0].id},
        )
        sent += 1
    return sent


def run_booking_jobs(now: datetime | None = None) -> dict[str, int]:
    now = now or datetime.now(timezone.utc)
    if not get_settings().PUSH_NOTIFICATIONS_ENABLED:
        return {}
    jobs: tuple[tuple[str, Callable[[Session, datetime], int]], ...] = (
        ("booking_reminders", _customer_reminders),
        ("business_mornings", _business_mornings),
    )
    results: dict[str, int] = {}
    for name, job in jobs:
        with SessionLocal() as db:
            try:
                results[name] = job(db, now)
                db.commit()
            except Exception as exc:
                db.rollback()
                log.error("booking_job_failed", job=name, error=str(exc))
    return results
