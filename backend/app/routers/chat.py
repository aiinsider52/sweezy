from __future__ import annotations

import asyncio
import math
import re
import time
from datetime import datetime, timedelta, timezone

from fastapi import (
    APIRouter,
    BackgroundTasks,
    Depends,
    HTTPException,
    Query,
    WebSocket,
    WebSocketDisconnect,
    status,
)
from sqlalchemy import and_, exists, func, or_, select
from sqlalchemy.exc import IntegrityError

from ..core.chat_metrics import (
    CHAT_CONVERSATIONS_CREATED,
    CHAT_DEALS_CLOSED,
    CHAT_MESSAGES_SENT,
    CHAT_REVIEWS_CREATED,
    CHAT_SAFETY_ACTIONS,
)
from ..core.config import get_settings
from ..core.database import SessionLocal
from ..core.security import decode_token
from ..dependencies import CurrentAdmin, CurrentUser, DBSession
from ..models.chat import (
    ChatConversation,
    ChatMessage,
    ChatMessageReport,
    ChatParticipant,
    MarketplaceReview,
    PushDevice,
)
from ..models.job import Job
from ..models.network import ProfessionalProfile
from ..models.social import SocialProfile
from ..models.marketplace import MarketplaceBlock, ServiceListing
from ..models.user import PublicUserProfile, User
from ..services.moderation import ensure_case
from ..schemas.chat import (
    AdminChatReportResponse,
    AdminChatReportUpdate,
    ChatMessageCreate,
    ChatMessageResponse,
    ChatReportCreate,
    ChatReviewCreate,
    ConversationCreate,
    ConversationPage,
    ConversationResponse,
    ConversationUpdate,
    MessagePage,
    PushDeviceCreate,
    PushDeviceResponse,
    ReadReceiptCreate,
)
from ..schemas.marketplace import MarketplaceSafetyResponse
from ..services import chat_media
from ..services.chat_realtime import chat_realtime
from ..services.push_notifications import enqueue_chat_push
from ..services.users import UserService
from ..services.business_receptionist import maybe_send_auto_reply


def _require_chat_enabled() -> None:
    if not get_settings().CHAT_ENABLED:
        raise HTTPException(status_code=503, detail="Chat is temporarily unavailable")


router = APIRouter(dependencies=[Depends(_require_chat_enabled)])
admin_router = APIRouter()
devices_router = APIRouter(dependencies=[Depends(_require_chat_enabled)])

_URL_PATTERN = re.compile(r"(?:https?://|www\.)", re.IGNORECASE)
_typing_last_sent: dict[tuple[str, str], float] = {}


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _utc(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _cursor(value: datetime) -> str:
    """With "Z": apps up to 2.5 send a "+00:00" unencoded, it arrives as a space, and the next page was refused."""
    return _utc(value).astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def _participant_ids(conversation: ChatConversation) -> tuple[str, str]:
    return conversation.buyer_id, conversation.seller_id


def _other_user_id(conversation: ChatConversation, user_id: str) -> str:
    return conversation.seller_id if user_id == conversation.buyer_id else conversation.buyer_id


def _ensure_participant(db: DBSession, conversation_id: str, user_id: str) -> tuple[ChatConversation, ChatParticipant]:
    conversation = db.get(ChatConversation, conversation_id)
    if not conversation or user_id not in _participant_ids(conversation):
        raise HTTPException(status_code=404, detail="Conversation not found")
    participant = db.execute(
        select(ChatParticipant).where(
            ChatParticipant.conversation_id == conversation.id,
            ChatParticipant.user_id == user_id,
            ChatParticipant.deleted_at.is_(None),
        )
    ).scalar_one_or_none()
    if not participant:
        raise HTTPException(status_code=404, detail="Conversation not found")
    return conversation, participant


def _is_blocked(db, first_id: str, second_id: str) -> bool:
    return (
        db.scalar(
            select(func.count())
            .select_from(MarketplaceBlock)
            .where(
                or_(
                    and_(MarketplaceBlock.user_id == first_id, MarketplaceBlock.blocked_author_id == second_id),
                    and_(MarketplaceBlock.user_id == second_id, MarketplaceBlock.blocked_author_id == first_id),
                )
            )
        )
        or 0
    ) > 0


def _blocked_pair():
    """One of the two people of a conversation has blocked the other. For queries over ChatConversation."""
    return exists(
        select(MarketplaceBlock.id).where(
            or_(
                and_(
                    MarketplaceBlock.user_id == ChatConversation.buyer_id,
                    MarketplaceBlock.blocked_author_id == ChatConversation.seller_id,
                ),
                and_(
                    MarketplaceBlock.user_id == ChatConversation.seller_id,
                    MarketplaceBlock.blocked_author_id == ChatConversation.buyer_id,
                ),
            )
        )
    )


def _ensure_not_blocked(db, conversation: ChatConversation) -> None:
    if _is_blocked(db, conversation.buyer_id, conversation.seller_id):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Conversation unavailable")


def _display_name(user: User | None) -> str:
    if not user:
        return "Sweezy user"
    return "Sweezy user"


def _public_display_name(db, user_id: str, fallback: str = "Sweezy user") -> str:
    profile = db.get(PublicUserProfile, user_id)
    return profile.display_name if profile and profile.display_name.strip() else fallback


def _unread_by_conversation(user_id: str):
    """Conversation id and number of messages this person has not read."""
    return (
        select(ChatMessage.conversation_id, func.count(ChatMessage.id).label("unread"))
        .join(
            ChatParticipant,
            and_(ChatParticipant.conversation_id == ChatMessage.conversation_id, ChatParticipant.user_id == user_id),
        )
        .where(
            ChatMessage.sender_id != user_id,
            ChatMessage.deleted_at.is_(None),
            or_(ChatParticipant.last_read_at.is_(None), ChatMessage.created_at > ChatParticipant.last_read_at),
        )
        .group_by(ChatMessage.conversation_id)
    )


def _conversation_responses(db, conversations: list[ChatConversation], user_id: str) -> list[ConversationResponse]:
    """The same number of queries for one conversation and for fifty."""
    if not conversations:
        return []
    ids = [conversation.id for conversation in conversations]

    def lookup(key, value, wanted: set[str | None]) -> dict:
        wanted = wanted - {None}
        return dict(db.execute(select(key, value).where(key.in_(wanted))).all()) if wanted else {}

    participants = {
        row.conversation_id: row
        for row in db.execute(
            select(ChatParticipant).where(ChatParticipant.conversation_id.in_(ids), ChatParticipant.user_id == user_id)
        ).scalars()
    }
    unread = dict(db.execute(_unread_by_conversation(user_id).where(ChatMessage.conversation_id.in_(ids))).all())
    names = lookup(
        PublicUserProfile.user_id, PublicUserProfile.display_name, {_other_user_id(item, user_id) for item in conversations}
    )
    statuses = lookup(ServiceListing.id, ServiceListing.status, {item.listing_id for item in conversations})
    statuses |= lookup(Job.id, Job.status, {item.job_id for item in conversations})
    profiles = lookup(
        ProfessionalProfile.user_id, ProfessionalProfile.user_id, {item.network_profile_id for item in conversations}
    ).keys() | lookup(
        SocialProfile.user_id, SocialProfile.user_id, {item.social_profile_id for item in conversations}
    ).keys()
    attachments = chat_media.attachments_for(db, conversations, user_id)
    last_media = chat_media.last_media_of(db, ids)

    def target_status(item: ChatConversation) -> str:
        known = statuses.get(item.listing_id) or statuses.get(item.job_id)
        if known:
            return known
        return "approved" if profiles & {item.network_profile_id, item.social_profile_id} else "removed"

    result = []
    for item in conversations:
        participant = participants[item.id]
        other_id = _other_user_id(item, user_id)
        fallback = item.seller_name if other_id == item.seller_id else "Sweezy user"
        result.append(ConversationResponse(
            id=item.id,
            listing_id=item.listing_id,
            job_id=item.job_id,
            network_profile_id=item.network_profile_id,
            social_profile_id=item.social_profile_id,
            listing_type=item.listing_type,
            listing_title=item.listing_title,
            listing_image_url=item.listing_image_url,
            listing_price=item.listing_price,
            listing_status=target_status(item),
            other_user_id=other_id,
            other_user_name=names[other_id] if (names.get(other_id) or "").strip() else fallback,
            is_seller=user_id == item.seller_id,
            status=item.status,
            last_message_preview=item.last_message_preview,
            last_message_sender_id=item.last_message_sender_id,
            last_message_at=item.last_message_at,
            unread_count=unread.get(item.id, 0),
            muted=participant.muted,
            archived=participant.archived,
            created_at=item.created_at,
            attachments=attachments[item.id],
            last_media=last_media.get(item.id),
        ))
    return result


def _conversation_response(db, conversation: ChatConversation, user_id: str) -> ConversationResponse:
    return _conversation_responses(db, [conversation], user_id)[0]


@router.post("/conversations", response_model=ConversationResponse, status_code=status.HTTP_201_CREATED)
def create_conversation(payload: ConversationCreate, db: DBSession, user: CurrentUser) -> ConversationResponse:
    if not user.email_verified:
        raise HTTPException(status_code=403, detail="Verify your email before messaging")
    listing = db.get(ServiceListing, payload.listing_id)
    if not listing or listing.status != "approved":
        raise HTTPException(status_code=404, detail="Listing not found")
    if not listing.author_id:
        raise HTTPException(
            status_code=409,
            detail="This listing cannot receive messages yet because it has no seller account",
        )
    if listing.author_id == user.id:
        raise HTTPException(status_code=400, detail="You cannot message your own listing")
    if _is_blocked(db, user.id, listing.author_id):
        raise HTTPException(status_code=403, detail="Conversation unavailable")

    existing = db.execute(
        select(ChatConversation).where(
            ChatConversation.listing_id == listing.id,
            ChatConversation.buyer_id == user.id,
            ChatConversation.seller_id == listing.author_id,
        )
    ).scalar_one_or_none()
    if existing:
        participant = db.execute(
            select(ChatParticipant).where(
                ChatParticipant.conversation_id == existing.id,
                ChatParticipant.user_id == user.id,
            )
        ).scalar_one()
        participant.archived = False
        participant.deleted_at = None
        db.commit()
        return _conversation_response(db, existing, user.id)

    recent_count = db.scalar(
        select(func.count())
        .select_from(ChatConversation)
        .where(ChatConversation.buyer_id == user.id, ChatConversation.created_at >= _now() - timedelta(hours=1))
    ) or 0
    if recent_count >= 5:
        raise HTTPException(status_code=429, detail="Too many new conversations. Try again later")

    price = "Безкоштовно" if listing.is_free else (listing.price_info or (f"CHF {listing.price_chf}" if listing.price_chf else None))
    conversation = ChatConversation(
        listing_id=listing.id,
        buyer_id=user.id,
        seller_id=listing.author_id,
        listing_type=listing.listing_type,
        listing_title=listing.title,
        listing_image_url=listing.image_urls[0] if listing.image_urls else None,
        listing_price=price,
        seller_name=listing.author_name,
    )
    db.add(conversation)
    created_new = True
    try:
        db.flush()
        db.add_all(
            [
                ChatParticipant(conversation_id=conversation.id, user_id=user.id),
                ChatParticipant(conversation_id=conversation.id, user_id=listing.author_id),
            ]
        )
        db.commit()
    except IntegrityError:
        created_new = False
        db.rollback()
        conversation = db.execute(
            select(ChatConversation).where(
                ChatConversation.listing_id == listing.id,
                ChatConversation.buyer_id == user.id,
                ChatConversation.seller_id == listing.author_id,
            )
        ).scalar_one()
    db.refresh(conversation)
    if created_new:
        CHAT_CONVERSATIONS_CREATED.labels(listing_type=conversation.listing_type).inc()
    return _conversation_response(db, conversation, user.id)


@router.post("/conversations/jobs/{job_id}", response_model=ConversationResponse, status_code=status.HTTP_201_CREATED)
def create_job_conversation(job_id: str, db: DBSession, user: CurrentUser) -> ConversationResponse:
    if not user.email_verified:
        raise HTTPException(status_code=403, detail="Verify your email before messaging")
    job = db.get(Job, job_id)
    if not job or job.status != "active" or not job.employer_id:
        raise HTTPException(status_code=404, detail="Sweezy employer job not found")
    if job.employer_id == user.id:
        raise HTTPException(status_code=400, detail="You cannot message your own job")
    if _is_blocked(db, user.id, job.employer_id):
        raise HTTPException(status_code=403, detail="Conversation unavailable")

    existing = db.execute(
        select(ChatConversation).where(
            ChatConversation.job_id == job.id,
            ChatConversation.buyer_id == user.id,
            ChatConversation.seller_id == job.employer_id,
        )
    ).scalar_one_or_none()
    if existing:
        participant = db.execute(
            select(ChatParticipant).where(
                ChatParticipant.conversation_id == existing.id,
                ChatParticipant.user_id == user.id,
            )
        ).scalar_one()
        participant.archived = False
        participant.deleted_at = None
        db.commit()
        return _conversation_response(db, existing, user.id)

    recent_count = db.scalar(
        select(func.count())
        .select_from(ChatConversation)
        .where(ChatConversation.buyer_id == user.id, ChatConversation.created_at >= _now() - timedelta(hours=1))
    ) or 0
    if recent_count >= 5:
        raise HTTPException(status_code=429, detail="Too many new conversations. Try again later")

    salary = job.salary_text
    if not salary and (job.salary_min or job.salary_max):
        low = str(job.salary_min or "")
        high = str(job.salary_max or "")
        salary = f"CHF {low}{'–' if low and high else ''}{high}"
    conversation = ChatConversation(
        listing_id=None,
        job_id=job.id,
        buyer_id=user.id,
        seller_id=job.employer_id,
        listing_type="job",
        listing_title=job.title[:100],
        listing_image_url=None,
        listing_price=salary,
        seller_name=(job.company or "Sweezy employer")[:100],
    )
    db.add(conversation)
    created_new = True
    try:
        db.flush()
        db.add_all(
            [
                ChatParticipant(conversation_id=conversation.id, user_id=user.id),
                ChatParticipant(conversation_id=conversation.id, user_id=job.employer_id),
            ]
        )
        db.commit()
    except IntegrityError:
        created_new = False
        db.rollback()
        conversation = db.execute(
            select(ChatConversation).where(
                ChatConversation.job_id == job.id,
                ChatConversation.buyer_id == user.id,
                ChatConversation.seller_id == job.employer_id,
            )
        ).scalar_one()
    db.refresh(conversation)
    if created_new:
        CHAT_CONVERSATIONS_CREATED.labels(listing_type="job").inc()
    return _conversation_response(db, conversation, user.id)


@router.get("/conversations", response_model=ConversationPage)
def list_conversations(
    db: DBSession,
    user: CurrentUser,
    archived: bool = False,
    cursor: datetime | None = None,
    limit: int = Query(30, ge=1, le=50),
) -> ConversationPage:
    stmt = (
        select(ChatConversation)
        .join(ChatParticipant, ChatParticipant.conversation_id == ChatConversation.id)
        .where(
            ChatParticipant.user_id == user.id,
            ChatParticipant.deleted_at.is_(None),
            ChatParticipant.archived.is_(archived),
        )
    )
    stmt = stmt.where(~_blocked_pair())
    if cursor:
        stmt = stmt.where(func.coalesce(ChatConversation.last_message_at, ChatConversation.created_at) < cursor)
    rows = db.execute(
        stmt.order_by(func.coalesce(ChatConversation.last_message_at, ChatConversation.created_at).desc()).limit(limit + 1)
    ).scalars().all()
    has_more = len(rows) > limit
    visible = rows[:limit]
    next_cursor = None
    if has_more and visible:
        next_cursor = _cursor(visible[-1].last_message_at or visible[-1].created_at)
    return ConversationPage(
        items=_conversation_responses(db, list(visible), user.id),
        next_cursor=next_cursor,
    )


@router.get("/conversations/unread-count")
def unread_count(db: DBSession, user: CurrentUser) -> dict[str, int]:
    unread = (
        _unread_by_conversation(user.id)
        .join(ChatConversation, ChatConversation.id == ChatMessage.conversation_id)
        .where(ChatParticipant.archived.is_(False), ChatParticipant.deleted_at.is_(None), ~_blocked_pair())
        .subquery()
    )
    return {"count": db.scalar(select(func.coalesce(func.sum(unread.c.unread), 0))) or 0}


@router.get("/conversations/{conversation_id}", response_model=ConversationResponse)
def get_conversation(conversation_id: str, db: DBSession, user: CurrentUser) -> ConversationResponse:
    conversation, _ = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    return _conversation_response(db, conversation, user.id)


@router.get("/conversations/{conversation_id}/messages", response_model=MessagePage)
def list_messages(
    conversation_id: str,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
    before: datetime | None = None,
    limit: int = Query(50, ge=1, le=100),
) -> MessagePage:
    conversation, _ = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    stmt = select(ChatMessage).where(
        ChatMessage.conversation_id == conversation.id,
        ChatMessage.deleted_at.is_(None),
    )
    if before:
        stmt = stmt.where(ChatMessage.created_at < before)
    rows = db.execute(stmt.order_by(ChatMessage.created_at.desc(), ChatMessage.id.desc()).limit(limit + 1)).scalars().all()
    has_more = len(rows) > limit
    rows = rows[:limit]
    next_cursor = _cursor(rows[-1].created_at) if has_more and rows else None
    rows.reverse()
    newly_delivered = [
        row for row in rows
        if row.sender_id != user.id and row.delivered_at is None
    ]
    if newly_delivered:
        delivered_at = _now()
        for row in newly_delivered:
            row.delivered_at = delivered_at
        db.commit()
        for row in newly_delivered:
            bg.add_task(
                chat_realtime.publish,
                row.sender_id,
                {
                    "type": "message.delivered",
                    "conversation_id": conversation.id,
                    "message_id": row.id,
                    "delivered_at": delivered_at.isoformat(),
                },
            )
    return MessagePage(
        items=[ChatMessageResponse.model_validate(row) for row in rows],
        next_cursor=next_cursor,
    )


@router.post("/conversations/{conversation_id}/messages", response_model=ChatMessageResponse, status_code=201)
def send_message(
    conversation_id: str,
    payload: ChatMessageCreate,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
) -> ChatMessageResponse:
    if not user.email_verified:
        raise HTTPException(status_code=403, detail="Verify your email before messaging")
    conversation, participant = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    if conversation.status != "active":
        raise HTTPException(status_code=409, detail="Conversation is closed")

    duplicate = db.execute(
        select(ChatMessage).where(
            ChatMessage.sender_id == user.id,
            ChatMessage.client_message_id == payload.client_message_id,
        )
    ).scalar_one_or_none()
    if duplicate:
        if duplicate.conversation_id != conversation.id:
            raise HTTPException(status_code=409, detail="client_message_id already used")
        return ChatMessageResponse.model_validate(duplicate)

    sent_last_minute = db.scalar(
        select(func.count()).select_from(ChatMessage).where(
            ChatMessage.sender_id == user.id,
            ChatMessage.created_at >= _now() - timedelta(minutes=1),
        )
    ) or 0
    if sent_last_minute >= 30:
        raise HTTPException(status_code=429, detail="Message rate limit exceeded")
    if len(_URL_PATTERN.findall(payload.body)) > 2:
        raise HTTPException(status_code=422, detail="Too many links in one message")

    message = ChatMessage(
        conversation_id=conversation.id,
        sender_id=user.id,
        client_message_id=payload.client_message_id,
        kind="text",
        body=payload.body,
    )
    return deliver_message(
        db, bg, conversation, participant, user, message,
        preview=payload.body.replace("\n", " ")[:240], push_text=payload.body,
    )


def deliver_message(
    db,
    bg: BackgroundTasks,
    conversation: ChatConversation,
    participant: ChatParticipant,
    user: User,
    message: ChatMessage,
    preview: str,
    push_text: str,
    push_label: str | None = None,
    push: bool = True,
) -> ChatMessageResponse:
    """Everything that happens when a message has passed the checks, the same for words, photos and voice."""
    now = _now()
    conversation_id = conversation.id
    sender_id, client_message_id = message.sender_id, message.client_message_id
    db.add(message)
    try:
        db.flush()
    except IntegrityError:
        # A repeated request was faster and has stored this message already.
        db.rollback()
        duplicate = db.execute(
            select(ChatMessage).where(
                ChatMessage.sender_id == sender_id,
                ChatMessage.client_message_id == client_message_id,
            )
        ).scalar_one_or_none()
        if duplicate and duplicate.conversation_id == conversation_id:
            return ChatMessageResponse.model_validate(duplicate)
        raise
    conversation.last_message_preview = preview
    conversation.last_message_sender_id = user.id
    conversation.last_message_at = now
    participant.last_read_at = now
    participant.archived = False

    recipient_id = _other_user_id(conversation, user.id)
    recipient = db.execute(
        select(ChatParticipant).where(
            ChatParticipant.conversation_id == conversation.id,
            ChatParticipant.user_id == recipient_id,
        )
    ).scalar_one()
    recipient.archived = False

    listing = db.get(ServiceListing, conversation.listing_id) if conversation.listing_id else None
    if user.id == conversation.seller_id and listing and listing.response_time_hours is None:
        elapsed = max(1, math.ceil((now - _utc(conversation.created_at)).total_seconds() / 3600))
        listing.response_time_hours = min(elapsed, 24 * 14)

    sender_name = _public_display_name(
        db,
        user.id,
        conversation.seller_name if user.id == conversation.seller_id else "Sweezy user",
    )
    if push and not recipient.muted:
        enqueue_chat_push(
            db,
            message_id=message.id,
            recipient_id=recipient_id,
            conversation_id=conversation.id,
            sender_name=sender_name,
            message_preview=push_text,
            label=push_label,
        )
    db.commit()
    db.refresh(message)
    kind = message.media.kind if message.media else message.kind
    CHAT_MESSAGES_SENT.labels(listing_type=conversation.listing_type, kind=kind).inc()
    response = ChatMessageResponse.model_validate(message)
    bg.add_task(
        chat_realtime.publish,
        recipient_id,
        {"type": "message.created", "conversation_id": conversation.id, "message": response.model_dump(mode="json")},
    )
    # The session of the request stays open until the background tasks are done: give its connection back now.
    db.commit()
    if conversation.listing_id and user.id == conversation.buyer_id:
        bg.add_task(maybe_send_auto_reply, conversation.id, message.id)
    return response


@router.post("/conversations/{conversation_id}/read", response_model=MarketplaceSafetyResponse)
def mark_read(
    conversation_id: str,
    payload: ReadReceiptCreate,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
) -> MarketplaceSafetyResponse:
    conversation, participant = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    message = db.get(ChatMessage, payload.message_id)
    if not message or message.conversation_id != conversation.id:
        raise HTTPException(status_code=404, detail="Message not found")
    current_read = _utc(participant.last_read_at) if participant.last_read_at else _utc(message.created_at)
    participant.last_read_at = max(current_read, _utc(message.created_at))
    read_at = _now()
    read_messages = db.execute(
        select(ChatMessage).where(
            ChatMessage.conversation_id == conversation.id,
            ChatMessage.sender_id != user.id,
            ChatMessage.created_at <= message.created_at,
            ChatMessage.read_at.is_(None),
        )
    ).scalars().all()
    for item in read_messages:
        item.delivered_at = item.delivered_at or read_at
        item.read_at = read_at
    db.commit()
    bg.add_task(
        chat_realtime.publish,
        _other_user_id(conversation, user.id),
        {
            "type": "message.read",
            "conversation_id": conversation.id,
            "message_id": message.id,
            "reader_id": user.id,
            "read_at": read_at.isoformat(),
        },
    )
    return MarketplaceSafetyResponse(message="Read receipt updated")


@router.patch("/conversations/{conversation_id}", response_model=ConversationResponse)
def update_conversation(
    conversation_id: str,
    payload: ConversationUpdate,
    db: DBSession,
    user: CurrentUser,
) -> ConversationResponse:
    conversation, participant = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    if payload.muted is not None:
        participant.muted = payload.muted
    if payload.archived is not None:
        participant.archived = payload.archived
    db.commit()
    return _conversation_response(db, conversation, user.id)


@router.post("/conversations/{conversation_id}/close", response_model=ConversationResponse)
def close_deal(
    conversation_id: str,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
) -> ConversationResponse:
    conversation, _ = _ensure_participant(db, conversation_id, user.id)
    _ensure_not_blocked(db, conversation)
    if user.id != conversation.seller_id:
        raise HTTPException(status_code=403, detail="Only listing owner can close a deal")
    if conversation.status == "closed":
        return _conversation_response(db, conversation, user.id)
    conversation.status = "closed"
    listing = db.get(ServiceListing, conversation.listing_id) if conversation.listing_id else None
    if listing:
        listing.status = "sold" if conversation.listing_type == "item" else "completed"
    message = ChatMessage(
        conversation_id=conversation.id,
        sender_id=user.id,
        client_message_id=f"system-close-{conversation.id}",
        kind="system",
        body="Угоду завершено. Тепер можна залишити відгук.",
    )
    db.add(message)
    db.flush()
    conversation.last_message_preview = message.body
    conversation.last_message_sender_id = user.id
    conversation.last_message_at = _now()
    buyer_participant = db.execute(
        select(ChatParticipant).where(
            ChatParticipant.conversation_id == conversation.id,
            ChatParticipant.user_id == conversation.buyer_id,
        )
    ).scalar_one()
    if not buyer_participant.muted:
        enqueue_chat_push(
            db,
            message_id=message.id,
            recipient_id=conversation.buyer_id,
            conversation_id=conversation.id,
            sender_name=conversation.seller_name,
            message_preview=message.body,
        )
    db.commit()
    db.refresh(message)
    CHAT_MESSAGES_SENT.labels(listing_type=conversation.listing_type, kind=message.kind).inc()
    CHAT_DEALS_CLOSED.labels(listing_type=conversation.listing_type).inc()
    bg.add_task(
        chat_realtime.publish,
        conversation.buyer_id,
        {
            "type": "conversation.closed",
            "conversation_id": conversation.id,
            "message": ChatMessageResponse.model_validate(message).model_dump(mode="json"),
        },
    )
    return _conversation_response(db, conversation, user.id)


@router.post("/conversations/{conversation_id}/review", response_model=MarketplaceSafetyResponse, status_code=201)
def review_deal(
    conversation_id: str,
    payload: ChatReviewCreate,
    db: DBSession,
    user: CurrentUser,
) -> MarketplaceSafetyResponse:
    conversation, _ = _ensure_participant(db, conversation_id, user.id)
    if conversation.status != "closed":
        raise HTTPException(status_code=409, detail="Close the deal before reviewing")
    existing = db.execute(
        select(MarketplaceReview).where(
            MarketplaceReview.conversation_id == conversation.id,
            MarketplaceReview.reviewer_id == user.id,
        )
    ).scalar_one_or_none()
    if existing:
        raise HTTPException(status_code=409, detail="Review already submitted")
    db.add(
        MarketplaceReview(
            conversation_id=conversation.id,
            reviewer_id=user.id,
            reviewed_user_id=_other_user_id(conversation, user.id),
            rating=payload.rating,
            comment=payload.comment.strip() if payload.comment else None,
        )
    )
    db.commit()
    CHAT_REVIEWS_CREATED.labels(listing_type=conversation.listing_type).inc()
    return MarketplaceSafetyResponse(message="Review submitted")


@router.post("/messages/{message_id}/report", response_model=MarketplaceSafetyResponse)
def report_message(
    message_id: str,
    payload: ChatReportCreate,
    db: DBSession,
    user: CurrentUser,
) -> MarketplaceSafetyResponse:
    message = db.get(ChatMessage, message_id)
    if not message:
        raise HTTPException(status_code=404, detail="Message not found")
    _conversation, _ = _ensure_participant(db, message.conversation_id, user.id)
    if message.sender_id == user.id:
        raise HTTPException(status_code=400, detail="You cannot report your own message")
    existing = db.execute(
        select(ChatMessageReport).where(
            ChatMessageReport.message_id == message.id,
            ChatMessageReport.reporter_id == user.id,
        )
    ).scalar_one_or_none()
    if not existing:
        report = ChatMessageReport(
                message_id=message.id,
                reporter_id=user.id,
                reason=payload.reason,
                details=payload.details.strip() if payload.details else None,
            )
        db.add(report)
        db.flush()
        context = {"legacy_report_id": report.id, "conversation_id": message.conversation_id, "message": message.body[:500]}
        if message.media:
            # The caption as well: the words of a removed message no longer have it.
            context["media"] = {
                "kind": message.media.kind,
                "duration_ms": message.media.duration_ms,
                "message_id": message.id,
                "caption": message.media.caption,
                "removed": message.media.removed,
            }
        ensure_case(db, source_type="chat_message", source_id=message.id, subject_user_id=message.sender_id, reporter_id=user.id, reason=payload.reason, details=payload.details, context=context)
        db.commit()
        CHAT_SAFETY_ACTIONS.labels(action="message_report").inc()
    return MarketplaceSafetyResponse(message="Report received for moderation")


@router.post("/conversations/{conversation_id}/block", response_model=MarketplaceSafetyResponse)
def block_chat_user(conversation_id: str, db: DBSession, user: CurrentUser) -> MarketplaceSafetyResponse:
    conversation, participant = _ensure_participant(db, conversation_id, user.id)
    other_id = _other_user_id(conversation, user.id)
    existing = db.execute(
        select(MarketplaceBlock).where(
            MarketplaceBlock.user_id == user.id,
            MarketplaceBlock.blocked_author_id == other_id,
        )
    ).scalar_one_or_none()
    if not existing:
        db.add(MarketplaceBlock(user_id=user.id, blocked_author_id=other_id))
    participant.archived = True
    db.commit()
    CHAT_SAFETY_ACTIONS.labels(action="user_block").inc()
    return MarketplaceSafetyResponse(message="User blocked")


@devices_router.post("/push", response_model=PushDeviceResponse)
def register_push_device(payload: PushDeviceCreate, db: DBSession, user: CurrentUser) -> PushDeviceResponse:
    token = payload.token
    device = db.execute(select(PushDevice).where(PushDevice.token == token)).scalar_one_or_none()
    if device:
        if device.user_id != user.id:
            if device.enabled:
                raise HTTPException(status_code=409, detail="Push token is already bound to another account")
            # The other person signed out on this phone, so it is free for the next one.
            device.user_id = user.id
        device.platform = payload.platform
        device.environment = payload.environment
        device.enabled = True
        device.revoked_at = None
        device.last_seen_at = _now()
    else:
        device = PushDevice(user_id=user.id, token=token, platform=payload.platform, environment=payload.environment)
        db.add(device)
    db.commit()
    db.refresh(device)
    return PushDeviceResponse(id=device.id, enabled=device.enabled)


@devices_router.delete("/push/{token}", status_code=204)
def unregister_push_device(token: str, db: DBSession, user: CurrentUser) -> None:
    device = db.execute(
        select(PushDevice).where(PushDevice.token.in_({token, token.lower()}), PushDevice.user_id == user.id)
    ).scalars().first()
    if device:
        device.enabled = False
        device.revoked_at = _now()
        db.commit()


def _check_socket_user(user_id: str) -> None:
    from ..services.moderation import refresh_safety_state

    with SessionLocal() as db:
        user = UserService.get_by_id(db, user_id)
        if not user or not user.is_active:
            raise ValueError("Inactive user")
        refresh_safety_state(db, user)
        if user.safety_status in {"suspended", "banned"}:
            raise ValueError("Restricted user")


def _typing_recipient(conversation_id: str, user_id: str) -> str | None:
    with SessionLocal() as db:
        conversation = db.get(ChatConversation, conversation_id)
        if not conversation or user_id not in _participant_ids(conversation):
            return None
        if _is_blocked(db, conversation.buyer_id, conversation.seller_id):
            return None
        return _other_user_id(conversation, user_id)


@router.websocket("/ws")
async def chat_websocket(websocket: WebSocket) -> None:
    if not get_settings().CHAT_ENABLED:
        await websocket.close(code=1013, reason="Chat is temporarily unavailable")
        return
    authorization = websocket.headers.get("authorization", "")
    token = authorization.removeprefix("Bearer ").strip()
    try:
        payload = decode_token(token)
        if payload.get("type") != "access":
            raise ValueError("Access token required")
        user_id = str(payload["sub"])
        # In a thread: this function runs on the event loop, and every request waits while it waits.
        await asyncio.to_thread(_check_socket_user, user_id)
    except Exception:  # noqa: BLE001 - websocket authentication rejects every malformed token variant
        await websocket.close(code=4401, reason="Invalid authentication")
        return

    await chat_realtime.connect(user_id, websocket)
    try:
        await websocket.send_json({"type": "connected"})
        while True:
            incoming = await websocket.receive_json()
            event_type = incoming.get("type")
            if event_type == "ping":
                await websocket.send_json({"type": "pong"})
                continue
            if event_type != "typing":
                continue
            conversation_id = str(incoming.get("conversation_id", ""))
            typing_key = (user_id, conversation_id)
            now_monotonic = time.monotonic()
            is_typing = bool(incoming.get("is_typing"))
            if is_typing and now_monotonic - _typing_last_sent.get(typing_key, 0) < 0.75:
                continue
            _typing_last_sent[typing_key] = now_monotonic
            recipient_id = await asyncio.to_thread(_typing_recipient, conversation_id, user_id)
            if recipient_id is None:
                continue
            await chat_realtime.publish(
                recipient_id,
                {
                    "type": "typing",
                    "conversation_id": conversation_id,
                    "user_id": user_id,
                    "is_typing": is_typing,
                },
            )
    except WebSocketDisconnect:
        pass
    finally:
        for key in [key for key in _typing_last_sent if key[0] == user_id]:
            _typing_last_sent.pop(key, None)
        await chat_realtime.disconnect(user_id, websocket)


@admin_router.get("/chat/reports", response_model=list[AdminChatReportResponse])
def admin_chat_reports(
    db: DBSession,
    _: CurrentAdmin,
    report_status: str = Query("open", alias="status", pattern="^(open|resolved|dismissed)$"),
    limit: int = Query(50, ge=1, le=100),
) -> list[AdminChatReportResponse]:
    reports = db.execute(
        select(ChatMessageReport)
        .where(ChatMessageReport.status == report_status)
        .order_by(ChatMessageReport.created_at.desc())
        .limit(limit)
    ).scalars().all()
    output: list[AdminChatReportResponse] = []
    for report in reports:
        message = db.get(ChatMessage, report.message_id)
        if not message:
            continue
        context = db.execute(
            select(ChatMessage)
            .where(ChatMessage.conversation_id == message.conversation_id)
            .order_by(ChatMessage.created_at.desc())
            .limit(10)
        ).scalars().all()
        context.reverse()
        output.append(
            AdminChatReportResponse(
                id=report.id,
                status=report.status,
                reason=report.reason,
                details=report.details,
                created_at=report.created_at,
                reporter_id=report.reporter_id,
                message=ChatMessageResponse.model_validate(message),
                context=[ChatMessageResponse.model_validate(item) for item in context],
            )
        )
    return output


@admin_router.patch("/chat/reports/{report_id}", response_model=MarketplaceSafetyResponse)
def resolve_chat_report(
    report_id: str,
    payload: AdminChatReportUpdate,
    db: DBSession,
    admin: CurrentAdmin,
) -> MarketplaceSafetyResponse:
    report = db.get(ChatMessageReport, report_id)
    if not report:
        raise HTTPException(status_code=404, detail="Report not found")
    report.status = payload.status
    report.resolved_by = str(admin["sub"])
    report.resolved_at = _now()
    db.commit()
    return MarketplaceSafetyResponse(message="Report updated")
