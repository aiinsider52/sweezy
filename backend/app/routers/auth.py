from __future__ import annotations

from collections.abc import Callable
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Request, Response, status
from fastapi.security import OAuth2PasswordRequestForm
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.database import get_db
from ..core.rate_limit import limiter
from ..core.security import (
    token_is_revoked,
    create_access_token,
    create_oauth_link_token,
    create_refresh_token,
    decode_token,
    get_password_hash,
)
from ..dependencies import get_current_user
from ..models.chat import PushDevice
from ..models.user import User
from ..schemas import Token, TokenPair
from ..schemas.auth import (
    AppleOAuthRequest,
    AuthStatus,
    EmailCodeConfirm,
    EmailCodeRequest,
    GoogleOAuthRequest,
    PasswordResetConfirm,
    SocialAuthResponse,
    SocialLinkConfirmRequest,
)
from ..schemas.user import UserCreate, UserLogin, UserOut
from ..services import AuthService
from ..services.auth_email_codes import AuthEmailCodeService
from ..services import email as email_service
from ..services.email import send_password_reset_code_email, send_verification_code_email
from ..services.email_design import language as email_language
from ..services.oauth_id_tokens import OAuthIDTokenService, OAuthIdentityError, VerifiedOAuthIdentity
from ..services.users import UserService, seed_admin_user


router = APIRouter()
OTP_TTL_MINUTES = 15


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(..., min_length=10)


def _app_language(request: Request) -> str:
    return email_language(request.headers.get("X-App-Language"))


def _send_code(send: Callable[[str, str, int, str], None], email: str, code: str, locale: str) -> None:
    try:
        send(email, code, OTP_TTL_MINUTES, locale)
    except email_service.EmailDeliveryError:
        # Already logged and reported as an incident. The app offers to send the code again.
        pass


def _send_code_later(
    bg: BackgroundTasks, db: Session, send: Callable[[str, str, int, str], None], email: str, code: str, locale: str
) -> None:
    """The provider may need half a minute with its retries, the phone gives up after 15 seconds."""
    # Background work runs before the session of the request closes, and it needs no connection.
    db.commit()
    bg.add_task(_send_code, send, email, code, locale)


def _issue_token_pair(user: User) -> TokenPair:
    if user.safety_status == "banned":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail={"code": "ACCOUNT_BANNED", "message": "Account blocked"})
    suspended_until = user.safety_suspended_until
    if suspended_until is not None and suspended_until.tzinfo is None:
        suspended_until = suspended_until.replace(tzinfo=timezone.utc)
    if user.safety_status == "suspended" and suspended_until and suspended_until > datetime.now(timezone.utc):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail={"code": "ACCOUNT_SUSPENDED", "until": suspended_until.isoformat()})
    settings = get_settings()
    access_minutes = settings.ACCESS_TOKEN_EXPIRE_MINUTES
    access = create_access_token(
        subject=user.id,
        is_admin=user.is_superuser,
        role=getattr(user, "role", None),
        expires_delta=timedelta(minutes=access_minutes),
    )
    refresh = create_refresh_token(subject=user.id)
    return TokenPair(
        access_token=access,
        refresh_token=refresh,
        expires_in=access_minutes * 60,
        user_id=user.id,
        email=user.email,
    )


def _social_auth_response(user: User, *, name: str | None = None) -> SocialAuthResponse:
    tokens = _issue_token_pair(user)
    return SocialAuthResponse(
        status="authenticated",
        user_id=user.id,
        email=user.email,
        name=name,
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
        token_type=tokens.token_type,
        expires_in=tokens.expires_in,
    )


def _issue_oauth_link_token(*, provider: str, identity: VerifiedOAuthIdentity, name: str | None = None) -> str:
    return create_oauth_link_token(
        (identity.email or "").lower(),
        claims={
        "provider": provider,
        "provider_sub": identity.subject,
        "name": name,
        },
        expires_delta=timedelta(minutes=15),
    )


def _complete_oauth_sign_in(
    *,
    db: Session,
    provider: str,
    identity: VerifiedOAuthIdentity,
    requested_name: str | None = None,
) -> SocialAuthResponse:
    provider_user = UserService.get_by_provider(db, provider, identity.subject)
    resolved_name = (requested_name or identity.name or "").strip() or None
    if provider_user:
        if not provider_user.is_active:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Account is inactive")
        return _social_auth_response(provider_user, name=resolved_name)

    normalized_email = (identity.email or "").strip().lower()
    if not normalized_email:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="No verified email was provided by the sign-in provider",
        )

    existing_user = UserService.get_by_email(db, normalized_email)
    if existing_user:
        if not existing_user.is_active:
            raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Account is inactive")

        if existing_user.password_login_enabled:
            return SocialAuthResponse(
                status="link_required",
                email=normalized_email,
                provider=provider,
                name=resolved_name,
                message="Account already exists. Confirm your password to link this sign-in method.",
                link_token=_issue_oauth_link_token(provider=provider, identity=identity, name=resolved_name),
            )

        try:
            linked_user = UserService.link_provider(db, user=existing_user, provider=provider, provider_sub=identity.subject)
        except ValueError as exc:
            raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
        return _social_auth_response(linked_user, name=resolved_name)

    created_user = UserService.create_social(
        db,
        email=normalized_email,
        provider=provider,
        provider_sub=identity.subject,
        email_verified=identity.email_verified or True,
    )
    return _social_auth_response(created_user, name=resolved_name)


def _decode_oauth_link_token(link_token: str) -> dict:
    try:
        payload = decode_token(link_token, expected_type="oauth_link")
    except Exception as exc:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid link token") from exc

    if payload.get("type") != "oauth_link":
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid link token")
    if payload.get("provider") not in {"apple", "google"}:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid link token")
    if not payload.get("provider_sub") or not payload.get("sub"):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid link token")
    return payload


@router.post("/token", response_model=Token)
@limiter.limit("5/minute")
def login(
    request: Request,
    form_data: OAuth2PasswordRequestForm = Depends(),
    db: Session = Depends(get_db),
) -> Token:
    token = AuthService.authenticate_admin(db, form_data.username, form_data.password)
    if not token:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Incorrect username or password")
    return Token(access_token=token)


@router.post("/register", response_model=AuthStatus, status_code=status.HTTP_201_CREATED)
@limiter.limit("10/15minute")
def register(
    request: Request,
    user_in: UserCreate,
    bg: BackgroundTasks,
    db: Session = Depends(get_db),
) -> AuthStatus:
    existing_user = UserService.get_by_email(db, user_in.email)
    if existing_user:
        if existing_user.email_verified:
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Email already registered")
        # The account is not usable until its owner completes email verification.
        # Let the same owner restart registration with a corrected password while
        # preserving the same account and issuing a fresh verification code.
        existing_user.hashed_password = get_password_hash(user_in.password)
        existing_user.password_login_enabled = True
        db.add(existing_user)
        db.commit()
        code = AuthEmailCodeService.issue_code(
            db,
            user=existing_user,
            purpose=AuthEmailCodeService.VERIFY_EMAIL,
            ttl_minutes=OTP_TTL_MINUTES,
        )
        _send_code_later(bg, db, send_verification_code_email, existing_user.email, code, _app_language(request))
        return AuthStatus(status="verification_required", email=existing_user.email, message="Verification code sent")

    user = UserService.create(db, email=user_in.email, password=user_in.password, email_verified=False)
    code = AuthEmailCodeService.issue_code(
        db,
        user=user,
        purpose=AuthEmailCodeService.VERIFY_EMAIL,
        ttl_minutes=OTP_TTL_MINUTES,
    )
    _send_code_later(bg, db, send_verification_code_email, user.email, code, _app_language(request))
    return AuthStatus(status="verification_required", email=user.email, message="Verification code sent")


@router.post("/login", response_model=TokenPair)
@limiter.limit("10/minute")
def login_user(
    request: Request,
    payload: UserLogin,
    db: Session = Depends(get_db),
) -> TokenPair:
    user = UserService.authenticate(db, email=payload.email, password=payload.password)
    if not user:
        # Do not reveal whether the email exists, has password login enabled,
        # or belongs to an inactive account. The code is stable for clients;
        # the message remains intentionally generic for every 401 path.
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail={"code": "INVALID_CREDENTIALS", "message": "Invalid credentials"},
        )
    if not user.email_verified:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail={"code": "EMAIL_NOT_VERIFIED", "message": "Email not verified"},
        )
    return _issue_token_pair(user)


@router.post("/oauth/apple", response_model=SocialAuthResponse)
@limiter.limit("10/minute")
def oauth_apple_sign_in(
    request: Request,
    payload: AppleOAuthRequest,
    db: Session = Depends(get_db),
) -> SocialAuthResponse:
    try:
        identity = OAuthIDTokenService.verify_apple_id_token(payload.id_token, raw_nonce=payload.nonce)
    except OAuthIdentityError as exc:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=str(exc)) from exc

    return _complete_oauth_sign_in(
        db=db,
        provider="apple",
        identity=identity,
        requested_name=payload.full_name,
    )


@router.post("/oauth/google", response_model=SocialAuthResponse)
@limiter.limit("10/minute")
def oauth_google_sign_in(
    request: Request,
    payload: GoogleOAuthRequest,
    db: Session = Depends(get_db),
) -> SocialAuthResponse:
    try:
        identity = OAuthIDTokenService.verify_google_id_token(payload.id_token)
    except OAuthIdentityError as exc:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=str(exc)) from exc

    return _complete_oauth_sign_in(
        db=db,
        provider="google",
        identity=identity,
        requested_name=payload.full_name,
    )


@router.post("/oauth/link/confirm", response_model=SocialAuthResponse)
@limiter.limit("10/15minute")
def confirm_social_link(
    request: Request,
    payload: SocialLinkConfirmRequest,
    db: Session = Depends(get_db),
) -> SocialAuthResponse:
    link_payload = _decode_oauth_link_token(payload.link_token)
    token_email = str(link_payload.get("sub") or "").strip().lower()
    provider = str(link_payload.get("provider") or "").strip()
    provider_sub = str(link_payload.get("provider_sub") or "").strip()
    requested_name = str(link_payload.get("name") or "").strip() or None

    if payload.email.lower() != token_email:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Email does not match link request")

    user = UserService.authenticate(db, email=payload.email, password=payload.password)
    if not user:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid credentials")

    try:
        linked_user = UserService.link_provider(db, user=user, provider=provider, provider_sub=provider_sub)
    except ValueError as exc:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc

    return _social_auth_response(linked_user, name=requested_name)


@router.post("/refresh", response_model=TokenPair)
def refresh_access_token(payload: RefreshTokenRequest, db: Session = Depends(get_db)) -> TokenPair:
    try:
        token_data = decode_token(payload.refresh_token, expected_type="refresh")
    except Exception:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid refresh token")

    if token_data.get("type") != "refresh":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid refresh token")

    user_id = token_data.get("sub")
    if not user_id:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid refresh token")

    user = UserService.get_by_id(db, user_id)
    if not user or not user.is_active:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid user")
    if token_is_revoked(token_data, user.tokens_valid_after):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid refresh token")

    return _issue_token_pair(user)


@router.post("/verify-email/request", response_model=AuthStatus)
@limiter.limit("3/15minute")
def request_email_verification(
    request: Request,
    payload: EmailCodeRequest,
    bg: BackgroundTasks,
    db: Session = Depends(get_db),
) -> AuthStatus:
    user = UserService.get_by_email(db, payload.email)
    if not user or not user.is_active:
        return AuthStatus(status="ok")
    if user.email_verified:
        return AuthStatus(status="already_verified", email=user.email)

    code = AuthEmailCodeService.issue_code(
        db,
        user=user,
        purpose=AuthEmailCodeService.VERIFY_EMAIL,
        ttl_minutes=OTP_TTL_MINUTES,
    )
    _send_code_later(bg, db, send_verification_code_email, user.email, code, _app_language(request))
    return AuthStatus(status="verification_required", email=user.email, message="Verification code sent")


@router.post("/verify-email/confirm", response_model=TokenPair)
@limiter.limit("5/15minute")
def confirm_email_verification(
    request: Request,
    payload: EmailCodeConfirm,
    db: Session = Depends(get_db),
) -> TokenPair:
    result = AuthEmailCodeService.validate_code(
        db,
        email=payload.email,
        purpose=AuthEmailCodeService.VERIFY_EMAIL,
        code=payload.code,
    )
    if not result.ok or not result.user or not result.user.is_active:
        reason = result.reason or "INVALID_CODE"
        messages = {
            "CODE_NOT_FOUND": "Verification code was not found",
            "CODE_EXPIRED": "Verification code has expired",
            "TOO_MANY_ATTEMPTS": "Too many verification attempts",
            "INVALID_CODE": "Verification code is invalid",
            "INVALID_USER": "Verification code is invalid",
        }
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": reason,
                "message": messages.get(reason, "Verification code is invalid or expired"),
            },
        )

    if not result.user.email_verified:
        result.user.email_verified = True
        result.user.email_verified_at = datetime.now(timezone.utc)
        db.add(result.user)
        db.commit()
        db.refresh(result.user)
    return _issue_token_pair(result.user)


@router.post("/password/forgot", response_model=AuthStatus)
@limiter.limit("5/minute")
def forgot_password(
    request: Request,
    payload: EmailCodeRequest,
    bg: BackgroundTasks,
    db: Session = Depends(get_db),
) -> AuthStatus:
    """
    Issue a short-lived password reset code and send it via email.

    For security reasons, this endpoint always returns a generic success
    response even if the email does not exist, so that attackers cannot
    enumerate accounts.
    """
    user = UserService.get_by_email(db, payload.email)
    if not user or not user.is_active or not user.email_verified or not user.password_login_enabled:
        return AuthStatus(status="ok")

    code = AuthEmailCodeService.issue_code(
        db,
        user=user,
        purpose=AuthEmailCodeService.RESET_PASSWORD,
        ttl_minutes=OTP_TTL_MINUTES,
    )
    _send_code_later(bg, db, send_password_reset_code_email, user.email, code, _app_language(request))
    return AuthStatus(status="ok")


@router.post("/password/reset", response_model=AuthStatus)
@limiter.limit("5/15minute")
def reset_password(
    request: Request,
    payload: PasswordResetConfirm,
    db: Session = Depends(get_db),
) -> AuthStatus:
    """
    Validate a password reset code and set a new password.
    """
    result = AuthEmailCodeService.validate_code(
        db,
        email=payload.email,
        purpose=AuthEmailCodeService.RESET_PASSWORD,
        code=payload.code,
    )
    if not result.ok or not result.user or not result.user.is_active:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid or expired code")

    user = result.user
    user.hashed_password = get_password_hash(payload.password)
    # Sign out every existing session: whoever knew the old password loses access now.
    user.tokens_valid_after = datetime.now(timezone.utc)
    # Those phones can no longer say themselves that they are signed out: without this they keep showing the messages
    # of this account, and nobody else who signs in there gets any. Signing in again switches a phone back on.
    db.query(PushDevice).filter(PushDevice.user_id == user.id, PushDevice.enabled.is_(True)).update(
        {"enabled": False, "revoked_at": user.tokens_valid_after}, synchronize_session=False
    )
    db.add(user)
    db.commit()
    return AuthStatus(status="ok")


@router.post("/seed-admin")
@limiter.limit("3/hour")
def seed_admin(request: Request, db: Session = Depends(get_db)) -> dict:
    settings = get_settings()
    secret = request.headers.get("x-setup-secret")
    if settings.APP_ENV.lower() == "production" and not settings.SETUP_SECRET:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Not found")
    if not settings.SETUP_SECRET or not secret or not __import__("hmac").compare_digest(secret, settings.SETUP_SECRET):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Forbidden")
    seed_admin_user(db)
    return {"status": "ok"}


@router.delete("/me", status_code=status.HTTP_204_NO_CONTENT)
def delete_my_account(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """
    Permanently delete the current user's account (App Store account deletion compliance).
    """
    UserService.delete_account(db, user=current_user)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/me", response_model=UserOut)
def get_my_account(current_user: User = Depends(get_current_user)) -> User:
    return current_user


@router.get("/me/export")
@limiter.limit("3/hour")
def export_my_data(
    request: Request,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Everything stored about the signed-in person, as JSON (GDPR / revDSG right of access)."""
    return UserService.export_data(db, user=current_user)
