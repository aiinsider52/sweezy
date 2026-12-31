"""The words of every push about an account, a booking or a business, in the language of the person who gets it.

Texts of the pushes that bring people back (events nearby, new listings) are in `engagement_push.py`.
"""

from __future__ import annotations

from datetime import datetime
from zoneinfo import ZoneInfo

from sqlalchemy.orm import Session

from ..models.notification import NotificationPreference

LOCALES = ("uk", "de", "en")

_WEEKDAYS = {
    "uk": ("пн", "вт", "ср", "чт", "пт", "сб", "нд"),
    "de": ("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"),
    "en": ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"),
}

# kind: language: (title, body). None as a body means that the caller brings its own, such as a moderator's comment.
_TEXTS: dict[str, dict[str, tuple[str, str | None]]] = {
    # To the business
    "booking_requested": {
        "uk": ("Новий запис", "{customer}: {service}, {when}. Підтверди або запропонуй інший час."),
        "de": ("Neue Buchung", "{customer}: {service}, {when}. Bestätige sie oder schlag eine andere Zeit vor."),
        "en": ("New booking", "{customer}: {service}, {when}. Confirm it or suggest another time."),
    },
    "booking_moved_by_customer": {
        "uk": ("Клієнт просить інший час", "{customer}: {service}, тепер {when}. Підтверди новий час."),
        "de": ("Neue Zeit gewünscht", "{customer}: {service}, jetzt {when}. Bestätige die neue Zeit."),
        "en": ("Customer asks for a new time", "{customer}: {service}, now {when}. Confirm the new time."),
    },
    "booking_cancelled_by_customer": {
        "uk": ("Запис скасовано", "{customer}: {service}, {when}. Цей час знову вільний."),
        "de": ("Buchung abgesagt", "{customer}: {service}, {when}. Die Zeit ist wieder frei."),
        "en": ("Booking cancelled", "{customer}: {service}, {when}. The time is free again."),
    },
    # To the customer
    "booking_created": {
        "uk": ("Тебе записано", "{business}: {service}, {when}."),
        "de": ("Du hast einen Termin", "{business}: {service}, {when}."),
        "en": ("You are booked", "{business}: {service}, {when}."),
    },
    "booking_confirmed": {
        "uk": ("Запис підтверджено", "{business} чекає на тебе: {service}, {when}."),
        "de": ("Termin bestätigt", "{business} erwartet dich: {service}, {when}."),
        "en": ("Booking confirmed", "{business} is expecting you: {service}, {when}."),
    },
    "booking_requested_again": {
        "uk": ("Запис знову чекає на підтвердження", "{business}: {service}, {when}."),
        "de": ("Termin wieder offen", "{business} muss noch bestätigen: {service}, {when}."),
        "en": ("Booking is waiting again", "{business} still has to confirm: {service}, {when}."),
    },
    "booking_cancelled": {
        "uk": ("Запис скасовано", "{business} не зможе тебе прийняти: {service}, {when}. Обери інший час."),
        "de": ("Termin abgesagt", "{business} kann nicht: {service}, {when}. Such dir eine andere Zeit aus."),
        "en": ("Booking cancelled", "{business} can't make it: {service}, {when}. Pick another time."),
    },
    "booking_completed": {
        "uk": ("Як усе пройшло?", "{business}: {service}. Твій відгук допоможе іншим обрати."),
        "de": ("Wie war es?", "{business}: {service}. Deine Bewertung hilft anderen bei der Wahl."),
        "en": ("How was it?", "{business}: {service}. Your review helps others choose."),
    },
    "booking_moved": {
        "uk": ("Новий час запису", "{business}: {service}, тепер {when}."),
        "de": ("Neue Zeit für deinen Termin", "{business}: {service}, jetzt {when}."),
        "en": ("New time for your booking", "{business}: {service}, now {when}."),
    },
    "booking_reminder": {
        "uk": ("Нагадуємо про запис", "{business}: {service}, {when}."),
        "de": ("Dein Termin", "{business}: {service}, {when}."),
        "en": ("Your booking", "{business}: {service}, {when}."),
    },
    # Team, club, reviews
    "team_invite": {
        "uk": ("Тебе додали до команди", "{business}: тепер ти бачиш заявки й записи цього бізнесу."),
        "de": ("Du bist im Team", "{business}: Du siehst jetzt Anfragen und Termine dieses Betriebs."),
        "en": ("You are on the team", "{business}: you can now see its requests and bookings."),
    },
    "business_review": {
        "uk": ("Новий відгук", "{author}: {rating} з 5"),
        "de": ("Neue Bewertung", "{author}: {rating} von 5"),
        "en": ("New review", "{author}: {rating} out of 5"),
    },
    "club_approved": {
        "uk": ("Тебе прийняли до клубу", "{business} підтвердив твоє членство."),
        "de": ("Du bist im Club", "{business} hat deine Mitgliedschaft bestätigt."),
        "en": ("You are in the club", "{business} confirmed your membership."),
    },
    "club_request": {
        "uk": ("Нова заявка до клубу", "{business} хоче приєднатися."),
        "de": ("Neue Anfrage für den Club", "{business} möchte beitreten."),
        "en": ("New club request", "{business} would like to join."),
    },
    "business_approved": {
        "uk": ("Твою сторінку схвалено", "Клієнти вже бачать її в каталозі."),
        "de": ("Deine Seite ist freigegeben", "Kundinnen und Kunden finden sie jetzt im Verzeichnis."),
        "en": ("Your page is approved", "Customers can now find it in the directory."),
    },
    "business_rejected": {
        "uk": ("Сторінку треба поправити", "Відкрий кабінет бізнесу, там написано, що змінити."),
        "de": ("Deine Seite braucht Änderungen", "Im Geschäftsbereich steht, was zu ändern ist."),
        "en": ("Your page needs changes", "Open your business area to see what to change."),
    },
    "business_suspended": {
        "uk": ("Сторінку бізнесу призупинено", "Клієнти поки її не бачать. Причина в кабінеті бізнесу."),
        "de": ("Deine Seite ist pausiert", "Sie ist vorerst nicht sichtbar. Den Grund findest du im Geschäftsbereich."),
        "en": ("Your business page is paused", "Customers can't see it for now. The reason is in your business area."),
    },
    # Moderation
    "approve": {
        "uk": ("Перевірку пройдено", None),
        "de": ("Prüfung bestanden", None),
        "en": ("Review passed", None),
    },
    "reject": {
        "uk": ("Треба дещо змінити", None),
        "de": ("Bitte etwas ändern", None),
        "en": ("Something needs to change", None),
    },
    "warn": {
        "uk": ("Попередження", None),
        "de": ("Verwarnung", None),
        "en": ("Warning", None),
    },
    "hide": {
        "uk": ("Твою публікацію приховано", None),
        "de": ("Dein Beitrag ist ausgeblendet", None),
        "en": ("Your post is hidden", None),
    },
    "suspend": {
        "uk": ("Доступ тимчасово обмежено", None),
        "de": ("Zugang vorübergehend gesperrt", None),
        "en": ("Access paused for now", None),
    },
    "ban": {
        "uk": ("Акаунт заблоковано", None),
        "de": ("Konto gesperrt", None),
        "en": ("Account blocked", None),
    },
    "suspended": {
        "uk": ("Доступ тимчасово обмежено", "Ми перевіряємо скарги на твій акаунт. Обмеження діє до {until}."),
        "de": ("Zugang vorübergehend gesperrt", "Wir prüfen Meldungen zu deinem Konto. Die Sperre gilt bis {until}."),
        "en": ("Access paused for now", "We are checking reports about your account. This lasts until {until}."),
    },
    "sanction_revoked": {
        "uk": ("Обмеження знято", None),
        "de": ("Einschränkung aufgehoben", None),
        "en": ("Restriction lifted", None),
    },
    "report_result": {
        "uk": ("Твою скаргу розглянуто", "Дякуємо! Ми все перевірили."),
        "de": ("Deine Meldung ist geprüft", "Danke! Wir haben uns alles angesehen."),
        "en": ("Your report is checked", "Thank you! We looked into it."),
    },
    "profile_approved": {
        "uk": ("Профіль схвалено", "Тепер його бачать інші."),
        "de": ("Profil freigegeben", "Andere können es jetzt sehen."),
        "en": ("Profile approved", "Others can see it now."),
    },
    "profile_rejected": {
        "uk": ("Профіль треба поправити", None),
        "de": ("Dein Profil braucht Änderungen", None),
        "en": ("Your profile needs changes", None),
    },
}

_NEW_MESSAGE = {"uk": "Нове повідомлення", "de": "Neue Nachricht", "en": "New message"}
# Not pushes: the next step the business sees next to a request.
ANSWER_CUSTOMER = {"uk": "Відповісти клієнту", "de": "Kundschaft antworten", "en": "Reply to the customer"}
CONFIRM_BOOKING = {"uk": "Підтвердити запис", "de": "Termin bestätigen", "en": "Confirm the booking"}
_ANY_SERVICE = {"uk": "запис", "de": "Termin", "en": "booking"}


def locale_of(db: Session, user_id: str) -> str:
    prefs = db.get(NotificationPreference, user_id)
    return prefs.locale if prefs and prefs.locale in LOCALES else "uk"


def render(kind: str, locale: str, params: dict[str, object] | None = None, *, body: str | None = None) -> tuple[str, str]:
    title, text = _TEXTS[kind][locale]
    if text is None:
        return title, body or ""
    return title, text.format(**(params or {}))


def new_message(locale: str) -> str:
    return _NEW_MESSAGE[locale]


def service_name(title: str | None, locale: str) -> str:
    return title or _ANY_SERVICE[locale]


def moment(value: datetime, zone: ZoneInfo, locale: str, *, read_at: datetime | None = None) -> str:
    """A date and a time in the clock of the place. With `read_at`, the next days are called by name."""
    local = value.astimezone(zone)
    clock = f"{local:%H:%M}"
    if read_at is not None:
        days = (local.date() - read_at.astimezone(zone).date()).days
        if days in (0, 1):
            return {
                "uk": f"{('сьогодні', 'завтра')[days]} о {clock}",
                "de": f"{('heute', 'morgen')[days]} um {clock}",
                "en": f"{('today', 'tomorrow')[days]} at {clock}",
            }[locale]
    weekday = _WEEKDAYS[locale][local.weekday()]
    return {
        "uk": f"{weekday}, {local:%d.%m} о {clock}",
        "de": f"{weekday}, {local:%d.%m.} um {clock}",
        "en": f"{weekday} {local.day} {local:%b} at {clock}",
    }[locale]


def _plural_uk(count: int, one: str, few: str, many: str) -> str:
    if count % 10 == 1 and count % 100 != 11:
        return one
    if 2 <= count % 10 <= 4 and not 12 <= count % 100 <= 14:
        return few
    return many


def business_day(locale: str, *, bookings: int, first: str, waiting: int) -> tuple[str, str]:
    title = {
        "uk": f"Сьогодні {bookings} {_plural_uk(bookings, 'запис', 'записи', 'записів')}",
        "de": f"Heute {bookings} {'Termin' if bookings == 1 else 'Termine'}",
        "en": f"{bookings} {'booking' if bookings == 1 else 'bookings'} today",
    }[locale]
    body = {
        "uk": f"Перший о {first}.",
        "de": f"Der erste um {first}.",
        "en": f"The first one is at {first}.",
    }[locale]
    if waiting:
        body += {
            "uk": f" Ще {waiting} {_plural_uk(waiting, 'чекає', 'чекають', 'чекають')} на підтвердження.",
            "de": f" {waiting} {'wartet' if waiting == 1 else 'warten'} noch auf deine Bestätigung.",
            "en": f" {waiting} still {'needs' if waiting == 1 else 'need'} your confirmation.",
        }[locale]
    return title, body
