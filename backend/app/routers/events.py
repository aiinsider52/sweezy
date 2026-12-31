import math
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Query, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import and_, case, func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.event_promotion import as_utc, extended_promotion
from ..core.idempotency import IdempotencyKey, id_for_key
from ..core.text_search import SEARCH_MAX_LENGTH, contains_words
from ..core.security import decode_token
from ..dependencies import CurrentAdmin, CurrentUser, DBSession
from ..models.event_listing import EventListing, EventReport
from ..models.marketplace import MarketplaceBlock
from ..models.user import User
from ..schemas.events import (
    EventCategory,
    EventListingCreate,
    EventListingDetail,
    EventListingPage,
    EventListingResponse,
    EventListingUpdate,
    EventPromotionRequest,
    EventReportCreate,
    EventSafetyResponse,
)
from ..services.audit import log_audit
from ..services.events_moderation import moderate_event_listing
from ..services.users import UserService
from ..services.moderation import ensure_case
from ..core.countries import normalize_country_code, normalize_subdivision_code


router = APIRouter()
admin_router = APIRouter()

_optional_bearer = HTTPBearer(auto_error=False)


def _is_premium(user) -> bool:
    if (user.subscription_status or "free") not in {"trial", "premium"}: return False
    expires = user.subscription_expire_at
    if expires is None: return True
    now = datetime.now(expires.tzinfo) if expires.tzinfo else datetime.utcnow()
    return expires > now


def _get_optional_user_id(
    db: DBSession,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(_optional_bearer),
) -> str | None:
    if credentials is None:
        return None
    try:
        payload = decode_token(credentials.credentials)
        user_id = payload.get("sub")
        if not user_id:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")
        user = UserService.get_by_id(db, user_id)
        if not user or not user.is_active:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")
        return user.id
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")


@router.get("", response_model=EventListingPage, include_in_schema=False)
@router.get("/", response_model=EventListingPage)
def list_events(
    db: DBSession,
    category: Optional[EventCategory] = None,
    canton: Optional[str] = None,
    country_code: str = Query("CH", min_length=2, max_length=2),
    subdivision_code: Optional[str] = Query(None, min_length=1, max_length=10),
    search: Optional[str] = Query(None, max_length=SEARCH_MAX_LENGTH, description="Every word has to occur."),
    page: int = Query(1, ge=1),
    per_page: int = Query(20, ge=1, le=100),
    upcoming_only: bool = Query(True),
    free_only: bool = Query(False, description="Only events marked as free."),
    promoted_first: bool = Query(
        True, description="Put currently promoted upcoming events ahead of the regular order."
    ),
    user_id: str | None = Depends(_get_optional_user_id),
) -> EventListingPage:
    try:
        country_code = normalize_country_code(country_code)
        subdivision_code = normalize_subdivision_code(country_code, subdivision_code or canton)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    stmt = select(EventListing).where(EventListing.status == "approved", EventListing.is_private.is_(False))
    count_stmt = select(func.count()).select_from(EventListing).where(
        EventListing.status == "approved", EventListing.is_private.is_(False))
    stmt = stmt.where(EventListing.country_code == country_code)
    count_stmt = count_stmt.where(EventListing.country_code == country_code)

    if category:
        stmt = stmt.where(EventListing.category == category.value)
        count_stmt = count_stmt.where(EventListing.category == category.value)
    if subdivision_code:
        stmt = stmt.where(EventListing.subdivision_code == subdivision_code)
        count_stmt = count_stmt.where(EventListing.subdivision_code == subdivision_code)
    found = contains_words(
        search,
        EventListing.title,
        EventListing.description,
        EventListing.organizer_name,
        EventListing.city,
        EventListing.venue_name,
    )
    stmt = stmt.where(*found)
    count_stmt = count_stmt.where(*found)
    if free_only:
        stmt = stmt.where(EventListing.is_free.is_(True))
        count_stmt = count_stmt.where(EventListing.is_free.is_(True))
    if upcoming_only:
        # "Upcoming" includes events that already opened and are still running
        # (a Christmas market from 20 Nov to 23 Dec), not only future starts.
        now = datetime.utcnow()
        still_on = func.coalesce(EventListing.ends_at, EventListing.starts_at) >= now
        stmt = stmt.where(still_on)
        count_stmt = count_stmt.where(still_on)
    if user_id:
        blocked_authors = select(MarketplaceBlock.blocked_author_id).where(MarketplaceBlock.user_id == user_id)
        stmt = stmt.where((EventListing.author_id.is_(None)) | (~EventListing.author_id.in_(blocked_authors)))
        count_stmt = count_stmt.where((EventListing.author_id.is_(None)) | (~EventListing.author_id.in_(blocked_authors)))

    total: int = db.scalar(count_stmt) or 0
    pages = max(1, math.ceil(total / per_page))
    offset = (page - 1) * per_page

    # The id decides between equal ones, or the pages could repeat one event and leave another out.
    ordering = [EventListing.starts_at.asc(), EventListing.created_at.desc(), EventListing.id]
    if promoted_first:
        # Portable CASE (SQLite + Postgres): live promotions of upcoming or still
        # running events rank 0, everything else keeps the regular order behind them.
        promotion_now = datetime.now(timezone.utc)
        promoted_rank = case(
            (
                and_(
                    EventListing.promoted_until.is_not(None),
                    EventListing.promoted_until > promotion_now,
                    func.coalesce(EventListing.ends_at, EventListing.starts_at) >= promotion_now,
                ),
                0,
            ),
            else_=1,
        )
        ordering.insert(0, promoted_rank.asc())

    rows = db.execute(stmt.order_by(*ordering).offset(offset).limit(per_page)).scalars().all()

    return EventListingPage(
        items=[EventListingResponse.model_validate(r) for r in rows],
        total=total,
        page=page,
        per_page=per_page,
        pages=pages,
    )


@router.get("/my", response_model=list[EventListingDetail])
def my_events(db: DBSession, user: CurrentUser) -> list[EventListingDetail]:
    rows = (
        db.query(EventListing)
        .filter(EventListing.author_id == user.id)
        .order_by(EventListing.starts_at.asc(), EventListing.created_at.desc())
        .all()
    )
    return [EventListingDetail.model_validate(r) for r in rows]


@router.post("/{event_id}/report", response_model=EventSafetyResponse)
def report_event(
    event_id: str,
    payload: EventReportCreate,
    db: DBSession,
    user: CurrentUser,
) -> EventSafetyResponse:
    event = db.get(EventListing, event_id)
    if not event or event.status != "approved":
        raise HTTPException(status_code=404, detail="Event not found")
    if event.author_id == user.id:
        raise HTTPException(status_code=400, detail="You cannot report your own event")

    existing = db.execute(
        select(EventReport).where(EventReport.event_id == event_id, EventReport.reporter_id == user.id)
    ).scalar_one_or_none()
    if existing:
        return EventSafetyResponse(message="Report already received")

    report = EventReport(
            event_id=event_id,
            reporter_id=user.id,
            reason=payload.reason.strip().lower(),
            details=payload.details.strip() if payload.details else None,
        )
    db.add(report)
    db.flush()
    ensure_case(db, source_type="event", source_id=event.id, subject_user_id=event.author_id, reporter_id=user.id, reason=payload.reason, details=payload.details, context={"legacy_report_id": report.id, "title": event.title, "starts_at": event.starts_at.isoformat()})
    event.report_count += 1
    if event.report_count >= 3:
        event.status = "pending"
        event.is_verified = False
    db.add(event)
    db.commit()
    return EventSafetyResponse(message="Report received for moderation")


@router.get("/{event_id}", response_model=EventListingResponse)
def get_event(event_id: str, db: DBSession) -> EventListingResponse:
    """Public event detail omits contact_value; owners still get it via /events/my."""
    event = db.get(EventListing, event_id)
    if not event or event.status != "approved":
        raise HTTPException(status_code=404, detail="Event not found")

    event.view_count += 1
    db.add(event)
    db.commit()
    db.refresh(event)
    return EventListingResponse.model_validate(event)


@router.post("", response_model=EventListingResponse, status_code=status.HTTP_201_CREATED, include_in_schema=False)
@router.post("/", response_model=EventListingResponse, status_code=status.HTTP_201_CREATED)
def create_event(
    payload: EventListingCreate,
    bg: BackgroundTasks,
    db: DBSession,
    user: CurrentUser,
    idempotency_key: IdempotencyKey = None,
) -> EventListingResponse:
    if not user.email_verified:
        raise HTTPException(status_code=403, detail="Verify your email before creating an event")
    event_id = id_for_key("event", user.id, idempotency_key)
    if event_id and (sent := db.get(EventListing, event_id)):
        return EventListingResponse.model_validate(sent)
    if payload.is_private and not _is_premium(user):
        raise HTTPException(status_code=402, detail={"code": "plus_required", "feature": "private_events"})
    event = EventListing(
        title=payload.title,
        description=payload.description,
        category=payload.category.value,
        canton=payload.canton,
        country_code=payload.country_code,
        subdivision_code=payload.subdivision_code,
        currency_code=payload.currency_code,
        city=payload.city,
        venue_name=payload.venue_name,
        address=payload.address,
        starts_at=payload.starts_at,
        ends_at=payload.ends_at,
        is_free=payload.is_free,
        is_private=payload.is_private,
        price_info=payload.price_info,
        contact_type=payload.contact_type.value,
        contact_value=payload.contact_value,
        organizer_name=payload.organizer_name,
        author_id=user.id,
        status="pending",
    )
    if event_id:
        event.id = event_id
    db.add(event)
    try:
        db.commit()
    except IntegrityError:
        # Both tries were on their way at the same time, and the other one was faster.
        db.rollback()
        if event_id and (sent := db.get(EventListing, event_id)):
            return EventListingResponse.model_validate(sent)
        raise
    db.refresh(event)
    response = EventListingResponse.model_validate(event)
    # The session of the request stays open until the background task is done: give its connection back now.
    db.commit()
    bg.add_task(moderate_event_listing, event.id)
    return response


@router.patch("/{event_id}", response_model=EventListingDetail)
def update_event(
    event_id: str,
    payload: EventListingUpdate,
    db: DBSession,
    user: CurrentUser,
) -> EventListingDetail:
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")

    is_owner = event.author_id == user.id
    if not is_owner:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized")

    data = payload.model_dump(exclude_unset=True)
    if not data:
        return EventListingDetail.model_validate(event)

    if data.get("is_private") and not _is_premium(user):
        raise HTTPException(status_code=402, detail={"code": "plus_required", "feature": "private_events"})
    for field in ["title", "description", "venue_name", "address", "starts_at", "ends_at", "is_free", "is_private", "price_info"]:
        if field in data:
            setattr(event, field, data[field])

    if event.status == "rejected":
        event.status = "pending"
        event.rejection_reason = None

    db.add(event)
    db.commit()
    db.refresh(event)
    return EventListingDetail.model_validate(event)


@router.delete("/{event_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_event(event_id: str, db: DBSession, user: CurrentUser) -> None:
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")

    is_admin = getattr(user, "is_superuser", False) or getattr(user, "role", "") == "admin"
    is_owner = event.author_id == user.id
    if not is_owner and not is_admin:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized")

    db.delete(event)
    db.commit()


@admin_router.get("/events", response_model=list[EventListingDetail])
def admin_list_events(
    _: CurrentAdmin,
    db: DBSession,
    listing_status: Optional[str] = Query(None, alias="status"),
    limit: int = Query(500, ge=1, le=1000),
    offset: int = Query(0, ge=0),
) -> list[EventListingDetail]:
    stmt = select(EventListing)
    if listing_status:
        stmt = stmt.where(EventListing.status == listing_status)
    rows = db.execute(stmt.order_by(
        # Without a status the coming events come before the thousand past ones.
        (EventListing.starts_at < func.now()).asc(), EventListing.starts_at.asc(), EventListing.id
    ).offset(offset).limit(limit)).scalars().all()
    return [EventListingDetail.model_validate(r) for r in rows]


@admin_router.patch("/events/{event_id}/approve", response_model=EventListingDetail)
def admin_approve_event(event_id: str, _: CurrentAdmin, db: DBSession) -> EventListingDetail:
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")

    event.status = "approved"
    event.rejection_reason = None
    event.last_moderated_at = datetime.utcnow()
    # Curated Sweezy events have no community author. Community organizers are
    # moderated, but are not represented as identity-verified.
    event.is_verified = event.author_id is None
    db.add(event)
    db.commit()
    db.refresh(event)
    return EventListingDetail.model_validate(event)


@admin_router.patch("/events/{event_id}/reject", response_model=EventListingDetail)
def admin_reject_event(
    event_id: str,
    payload: Dict[str, Any],
    _: CurrentAdmin,
    db: DBSession,
) -> EventListingDetail:
    reason = payload.get("reason")
    if not reason:
        raise HTTPException(status_code=400, detail="Rejection reason is required")

    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")

    event.status = "rejected"
    event.rejection_reason = reason
    db.add(event)
    db.commit()
    db.refresh(event)
    return EventListingDetail.model_validate(event)


def _iso(value: datetime | None) -> str | None:
    value = as_utc(value)
    return value.isoformat() if value else None


def _audit_promotion(db: Session, admin: dict, action: str, event: EventListing, before: datetime | None) -> None:
    actor = db.get(User, admin.get("sub"))
    log_audit(
        db,
        user_email=actor.email if actor else f"admin:{admin.get('sub', 'unknown')}",
        action=action,
        entity="event_listing",
        entity_id=event.id,
        before={"promoted_until": _iso(before)},
        after={"promoted_until": _iso(event.promoted_until)},
    )


@admin_router.patch("/events/{event_id}/promote", response_model=EventListingDetail)
def admin_promote_event(
    event_id: str,
    payload: EventPromotionRequest,
    admin: CurrentAdmin,
    db: DBSession,
) -> EventListingDetail:
    """Feature an approved event for `days` days, stacking on a running promotion."""
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")
    if event.status != "approved":
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Only approved events can be promoted")

    before = event.promoted_until
    event.promoted_until = extended_promotion(before, payload.days)
    db.add(event)
    db.commit()
    db.refresh(event)
    _audit_promotion(db, admin, "event_promote", event, before)
    return EventListingDetail.model_validate(event)


@admin_router.delete("/events/{event_id}/promote", response_model=EventListingDetail)
def admin_stop_event_promotion(event_id: str, admin: CurrentAdmin, db: DBSession) -> EventListingDetail:
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")

    before = event.promoted_until
    event.promoted_until = None
    db.add(event)
    db.commit()
    db.refresh(event)
    _audit_promotion(db, admin, "event_unpromote", event, before)
    return EventListingDetail.model_validate(event)


@admin_router.delete("/events/{event_id}", status_code=status.HTTP_204_NO_CONTENT)
def admin_delete_event(event_id: str, _: CurrentAdmin, db: DBSession) -> None:
    event = db.get(EventListing, event_id)
    if not event:
        raise HTTPException(status_code=404, detail="Event not found")
    db.delete(event)
    db.commit()
