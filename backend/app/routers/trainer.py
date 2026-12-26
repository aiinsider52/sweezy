"""Speaking trainer: German practice and job interviews, one answer at a time.

The phone turns speech into text and keeps the conversation. The server passes the text on to the AI and
stores one row of counters per conversation. Nothing from a request or an answer is logged.
"""
from __future__ import annotations

import json
from datetime import datetime, time, timedelta, timezone
from typing import Annotated
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials
from pydantic import BaseModel
from sqlalchemy import case, or_
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.logging import get_logger
from ..core.rate_limit import limiter
from ..dependencies import CurrentUser, get_current_user, get_db, optional_security_scheme
from ..models import TrainerSession, User
from ..schemas.trainer import (
    TrainerQuota,
    TrainerStatus,
    TrainerSummaryRequest,
    TrainerSummaryResponse,
    TrainerTurnRequest,
    TrainerTurnResponse,
)
from ..services.trainer_privacy import Masker
from ..services.trainer_prompts import (
    SummaryOutput,
    TurnOutput,
    clean_summary,
    clean_turn,
    model_input,
    summary_instructions,
    turn_instructions,
)
from .ai import _strict_schema
from .subscriptions import _compute_is_premium

router = APIRouter()
log = get_logger(module="trainer")

TIME_ZONE = ZoneInfo("Europe/Zurich")  # the same time in Switzerland, Germany and Austria
SESSION_MAX_AGE = timedelta(hours=3)
FIRST_ANSWER_HOLD = timedelta(minutes=2)
KEEP_SESSIONS = timedelta(days=90)
# Ten answers and four more tries. Every call costs money, also one that fails.
TURN_CALLS = 14
SUMMARY_CALLS = 2
# Conversations whose first answer failed are free, but not without end.
FAILED_STARTS_PER_DAY = 10


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _utc(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)  # SQLite returns times without a zone


# --- Counting ----------------------------------------------------------------------------------

def _period(is_plus: bool, now: datetime) -> tuple[datetime, datetime]:
    """Start and end of the current day (Plus) or week (free), midnight to midnight in Zurich."""
    today = now.astimezone(TIME_ZONE).date()
    first = today if is_plus else today - timedelta(days=today.weekday())
    after = first + timedelta(days=1 if is_plus else 7)
    return datetime.combine(first, time.min, TIME_ZONE), datetime.combine(after, time.min, TIME_ZONE)


def _quota(db: Session, user: User, now: datetime, *, except_session: str | None = None) -> TrainerQuota:
    settings = get_settings()
    is_plus = _compute_is_premium(user.subscription_status or "free", user.subscription_expire_at)
    start, end = _period(is_plus, now)
    limit = settings.TRAINER_PLUS_DAILY if is_plus else settings.TRAINER_FREE_WEEKLY
    counted = db.query(TrainerSession.id).filter(
        TrainerSession.user_id == user.id,
        TrainerSession.is_plus.is_(is_plus),
        TrainerSession.started_at >= start.astimezone(timezone.utc),
        or_(TrainerSession.turns >= 1, TrainerSession.pending_until > now),
    )
    if except_session:
        counted = counted.filter(TrainerSession.id != except_session)
    used = counted.count()
    return TrainerQuota(
        is_plus=is_plus, period="day" if is_plus else "week", limit=limit, used=used, left=max(0, limit - used),
        resets_at=end, plus_daily=settings.TRAINER_PLUS_DAILY,
    )


def _closed() -> HTTPException:
    return HTTPException(status_code=409, detail={"code": "trainer_session_closed"})


def _day_used_up(limit: int, resets_at: datetime) -> HTTPException:
    return HTTPException(
        status_code=429, detail={"code": "trainer_daily_limit", "limit": limit, "resets_at": resets_at.isoformat()}
    )


def _check_failed_starts(db: Session, user: User, now: datetime) -> None:
    starts = [
        started_at for (started_at,) in db.query(TrainerSession.started_at).filter(
            TrainerSession.user_id == user.id,
            TrainerSession.turns == 0,
            TrainerSession.started_at > now - timedelta(days=1),
        )
    ]
    if len(starts) >= FAILED_STARTS_PER_DAY:
        resets_at = (_utc(min(starts)) + timedelta(days=1)).astimezone(TIME_ZONE)
        raise _day_used_up(FAILED_STARTS_PER_DAY, resets_at)


def _open_turn(db: Session, user_id: str, payload: TrainerTurnRequest, now: datetime) -> datetime | None:
    """Count this call. Returns until when the conversation is held, if this is its first answer.

    Runs under a lock on the user's row, which is released before the AI is called.
    """
    user = db.query(User).filter(User.id == user_id).populate_existing().with_for_update().one()
    session_id = str(payload.session_id)
    session = db.get(TrainerSession, session_id)
    if session is None:
        _check_failed_starts(db, user, now)
        db.query(TrainerSession).filter(
            TrainerSession.user_id == user.id, TrainerSession.started_at < now - KEEP_SESSIONS
        ).delete(synchronize_session=False)
        session = TrainerSession(
            id=session_id, user_id=user.id, scene=payload.scene, level=payload.level, country=payload.country,
            turns=0, calls=0, summaries=0, started_at=now,
        )
    elif (
        session.user_id != user.id
        or session.finished_at is not None
        or _utc(session.started_at) < now - SESSION_MAX_AGE
        or session.calls >= TURN_CALLS
    ):
        raise _closed()
    held_until = None
    if session.turns == 0:
        # Not charged yet, also when an earlier try failed: another conversation may have used the last one since.
        quota = _quota(db, user, now, except_session=session_id)
        if quota.left == 0 and quota.is_plus:
            raise _day_used_up(quota.limit, quota.resets_at)
        if quota.left == 0:
            raise HTTPException(status_code=402, detail={
                "code": "plus_required", "feature": "trainer", "free_limit": quota.limit,
                "resets_at": quota.resets_at.isoformat(),
            })
        session.is_plus = quota.is_plus
        session.pending_until = held_until = now + FIRST_ANSWER_HOLD
    session.calls += 1
    db.add(session)
    try:
        db.commit()
    except IntegrityError:
        raise _closed()  # somebody else used the same id at the same moment
    return held_until


def _open_summary(db: Session, user_id: str, payload: TrainerSummaryRequest, now: datetime) -> None:
    session = (
        db.query(TrainerSession)
        .filter(TrainerSession.id == str(payload.session_id), TrainerSession.user_id == user_id)
        .with_for_update()
        .one_or_none()
    )
    if (
        session is None
        or session.turns < 1
        or _utc(session.started_at) < now - SESSION_MAX_AGE
        or session.summaries >= SUMMARY_CALLS
    ):
        raise _closed()
    session.summaries += 1
    db.commit()


# --- Calling the AI ----------------------------------------------------------------------------

def _model_call(name: str, output: type[BaseModel], instructions: str, data: str, max_output_tokens: int) -> dict:
    return {
        "store": False,
        "model": get_settings().OPENAI_TRAINER_MODEL,
        "reasoning": {"effort": "none"},
        "max_output_tokens": max_output_tokens,
        "instructions": instructions,
        "input": data,
        "text": {"format": {"type": "json_schema", "name": name, "strict": True, "schema": _strict_schema(output)}},
    }


def turn_call(payload: TrainerTurnRequest, masker: Masker) -> dict:
    return _model_call("trainer_turn", TurnOutput, turn_instructions(payload), model_input(payload, masker), 900)


def summary_call(payload: TrainerSummaryRequest, masker: Masker) -> dict:
    return _model_call(
        "trainer_summary", SummaryOutput, summary_instructions(payload), model_input(payload, masker), 4000
    )


def _ask(call: dict, *, timeout: float) -> dict:
    from openai import OpenAI

    client = OpenAI(api_key=get_settings().OPENAI_API_KEY, timeout=timeout, max_retries=1)
    return json.loads(client.responses.create(**call).output_text)


def _ai_error(status_code: int, code: str) -> JSONResponse:
    # Returned, not raised: Sentry reports a raised 5xx together with the request body, and that is the conversation.
    return JSONResponse(status_code=status_code, content={"detail": {"code": code}})


def _log_failure(call: str, exc: Exception) -> None:
    # Only what kind of error it was: the message can quote the answer.
    log.warning("trainer_ai_failed", call=call, error=type(exc).__name__, status=getattr(exc, "status_code", None))


def _available() -> bool:
    settings = get_settings()
    return bool(settings.TRAINER_ENABLED and settings.OPENAI_API_KEY)


def _status_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(optional_security_scheme)],
    db: Session = Depends(get_db),
):
    """A guest may only learn that the trainer is switched off. Any token goes through the usual check."""
    if credentials is not None:
        return get_current_user(credentials, db)
    if _available():
        raise HTTPException(status_code=401, detail="Not authenticated", headers={"WWW-Authenticate": "Bearer"})
    return None


@router.get("", response_model=TrainerStatus)
@limiter.limit("60/minute")
def trainer_status(request: Request, user: Annotated[object | None, Depends(_status_user)], db: Session = Depends(get_db)):
    if not _available():
        return _ai_error(503, "ai_unavailable")
    return TrainerStatus(quota=_quota(db, user, _now()))


@router.post("/turn", response_model=TrainerTurnResponse)
@limiter.limit("30/minute")
def trainer_turn(request: Request, payload: TrainerTurnRequest, user: CurrentUser, db: Session = Depends(get_db)):
    if not _available():
        return _ai_error(503, "ai_unavailable")
    held_until = _open_turn(db, user.id, payload, _now())
    session = db.query(TrainerSession).filter(TrainerSession.id == str(payload.session_id))
    masker = Masker()
    try:
        output = TurnOutput.model_validate(_ask(turn_call(payload, masker), timeout=12))
        fields = clean_turn(output, payload, masker)
    except Exception as exc:
        _log_failure("turn", exc)
        # Free the conversation again, unless a second request for the same answer is still waiting.
        session.filter(TrainerSession.pending_until == held_until).update(
            {TrainerSession.pending_until: None}, synchronize_session=False
        )
        db.commit()
        return _ai_error(502, "ai_failed")
    # Set to the number of answers, not increased: the same request twice counts once.
    turns = len(payload.answers)
    session.update(
        {
            TrainerSession.turns: case((TrainerSession.turns < turns, turns), else_=TrainerSession.turns),
            TrainerSession.pending_until: None,
        },
        synchronize_session=False,
    )
    db.commit()
    return TrainerTurnResponse(**fields, quota=_quota(db, user, _now()))


@router.post("/summary", response_model=TrainerSummaryResponse)
@limiter.limit("6/minute")
def trainer_summary(
    request: Request, payload: TrainerSummaryRequest, user: CurrentUser, db: Session = Depends(get_db)
):
    if not _available():
        return _ai_error(503, "ai_unavailable")
    _open_summary(db, user.id, payload, _now())
    try:
        output = SummaryOutput.model_validate(_ask(summary_call(payload, Masker()), timeout=30))
        summary = clean_summary(output, payload)
    except Exception as exc:
        _log_failure("summary", exc)
        return _ai_error(502, "ai_failed")
    db.query(TrainerSession).filter(
        TrainerSession.id == str(payload.session_id), TrainerSession.finished_at.is_(None)
    ).update({TrainerSession.finished_at: _now()}, synchronize_session=False)
    db.commit()
    return summary
