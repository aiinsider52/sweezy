"""Photos and voice messages in the chat.

Sending is one request with the file. Reading goes through here every time, so that membership, a block
and a removal count at once: there is no link that works without them. Expected states never answer with
5xx, because the server records an incident for each of those.
"""

from __future__ import annotations

import re
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import Annotated, AsyncIterator, Literal

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from pydantic import ValidationError
from sqlalchemy import select
from starlette.datastructures import FormData, UploadFile
from starlette.requests import ClientDisconnect

from ..core.chat_metrics import CHAT_SAFETY_ACTIONS
from ..core.logging import get_logger
from ..core.rate_limit import limiter
from ..dependencies import CurrentAdmin, CurrentUser, DBSession
from ..models.chat import ChatConversation, ChatMessage, ChatMessageReport, ChatParticipant
from ..models.chat_media import ChatMedia, ChatMediaFile
from ..models.user import User
from ..schemas.chat import ChatMessageResponse
from ..schemas.chat_media import ChatMediaUpload
from ..services import chat_media
from ..services.audit import log_audit
from ..services.chat_media_photo import Refused, clean_photo, photo_ready
from ..services.chat_media_voice import clean_voice
from ..services.chat_realtime import chat_realtime
from .chat import _URL_PATTERN, _ensure_not_blocked, _ensure_participant, _now, _participant_ids, deliver_message

router = APIRouter()
admin_router = APIRouter()
log = get_logger(module="chat_media")

STATUS = {
    "chat_media_length": 411,
    "chat_media_too_large": 413,
    "chat_media_off": 403,
    "chat_media_verify_email": 403,
    "chat_media_closed": 409,
    "chat_media_wait_reply": 409,
    "chat_media_storage_limit": 409,
    "chat_media_full": 409,
    "chat_media_too_fast": 429,
    "chat_media_daily_limit": 429,
    "chat_media_busy": 429,
    "chat_media_type": 415,
    "chat_media_dimensions": 422,
    "chat_media_duration": 422,
    "chat_media_broken": 422,
}
# Never what the client said: the type follows from our own column.
CONTENT = {"photo": ("image/jpeg", "photo.jpg"), "voice": ("audio/mp4", "voice.m4a")}
_ID = re.compile(r"[0-9a-fA-F-]{36}\Z")
_UPLOAD_FORM = {
    "requestBody": {
        "required": True,
        "content": {
            "multipart/form-data": {
                "schema": {
                    "type": "object",
                    "title": "ChatMediaUploadForm",
                    "required": ["client_message_id", "kind", "file"],
                    "properties": {
                        "client_message_id": {"type": "string", "minLength": 8, "maxLength": 64, "pattern": "^[A-Za-z0-9-]+$"},
                        "kind": {"type": "string", "enum": ["photo", "voice"]},
                        "caption": {"type": "string", "maxLength": 1000},
                        "waveform": {"type": "string", "pattern": "^[0-9a-f]{48}$"},
                        "file": {"type": "string", "format": "binary"},
                    },
                }
            }
        },
    }
}


def _refusal(code: str, status: int | None = None) -> HTTPException:
    headers = {"Retry-After": "5"} if code == "chat_media_busy" else None
    return HTTPException(status_code=status or STATUS[code], detail={"code": code}, headers=headers)


def _invalid(field: str, message: str) -> RequestValidationError:
    return RequestValidationError([{"type": "value_error", "loc": ("body", field), "msg": message}])


def _known_id(value: str, detail: str) -> str:
    if not _ID.match(value):
        raise HTTPException(status_code=404, detail=detail)
    return value


# Sending


@dataclass
class Upload:
    fields: ChatMediaUpload
    file: UploadFile


def _uploader(db: DBSession, user: CurrentUser) -> None:
    # Looking up the account has opened a connection. A phone on a slow line must not keep it.
    db.commit()


@asynccontextmanager
async def _read_form(request: Request) -> AsyncIterator[FormData]:
    try:
        form = await request.form(max_files=1, max_fields=4, max_part_size=16 * 1024)
    except ClientDisconnect:
        # The phone lost its connection. Nobody reads this answer, but without it every one of these
        # would be an error of the server, with an incident.
        raise HTTPException(status_code=400, detail="Upload was interrupted") from None
    try:
        yield form
    finally:
        await form.close()


async def _upload(request: Request, _: Annotated[None, Depends(_uploader)]) -> AsyncIterator[Upload]:
    """Reads the form by hand: only after the sign-in, and only if its announced length is allowed."""
    length = request.headers.get("content-length", "")
    if not re.fullmatch(r"[0-9]{1,12}", length) or "transfer-encoding" in request.headers:
        raise _refusal("chat_media_length")
    if int(length) > chat_media.MAX_REQUEST_BYTES:
        raise _refusal("chat_media_too_large")
    async with _read_form(request) as form:
        items = form.multi_items()
        texts = {name: value for name, value in items if isinstance(value, str)}
        files = [value for name, value in items if name == "file" and isinstance(value, UploadFile)]
        if len(files) != 1 or len(texts) + 1 != len(items):
            raise _invalid("file", "Exactly one file and every field at most once")
        try:
            fields = ChatMediaUpload.model_validate(texts)
        except ValidationError as exc:
            errors = exc.errors(include_url=False, include_context=False, include_input=False)
            raise RequestValidationError([{**error, "loc": ("body", *error["loc"])} for error in errors]) from None
        if fields.caption and len(_URL_PATTERN.findall(fields.caption)) > 2:
            raise _invalid("caption", "Too many links in one message")
        yield Upload(fields, files[0])


def _check(
    db, conversation_id: str, user: User, fields: ChatMediaUpload, new_bytes: int = 1
) -> tuple[ChatConversation, ChatParticipant, ChatMessage | None]:
    """The rules, in the order of the contract. The last value is this message if it has arrived before."""
    if not chat_media.media_enabled() or (fields.kind == "photo" and not photo_ready()):
        raise Refused("chat_media_off")
    if not user.email_verified:
        raise Refused("chat_media_verify_email")
    conversation, participant = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    if conversation.status != "active":
        raise Refused("chat_media_closed")
    known = db.execute(
        select(ChatMessage).where(
            ChatMessage.sender_id == user.id, ChatMessage.client_message_id == fields.client_message_id
        )
    ).scalar_one_or_none()
    if known:
        if known.conversation_id != conversation.id:
            raise HTTPException(status_code=409, detail="client_message_id already used")
        return conversation, participant, known
    if chat_media.waits_for_reply(db, conversation, user.id):
        raise Refused("chat_media_wait_reply")
    chat_media.check_amounts(db, user.id, fields.kind, new_bytes)
    return conversation, participant, None


def _clean(kind: str, upload: UploadFile) -> tuple[ChatMedia, dict[str, bytes]]:
    limit = chat_media.MAX_FILE_BYTES[kind]
    data = upload.file.read(limit + 1)
    if not 0 < len(data) <= limit:
        raise Refused("chat_media_too_large")
    if kind == "photo":
        photo = clean_photo(data)
        media = ChatMedia(kind=kind, width=photo.width, height=photo.height, tone=photo.tone)
        return media, {"full": photo.full, "thumb": photo.thumb}
    voice = clean_voice(data)
    return ChatMedia(kind=kind, duration_ms=voice.duration_ms), {"audio": voice.audio}


@router.post(
    "/conversations/{conversation_id}/media",
    response_model=ChatMessageResponse,
    status_code=201,
    responses={200: {"model": ChatMessageResponse, "description": "This message had already arrived"}},
    openapi_extra=_UPLOAD_FORM,
)
@limiter.limit("30/minute")
def send_media(
    request: Request,
    response: Response,
    conversation_id: str,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
    upload: Annotated[Upload, Depends(_upload)],
) -> ChatMessageResponse:
    fields = upload.fields
    _known_id(conversation_id, "Conversation not found")
    try:
        *_, known = _check(db, conversation_id, user, fields)
        if known:
            response.status_code = 200
            return ChatMessageResponse.model_validate(known)
        # Waiting for the decoder can take a while: no database connection is held meanwhile.
        db.commit()
        media, files = _clean(fields.kind, upload.file)
        size = sum(map(len, files.values()))

        # Everything may have changed since. The lock makes parallel uploads of one person count each
        # other. NO KEY UPDATE, because two people who write to each other refer to both user rows: with a
        # plain FOR UPDATE they would lock each other out.
        db.expire_all()
        db.execute(select(User.id).where(User.id == user.id).with_for_update(key_share=True))
        conversation, participant, known = _check(db, conversation_id, user, fields, size)
        if known:
            response.status_code = 200
            return ChatMessageResponse.model_validate(known)
    except Refused as exc:
        db.rollback()
        CHAT_SAFETY_ACTIONS.labels(action="media_refused").inc()
        log.info("chat_media_refused", kind=fields.kind, code=exc.code)
        raise _refusal(exc.code) from None

    media.sender_id = user.id
    media.caption, media.waveform, media.size_bytes = fields.caption, fields.waveform, size
    media.files = [ChatMediaFile(variant=variant, data=data) for variant, data in files.items()]
    receiver_id = next(item for item in _participant_ids(conversation) if item != user.id)
    words = chat_media.chat_media_words(
        chat_media.locale_of(db, receiver_id), media.kind, media.duration_ms, media.caption
    )
    push = media.kind == "voice" or not chat_media.sent_media_just_now(db, conversation.id, user.id)
    message = ChatMessage(
        conversation_id=conversation.id,
        sender_id=user.id,
        client_message_id=fields.client_message_id,
        kind="text",
        body=words.body,
        media=media,
    )
    return deliver_message(
        db, bg, conversation, participant, user, message,
        preview=words.preview, push_text=words.preview, push_label=words.label, push=push,
    )


# Reading


def _file_response(db, media: ChatMedia, variant: str) -> Response:
    data = None
    if variant in chat_media.VARIANTS[media.kind]:
        data = db.scalar(
            select(ChatMediaFile.data).where(
                ChatMediaFile.message_id == media.message_id, ChatMediaFile.variant == variant
            )
        )
    if data is None:
        raise HTTPException(status_code=404, detail="Media not found")
    content_type, name = CONTENT[media.kind]
    return Response(
        content=bytes(data),
        media_type=content_type,
        headers={
            "X-Content-Type-Options": "nosniff",
            "Content-Disposition": f'attachment; filename="{name}"',
            "Content-Security-Policy": "default-src 'none'; sandbox",
            "Cross-Origin-Resource-Policy": "same-origin",
            "Cache-Control": "private, no-store",
        },
    )


def _visible_message(db, message_id: str, user_id: str) -> ChatMessage:
    """One and the same 404 for everything that is not there for this person."""
    message = db.get(ChatMessage, _known_id(message_id, "Media not found"))
    if message is None or message.deleted_at or message.media is None or message.media.removed:
        raise HTTPException(status_code=404, detail="Media not found")
    try:
        conversation, _ = _ensure_participant(db, message.conversation_id, user_id)
    except HTTPException:
        raise HTTPException(status_code=404, detail="Media not found") from None
    _ensure_not_blocked(db, conversation)
    return message


_FILE = {200: {"content": {"image/jpeg": {}, "audio/mp4": {}}, "description": "The file"}}


@router.get("/messages/{message_id}/media/{variant}", response_class=Response, responses=_FILE)
@limiter.limit("240/minute")
def read_media(request: Request, message_id: str, variant: str, db: DBSession, user: CurrentUser) -> Response:
    if not chat_media.media_enabled():
        raise _refusal("chat_media_off", status=404)
    return _file_response(db, _visible_message(db, message_id, user.id).media, variant)


@router.post("/messages/{message_id}/played", status_code=204)
@limiter.limit("120/minute")
def mark_played(request: Request, message_id: str, bg: BackgroundTasks, db: DBSession, user: CurrentUser) -> None:
    if not chat_media.media_enabled():
        raise _refusal("chat_media_off")
    message = _visible_message(db, message_id, user.id)
    if message.sender_id == user.id or message.media.kind != "voice":
        raise HTTPException(status_code=404, detail="Media not found")
    if message.media.played_at is not None:
        return
    message.media.played_at = _now()
    db.commit()
    event = {
        "type": "message.played",
        "conversation_id": message.conversation_id,
        "message_id": message.id,
        "played_at": message.media.played_at.isoformat(),
    }
    for person in (user.id, message.sender_id):
        bg.add_task(chat_realtime.publish, person, event)


# Taking back. Works with the switch off as well, and in closed and blocked conversations.


def _take_back(db, bg: BackgroundTasks, message: ChatMessage | None) -> None:
    if message is None or message.media is None:
        raise HTTPException(status_code=404, detail="Media not found")
    words = chat_media.remove(db, message)
    if words is None:
        return
    people = _participant_ids(db.get(ChatConversation, message.conversation_id))
    db.commit()
    CHAT_SAFETY_ACTIONS.labels(action="media_removed").inc()
    for person in people:
        bg.add_task(chat_realtime.publish, person, chat_media.removed_event(message, words))


@router.delete("/messages/{message_id}/media", status_code=204)
@limiter.limit("120/minute")
def delete_media(request: Request, message_id: str, bg: BackgroundTasks, db: DBSession, user: CurrentUser) -> None:
    message = db.get(ChatMessage, _known_id(message_id, "Media not found"))
    _take_back(db, bg, message if message and message.sender_id == user.id else None)


@router.delete("/conversations/{conversation_id}/media", status_code=204)
@limiter.limit("120/minute")
def cancel_media(
    request: Request,
    conversation_id: str,
    client_message_id: Annotated[str, Query(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9-]+$")],
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
) -> None:
    """For an upload that was cancelled on the phone and may have arrived anyway. 404: not here (yet)."""
    message = db.execute(
        select(ChatMessage).where(
            ChatMessage.sender_id == user.id,
            ChatMessage.client_message_id == client_message_id,
            ChatMessage.conversation_id == _known_id(conversation_id, "Media not found"),
        )
    ).scalar_one_or_none()
    _take_back(db, bg, message)


# Moderation


@admin_router.get("/chat/messages/{message_id}/media/{variant}", response_class=Response, responses=_FILE)
def read_reported_media(
    message_id: str, variant: Literal["thumb", "full", "audio"], db: DBSession, admin: CurrentAdmin
) -> Response:
    """Only what was reported, not private chats. Also after a removal, while the bytes are kept."""
    _known_id(message_id, "Media not found")
    media = db.get(ChatMedia, message_id)
    reported = db.scalar(select(ChatMessageReport.id).where(ChatMessageReport.message_id == message_id).limit(1))
    if media is None or reported is None:
        raise HTTPException(status_code=404, detail="Media not found")
    response = _file_response(db, media, variant)
    actor = db.get(User, admin["sub"])
    log_audit(
        db,
        user_email=actor.email if actor else f"admin:{admin['sub']}",
        action="view_chat_media",
        entity="chat_message",
        entity_id=message_id,
        after={"variant": variant},
    )
    return response
