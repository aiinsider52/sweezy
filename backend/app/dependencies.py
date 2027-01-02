from __future__ import annotations

from typing import Annotated, Dict

from fastapi import Depends, HTTPException, status
from fastapi.exceptions import RequestValidationError
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from slowapi.errors import RateLimitExceeded
from sqlalchemy.orm import Session

from .core.database import get_db
from .core.security import decode_token, token_is_revoked
from .services.users import UserService
from .models.subscription import PremiumUsage
from .models.user import User
from datetime import datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo


security_scheme = HTTPBearer(auto_error=True)
optional_security_scheme = HTTPBearer(auto_error=False)


def get_current_admin(
    credentials: Annotated[HTTPAuthorizationCredentials, Depends(security_scheme)],
    db: Session = Depends(get_db),
) -> Dict:
    try:
        payload = decode_token(credentials.credentials)
        user_id = payload.get("sub")
        user = UserService.get_by_id(db, user_id) if user_id else None
        if not user or not user.is_active or not user.is_superuser or not payload.get("is_admin"):
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authorized")
        if token_is_revoked(payload, user.tokens_valid_after):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Token revoked")
        return payload
    except HTTPException:
        raise
    except Exception as exc:
        from .services.incidents import record_incident

        record_incident(
            source="auth",
            title="Admin authentication processing failed",
            severity="warning",
            message=type(exc).__name__,
            dedupe_key=type(exc).__name__,
        )
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")


CurrentAdmin = Annotated[Dict, Depends(get_current_admin)]
DBSession = Annotated[Session, Depends(get_db)]


def is_current_admin(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(optional_security_scheme)],
    db: Session = Depends(get_db),
) -> bool:
    if credentials is None:
        return False
    try:
        payload = decode_token(credentials.credentials)
        user = UserService.get_by_id(db, payload.get("sub"))
        return bool(user and user.is_active and user.is_superuser and payload.get("is_admin"))
    except Exception:
        return False


OptionalAdmin = Annotated[bool, Depends(is_current_admin)]


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials, Depends(security_scheme)],
    db: Session = Depends(get_db),
):
    try:
        payload = decode_token(credentials.credentials)
        user_id = payload.get("sub")
        if not user_id:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token")
        user = UserService.get_by_id(db, user_id)
        if not user or not user.is_active:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user")
        if token_is_revoked(payload, user.tokens_valid_after):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Token revoked")
        from .services.moderation import refresh_safety_state
        refresh_safety_state(db, user)
        if user.safety_status == "banned":
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail={"code": "account_banned"})
        if user.safety_status == "suspended":
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail={"code": "account_suspended", "until": user.safety_suspended_until.isoformat() if user.safety_suspended_until else None},
            )
        return user
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")

CurrentUser = Annotated[object, Depends(get_current_user)]


def get_optional_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(optional_security_scheme)],
    db: Session = Depends(get_db),
):
    if credentials is None:
        return None
    try:
        payload = decode_token(credentials.credentials)
        user = UserService.get_by_id(db, payload.get("sub"))
        if not user or not user.is_active:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user")
        return user
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")


OptionalCurrentUser = Annotated[object | None, Depends(get_optional_current_user)]


def require_roles(*roles: str):
    def dependency(
        credentials: Annotated[HTTPAuthorizationCredentials, Depends(security_scheme)],
        db: Session = Depends(get_db),
    ):
        try:
            payload = decode_token(credentials.credentials)
        except Exception as exc:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication") from exc
        user_id = payload.get("sub")
        user = UserService.get_by_id(db, user_id) if user_id else None
        if not user or not user.is_active:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid authentication")
        if not user.is_superuser and user.role not in roles:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Insufficient role")
        return user
    return Depends(dependency)


def require_premium():
    def dependency(user=Depends(get_current_user), db: Session = Depends(get_db)):
        expire_at = getattr(user, "subscription_expire_at", None)
        entitlement_status = getattr(user, "subscription_status", "free") or "free"
        if entitlement_status in {"trial", "premium"} and expire_at is not None:
            comparable = expire_at if expire_at.tzinfo else expire_at.replace(tzinfo=timezone.utc)
            if comparable <= datetime.now(timezone.utc):
                user.subscription_status = "free"
                user.subscription_expire_at = None
                db.add(user)
                db.commit()
                entitlement_status = "free"
        if entitlement_status not in {"trial", "premium"}:
            raise HTTPException(
                status_code=status.HTTP_402_PAYMENT_REQUIRED,
                detail="Premium required. Subscribe to continue.",
            )
        return user

    return Depends(dependency)


def _free_week(now: datetime) -> tuple[datetime, datetime]:
    """Start and end of the week of free uses: Monday to Monday at midnight in Zurich, as in the trainer."""
    zone = ZoneInfo("Europe/Zurich")
    today = now.astimezone(zone).date()
    monday = today - timedelta(days=today.weekday())
    return datetime.combine(monday, time.min, zone), datetime.combine(monday + timedelta(days=7), time.min, zone)


def refund_free_use(db: Session, user_id: str, feature: str) -> None:
    """Give back one counted use. The caller makes sure that this request was counted.

    Same row lock as the counter and a relative update, so parallel requests cannot overwrite each other.
    updated_at stays: it says in which week the uses were counted, and a refund counts nothing.
    """
    db.query(User.id).filter(User.id == user_id).with_for_update().first()
    db.query(PremiumUsage).filter(
        PremiumUsage.user_id == user_id, PremiumUsage.feature == feature, PremiumUsage.free_uses > 0
    ).update({
        PremiumUsage.free_uses: PremiumUsage.free_uses - 1,
        PremiumUsage.updated_at: PremiumUsage.updated_at,
    })
    db.commit()


def require_premium_or_free_uses(feature: str, free_limit: int, *, weekly: bool = False):
    """Server-authoritative quota for costly Plus endpoints: `free_limit` uses in all, or per week if `weekly`."""
    def dependency(user=Depends(get_current_user), db: Session = Depends(get_db)):
        locked_user = db.query(User).filter(User.id == user.id).with_for_update().one()
        expire_at = locked_user.subscription_expire_at
        if expire_at is not None and expire_at.tzinfo is None:
            expire_at = expire_at.replace(tzinfo=timezone.utc)
        premium = locked_user.subscription_status in {"trial", "premium"} and (
            expire_at is None or expire_at > datetime.now(timezone.utc)
        )
        if premium:
            # The answer of the AI takes up to a minute. With the row still locked, everything else this person does
            # would wait for it.
            db.commit()
            yield locked_user
            return

        usage = (
            db.query(PremiumUsage)
            .filter(PremiumUsage.user_id == locked_user.id, PremiumUsage.feature == feature)
            .one_or_none()
        )
        if usage is None:
            usage = PremiumUsage(user_id=locked_user.id, feature=feature, free_uses=0)
        now = datetime.now(timezone.utc)
        refusal = {"code": "plus_required", "feature": feature, "free_limit": free_limit}
        if weekly:
            week_start, week_end = _free_week(now)
            refusal["resets_at"] = week_end.isoformat()
            counted_at = usage.updated_at  # None for a new row
            if counted_at is not None and counted_at.tzinfo is None:
                counted_at = counted_at.replace(tzinfo=timezone.utc)  # SQLite returns times without a zone
            if counted_at is not None and counted_at < week_start:
                usage.free_uses = 0
        if usage.free_uses >= free_limit:
            db.rollback()
            raise HTTPException(status_code=status.HTTP_402_PAYMENT_REQUIRED, detail=refusal)
        usage.free_uses += 1
        # Set by hand: from 1 use last week to 1 use this week the number is the same, and the ORM would save nothing.
        usage.updated_at = now
        db.add(usage)
        db.commit()
        try:
            yield locked_user
        except (RateLimitExceeded, RequestValidationError):
            # The rate limiter and the body validation run after this dependency. What they refuse never
            # reaches the endpoint, so the endpoint's own refund cannot have run.
            refund_free_use(db, locked_user.id, feature)
            raise

    return Depends(dependency)
