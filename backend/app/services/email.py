"""
Transactional email helper backed by Resend.

If Resend is not configured, emails degrade gracefully to stdout logging so
local development and tests keep working without a real email provider.
"""

from __future__ import annotations

import hashlib
import time
import uuid

import httpx
import sentry_sdk

from ..core.config import get_settings
from ..core.email_metrics import EMAIL_DELIVERY_ATTEMPTS, EMAIL_DELIVERY_OUTCOMES
from ..core.logging import get_logger
from . import email_design

RESEND_API_URL = "https://api.resend.com/emails"
MAX_DELIVERY_ATTEMPTS = 3
RETRY_DELAYS_SECONDS = (0.25, 0.75)
logger = get_logger(component="transactional_email")


class EmailDeliveryError(RuntimeError):
    """Transactional email could not be accepted by provider."""


def _from_address() -> str:
    settings = get_settings()
    from_email = settings.RESEND_FROM_EMAIL or settings.SMTP_FROM or settings.SMTP_USERNAME or "no-reply@sweezy.app"
    from_name = (settings.RESEND_FROM_NAME or "").strip()
    if from_name:
        return f"{from_name} <{from_email}>"
    return from_email


def _recipient_fingerprint(email: str) -> str:
    """Stable correlation key that does not expose the recipient address."""
    return hashlib.sha256(email.strip().lower().encode("utf-8")).hexdigest()[:12]


def _is_retryable(exc: Exception) -> bool:
    if isinstance(exc, (httpx.TimeoutException, httpx.NetworkError)):
        return True
    if isinstance(exc, httpx.HTTPStatusError):
        return exc.response.status_code == 429 or exc.response.status_code >= 500
    return False


def _send_email(
    to_email: str,
    *,
    subject: str,
    text_body: str,
    email_type: str,
    html_body: str | None = None,
    images: tuple[str, ...] = (),
) -> bool:
    """True when the provider accepted the message, False when it was skipped in development."""
    settings = get_settings()
    api_key = settings.RESEND_API_KEY
    recipient_id = _recipient_fingerprint(to_email)
    if not api_key or not settings.RESEND_FROM_EMAIL:
        if settings.APP_ENV.lower() == "production":
            EMAIL_DELIVERY_OUTCOMES.labels(email_type=email_type, outcome="configuration_error").inc()
            logger.error(
                "email_delivery_configuration_error",
                email_type=email_type,
                recipient_id=recipient_id,
            )
            configuration_error = EmailDeliveryError("Transactional email provider is not configured")
            sentry_sdk.capture_exception(configuration_error)
            from .incidents import record_incident

            record_incident(
                source="email",
                title="Transactional email configuration error",
                severity="critical",
                context={"email_type": email_type, "recipient_id": recipient_id},
                dedupe_key=f"configuration:{email_type}",
            )
            raise configuration_error
        logger.info("email_delivery_skipped_in_development", email_type=email_type, recipient_id=recipient_id)
        return False

    payload: dict[str, object] = {
        "from": _from_address(),
        "to": [to_email],
        "subject": subject,
        "text": text_body,
    }
    if html_body:
        payload["html"] = html_body
    if images:
        payload["attachments"] = email_design.attachments(images)

    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
        # Retries after a lost response must not create duplicate code emails.
        "Idempotency-Key": f"sweezy-{email_type}-{uuid.uuid4()}",
    }
    last_error: Exception | None = None
    with httpx.Client(timeout=10) as client:
        for attempt in range(1, MAX_DELIVERY_ATTEMPTS + 1):
            EMAIL_DELIVERY_ATTEMPTS.labels(email_type=email_type).inc()
            try:
                response = client.post(RESEND_API_URL, headers=headers, json=payload)
                response.raise_for_status()
                provider_message_id = response.json().get("id") if response.content else None
                EMAIL_DELIVERY_OUTCOMES.labels(email_type=email_type, outcome="accepted").inc()
                logger.info(
                    "email_delivery_accepted",
                    email_type=email_type,
                    recipient_id=recipient_id,
                    attempt=attempt,
                    provider_message_id=provider_message_id,
                )
                return True
            except (httpx.HTTPError, ValueError) as exc:
                last_error = exc
                retryable = _is_retryable(exc)
                status_code = exc.response.status_code if isinstance(exc, httpx.HTTPStatusError) else None
                if retryable and attempt < MAX_DELIVERY_ATTEMPTS:
                    logger.warning(
                        "email_delivery_retry",
                        email_type=email_type,
                        recipient_id=recipient_id,
                        attempt=attempt,
                        status_code=status_code,
                    )
                    time.sleep(RETRY_DELAYS_SECONDS[attempt - 1])
                    continue
                break

    EMAIL_DELIVERY_OUTCOMES.labels(email_type=email_type, outcome="failed").inc()
    delivery_error = EmailDeliveryError("Transactional email provider rejected the request")
    logger.error(
        "email_delivery_failed",
        email_type=email_type,
        recipient_id=recipient_id,
        attempts=attempt,
        retryable=_is_retryable(last_error) if last_error else False,
        status_code=(
            last_error.response.status_code
            if isinstance(last_error, httpx.HTTPStatusError)
            else None
        ),
        error_type=type(last_error).__name__ if last_error else None,
    )
    sentry_sdk.capture_exception(delivery_error)
    from .incidents import record_incident

    record_incident(
        source="email",
        title="Transactional email delivery failed",
        severity="error",
        message=type(last_error).__name__ if last_error else None,
        context={"email_type": email_type, "recipient_id": recipient_id, "attempts": attempt},
        dedupe_key=f"delivery:{email_type}",
    )
    raise delivery_error from last_error


def _send_mail(to_email: str, mail: email_design.Mail, *, email_type: str) -> bool:
    return _send_email(
        to_email,
        subject=mail.subject,
        text_body=mail.text,
        html_body=mail.html,
        images=mail.images,
        email_type=email_type,
    )


def send_verification_code_email(to_email: str, code: str, expires_minutes: int, locale: str = "uk") -> None:
    # The code in the subject keeps every email its own thread in Gmail and shows the
    # code in the notification; with one fixed subject a resent code hid in the old thread.
    _send_mail(to_email, email_design.verification(code, expires_minutes, locale), email_type="verification")


def send_password_reset_code_email(to_email: str, code: str, expires_minutes: int, locale: str = "uk") -> None:
    _send_mail(to_email, email_design.password_reset(code, expires_minutes, locale), email_type="password_reset")


def send_new_application_email(to_email: str, job_title: str, locale: str) -> bool:
    """Only that there is an application. No name, no letter and no file leave Sweezy by e-mail."""
    return _send_mail(to_email, email_design.new_application(job_title, locale), email_type="job_application")
