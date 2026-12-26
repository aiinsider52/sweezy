"""
Transactional email helper backed by Resend.

If Resend is not configured, emails degrade gracefully to stdout logging so
local development and tests keep working without a real email provider.
"""

from __future__ import annotations

import hashlib
import html
import time
import uuid

import httpx
import sentry_sdk

from ..core.config import get_settings
from ..core.email_metrics import EMAIL_DELIVERY_ATTEMPTS, EMAIL_DELIVERY_OUTCOMES
from ..core.logging import get_logger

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


def _code_email_html(*, heading: str, intro: str, code: str, expires_minutes: int, footer: str) -> str:
    escaped_heading = html.escape(heading)
    escaped_intro = html.escape(intro)
    escaped_code = html.escape(code)
    escaped_footer = html.escape(footer)
    return (
        "<div style=\"font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;"
        "background:#f6f7f9;padding:32px;color:#111827;\">"
        "<div style=\"max-width:520px;margin:0 auto;background:#ffffff;border-radius:18px;"
        "padding:32px;border:1px solid #e5e7eb;\">"
        f"<h1 style=\"margin:0 0 12px;font-size:24px;\">{escaped_heading}</h1>"
        f"<p style=\"margin:0 0 20px;font-size:15px;line-height:1.6;\">{escaped_intro}</p>"
        "<div style=\"margin:24px 0;padding:18px;border-radius:16px;background:#f0fdf4;"
        "border:1px solid #bbf7d0;text-align:center;\">"
        f"<div style=\"font-size:32px;font-weight:700;letter-spacing:8px;\">{escaped_code}</div>"
        "</div>"
        f"<p style=\"margin:0 0 16px;font-size:14px;color:#4b5563;\">Код дійсний {expires_minutes} хвилин.</p>"
        f"<p style=\"margin:0;font-size:13px;color:#6b7280;line-height:1.6;\">{escaped_footer}</p>"
        "</div></div>"
    )


def send_verification_code_email(to_email: str, code: str, expires_minutes: int) -> None:
    # The code in the subject keeps every email its own thread in Gmail and shows the
    # code in the notification; with one fixed subject a resent code hid in the old thread.
    subject = f"{code} — код підтвердження Sweezy"
    text_body = (
        "Вітаємо в Sweezy.\n\n"
        "Введіть цей код у додатку, щоб підтвердити електронну пошту:\n"
        f"{code}\n\n"
        f"Код дійсний {expires_minutes} хвилин.\n\n"
        "Якщо ви не створювали акаунт у Sweezy, просто проігноруйте цей лист.\n"
    )
    html_body = _code_email_html(
        heading="Підтвердьте вашу пошту",
        intro="Введіть цей код у додатку Sweezy, щоб завершити реєстрацію.",
        code=code,
        expires_minutes=expires_minutes,
        footer="Якщо ви не створювали акаунт у Sweezy, просто проігноруйте цей лист.",
    )
    _send_email(
        to_email,
        subject=subject,
        text_body=text_body,
        html_body=html_body,
        email_type="verification",
    )


def send_password_reset_code_email(to_email: str, code: str, expires_minutes: int) -> None:
    subject = f"{code} — код для нового пароля Sweezy"
    text_body = (
        "Ви запросили відновлення пароля для акаунта Sweezy.\n\n"
        "Введіть цей код у додатку, щоб встановити новий пароль:\n"
        f"{code}\n\n"
        f"Код дійсний {expires_minutes} хвилин.\n\n"
        "Якщо ви не запитували зміну пароля, просто проігноруйте цей лист.\n"
    )
    html_body = _code_email_html(
        heading="Код для відновлення пароля",
        intro="Введіть цей код у додатку Sweezy, щоб встановити новий пароль.",
        code=code,
        expires_minutes=expires_minutes,
        footer="Якщо ви не запитували зміну пароля, просто проігноруйте цей лист.",
    )
    _send_email(
        to_email,
        subject=subject,
        text_body=text_body,
        html_body=html_body,
        email_type="password_reset",
    )


_NEW_APPLICATION = {
    "uk": (
        "Нова заявка на «{}»",
        "Відкрий Sweezy, розділ «Робота», «Для роботодавців». CV і лист чекають там.",
    ),
    "en": (
        'New application for "{}"',
        'Open Sweezy, "Jobs", "For employers". The CV and letter are waiting there.',
    ),
    "de": (
        "Neue Bewerbung für «{}»",
        "Öffne Sweezy, «Arbeit», «Für Firmen». CV und Brief liegen dort.",
    ),
}


def send_new_application_email(to_email: str, job_title: str, locale: str) -> bool:
    """Only that there is an application. No name, no letter and no file leave Sweezy by e-mail."""
    subject, text = _NEW_APPLICATION.get(locale, _NEW_APPLICATION["uk"])
    return _send_email(
        to_email,
        subject=subject.format(" ".join(job_title.split())[:120]),
        text_body=f"{text}\n",
        email_type="job_application",
    )
