"""Rules for photos and voice messages in the chat: who may send, how much, in which words, and when
the bytes are deleted. Cleaning the files themselves is in `chat_media_photo` and `chat_media_voice`."""

from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone
from typing import NamedTuple

from sqlalchemy import and_, delete, exists, func, select, update
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.database import SessionLocal
from ..core.logging import get_logger
from ..models.chat import ChatConversation, ChatMessage
from ..models.chat_media import ChatMedia, ChatMediaFile
from ..models.incident import Incident
from ..models.moderation import ModerationCase
from ..models.notification import NotificationPreference
from ..schemas.chat_media import AttachmentsResponse, LastMediaResponse
from .chat_media_photo import Refused, photo_ready
from .incidents import fingerprint_for, record_incident

log = get_logger(module="chat_media")

MAX_REQUEST_BYTES = 2_200_000
MAX_FILE_BYTES = {"photo": 2_000_000, "voice": 1_600_000}
VARIANTS = {"photo": ("thumb", "full"), "voice": ("audio",)}
MESSAGES_PER_MINUTE = 30
PER_DAY = {"photo": 60, "voice": 80}
BYTES_PER_DAY = 30_000_000
STORED_PER_SENDER = 40_000_000
MEDIA_BEFORE_REPLY = 3  # listings and jobs; none at all in the chats below
NO_MEDIA_BEFORE_REPLY = ("friend", "network")
PUSH_PAUSE = timedelta(seconds=60)
# Somebody may report a photo after its sender took it back.
KEEP_REMOVED = timedelta(days=7)
CLEAN_EVERY_SECONDS = 600
STORAGE_WARNINGS = (80, 50)  # per cent


def _now() -> datetime:
    return datetime.now(timezone.utc)


def media_enabled() -> bool:
    settings = get_settings()
    return settings.CHAT_ENABLED and settings.CHAT_MEDIA_ENABLED


# Words. An app that does not know media yet shows `body` as an ordinary text.

_WORDS = {
    "uk": {
        "photo": "Фото",
        "voice": "Голосове повідомлення",
        "photo_hint": "Онови Sweezy, щоб його побачити.",
        "voice_hint": "Онови Sweezy, щоб його послухати.",
        "photo_removed": "Фото видалено",
        "voice_removed": "Голосове повідомлення видалено",
    },
    "en": {
        "photo": "Photo",
        "voice": "Voice message",
        "photo_hint": "Update Sweezy to see it.",
        "voice_hint": "Update Sweezy to listen to it.",
        "photo_removed": "Photo deleted",
        "voice_removed": "Voice message deleted",
    },
    "de": {
        "photo": "Foto",
        "voice": "Sprachnachricht",
        "photo_hint": "Aktualisiere Sweezy, um es zu sehen.",
        "voice_hint": "Aktualisiere Sweezy, um sie zu hören.",
        "photo_removed": "Foto gelöscht",
        "voice_removed": "Sprachnachricht gelöscht",
    },
}


class Words(NamedTuple):
    body: str
    preview: str
    label: str


def chat_media_words(
    locale: str | None, kind: str, duration_ms: int | None = None, caption: str | None = None, removed: bool = False
) -> Words:
    words = _WORDS.get(locale or "", _WORDS["uk"])
    if removed:
        text = words[f"{kind}_removed"]
        return Words(text, text, text)
    label = words[kind]
    if kind == "voice":
        minutes, seconds = divmod(((duration_ms or 0) + 500) // 1000, 60)
        label = f"{label} {minutes}:{seconds:02d}"
    title = f"{label}: {caption}" if caption else label
    return Words(f"{title}\n{words[f'{kind}_hint']}", title.replace("\n", " ")[:240], label)


def locale_of(db: Session, user_id: str) -> str | None:
    return db.scalar(select(NotificationPreference.locale).where(NotificationPreference.user_id == user_id))


def words_for_ai(message: ChatMessage) -> str:
    """No picture and no voice goes to OpenAI, and "update the app" is not something the person wrote."""
    media = message.media
    if media is None:
        return message.body
    if media.kind == "voice":
        return "[voice message]"
    return f"[photo] {media.caption}" if media.caption and not media.removed else "[photo]"


# Who may send how much


def waits_for_reply(db: Session, conversation: ChatConversation, user_id: str) -> bool:
    return conversation.id in _waiting_for_reply(db, [conversation], user_id)


def _waiting_for_reply(db: Session, conversations: list[ChatConversation], user_id: str) -> set[str]:
    """A stranger cannot open with a picture: first the other person has to write by themselves.
    Automatic answers have another `kind` and do not count."""
    ids = [item.id for item in conversations]
    answered = set(db.scalars(
        select(ChatMessage.conversation_id)
        .where(ChatMessage.conversation_id.in_(ids), ChatMessage.sender_id != user_id, ChatMessage.kind == "text")
        .distinct()
    ))
    sent = dict(db.execute(
        select(ChatMessage.conversation_id, func.count())
        .join(ChatMedia, ChatMessage.id == ChatMedia.message_id)
        .where(ChatMessage.conversation_id.in_(ids), ChatMedia.sender_id == user_id)
        .group_by(ChatMessage.conversation_id)
    ).all())
    return {
        item.id
        for item in conversations
        if item.id not in answered
        and (item.listing_type in NO_MEDIA_BEFORE_REPLY or sent.get(item.id, 0) >= MEDIA_BEFORE_REPLY)
    }


def attachments_for(db: Session, conversations: list[ChatConversation], user_id: str) -> dict[str, AttachmentsResponse]:
    if not media_enabled():
        return {item.id: AttachmentsResponse() for item in conversations}
    waiting = _waiting_for_reply(db, conversations, user_id)
    photo = photo_ready()
    return {
        item.id: AttachmentsResponse(photo=photo, voice=True, wait_for_reply=item.id in waiting) for item in conversations
    }


def last_media_of(db: Session, conversation_ids: list[str]) -> dict[str, LastMediaResponse]:
    """Of the latest visible message of each conversation, if that is a photo or a voice message."""
    if not media_enabled():
        return {}
    latest = (
        select(ChatMessage.id)
        .where(ChatMessage.conversation_id == ChatConversation.id, ChatMessage.deleted_at.is_(None))
        .order_by(ChatMessage.created_at.desc(), ChatMessage.id.desc())
        .limit(1)
        .correlate(ChatConversation)
        .scalar_subquery()
    )
    rows = db.execute(
        select(ChatConversation.id, ChatMedia)
        .join(ChatMedia, ChatMedia.message_id == latest)
        .where(ChatConversation.id.in_(conversation_ids))
    )
    return {conversation_id: LastMediaResponse.model_validate(media) for conversation_id, media in rows}


def stored_bytes(db: Session, sender_id: str | None = None) -> int:
    """What lies in the database now, including removed media that is kept for reports."""
    stmt = select(func.coalesce(func.sum(ChatMedia.size_bytes), 0)).where(ChatMedia.purged_at.is_(None))
    if sender_id is not None:
        stmt = stmt.where(ChatMedia.sender_id == sender_id)
    return int(db.scalar(stmt) or 0)


def check_amounts(db: Session, sender_id: str, kind: str, new_bytes: int = 1) -> None:
    now = _now()
    last_minute = db.scalar(
        select(func.count())
        .select_from(ChatMessage)
        .where(ChatMessage.sender_id == sender_id, ChatMessage.created_at >= now - timedelta(minutes=1))
    )
    if (last_minute or 0) >= MESSAGES_PER_MINUTE:
        raise Refused("chat_media_too_fast")
    # Removed media counts as well, otherwise deleting would give the day's allowance back.
    count, size = db.execute(
        select(func.count().filter(ChatMedia.kind == kind), func.coalesce(func.sum(ChatMedia.size_bytes), 0)).where(
            ChatMedia.sender_id == sender_id, ChatMedia.created_at >= now - timedelta(days=1)
        )
    ).one()
    if count >= PER_DAY[kind] or int(size) + new_bytes > BYTES_PER_DAY:
        raise Refused("chat_media_daily_limit")
    if stored_bytes(db, sender_id) + new_bytes > STORED_PER_SENDER:
        raise Refused("chat_media_storage_limit")
    if stored_bytes(db) + new_bytes > get_settings().CHAT_MEDIA_MAX_TOTAL_MB * 1_000_000:
        raise Refused("chat_media_full")


def sent_media_just_now(db: Session, conversation_id: str, sender_id: str) -> bool:
    """Ten photos in a row are one push."""
    return bool(
        db.scalar(
            select(
                exists().where(
                    ChatMedia.message_id == ChatMessage.id,
                    ChatMessage.conversation_id == conversation_id,
                    ChatMedia.sender_id == sender_id,
                    ChatMedia.created_at >= _now() - PUSH_PAUSE,
                )
            )
        )
    )


# Taking back and deleting


def remove(db: Session, message: ChatMessage) -> str | None:
    """Takes a photo or voice message back for both people; the caller commits. Returns the words that
    stay in its place, or None if there was nothing to do. The bytes and the caption stay in the
    database for `KEEP_REMOVED`, where only a moderator with a report can reach them."""
    media = message.media
    if media is None or media.removed:
        return None
    media.removed_at = _now()
    conversation = db.get(ChatConversation, message.conversation_id)
    receiver_id = conversation.seller_id if message.sender_id == conversation.buyer_id else conversation.buyer_id
    words = chat_media_words(locale_of(db, receiver_id), media.kind, removed=True)
    latest = db.scalar(
        select(ChatMessage.id)
        .where(ChatMessage.conversation_id == conversation.id, ChatMessage.deleted_at.is_(None))
        .order_by(ChatMessage.created_at.desc(), ChatMessage.id.desc())
        .limit(1)
    )
    if latest == message.id:
        conversation.last_message_preview = words.preview
    message.body = words.body
    return words.body


def removed_event(message: ChatMessage, body: str) -> dict[str, str]:
    return {
        "type": "message.media_removed",
        "conversation_id": message.conversation_id,
        "message_id": message.id,
        "body": body,
    }


def purge_due(db: Session) -> int:
    """Deletes the bytes of media that was taken back long enough ago and is not under review."""
    under_review = exists().where(
        ModerationCase.source_type == "chat_message",
        ModerationCase.source_id == ChatMedia.message_id,
        ModerationCase.status.in_(("open", "reviewing")),
    )
    due = (
        select(ChatMedia.message_id)
        .where(
            and_(ChatMedia.removed_at.is_not(None), ChatMedia.removed_at <= _now() - KEEP_REMOVED),
            ChatMedia.purged_at.is_(None),
            ~under_review,
        )
        .limit(200)
    )
    purged = 0
    while ids := db.scalars(due).all():
        db.execute(delete(ChatMediaFile).where(ChatMediaFile.message_id.in_(ids)))
        db.execute(
            update(ChatMedia)
            .where(ChatMedia.message_id.in_(ids))
            .values(purged_at=_now(), caption=None, waveform=None)
            .execution_options(synchronize_session=False)
        )
        db.commit()
        purged += len(ids)
    return purged


def check_storage(db: Session) -> int | None:
    """Tells the admin once a day while the storage is over a mark. Returns the mark."""
    limit = get_settings().CHAT_MEDIA_MAX_TOTAL_MB * 1_000_000
    used = stored_bytes(db)
    mark = next((percent for percent in STORAGE_WARNINGS if used * 100 >= limit * percent), None)
    if mark is None:
        return None
    title, key = f"Chat photos and voice messages: storage over {mark} %", f"chat_media_storage_{mark}"
    known = db.scalar(
        select(Incident.id).where(
            Incident.fingerprint == fingerprint_for("chat_media", title, key),
            Incident.last_seen_at > _now() - timedelta(days=1),
        )
    )
    if known:
        return mark
    size = func.sum(ChatMedia.size_bytes)
    largest = db.execute(
        select(ChatMedia.sender_id, size)
        .where(ChatMedia.purged_at.is_(None))
        .group_by(ChatMedia.sender_id)
        .order_by(size.desc())
        .limit(5)
    ).all()
    db.rollback()  # the incident is written in a session of its own
    record_incident(
        source="chat_media",
        title=title,
        severity="warning",
        message=f"{used // 1_000_000} of {limit // 1_000_000} MB used",
        context={"largest_senders": [{"user_id": user_id, "mb": round(int(size) / 1e6, 1)} for user_id, size in largest]},
        dedupe_key=key,
    )
    return mark


def clean_up() -> None:
    with SessionLocal() as db:
        purged = purge_due(db)
        if purged:
            log.info("chat_media_purged", count=purged)
        check_storage(db)


async def chat_media_worker() -> None:
    await asyncio.sleep(60)
    while True:
        try:
            await asyncio.to_thread(clean_up)
        except Exception as exc:  # noqa: BLE001 - try again next time
            log.error("chat_media_cleaning_failed", error=type(exc).__name__)
        await asyncio.sleep(CLEAN_EVERY_SECONDS)
