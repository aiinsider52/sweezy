from __future__ import annotations

from typing import Any

import sentry_sdk

from .config import get_settings


def hide_provider_keys(event: Any, _hint: Any = None) -> Any:
    """Sentry records the address of every request, and Jooble's key is a part of it."""
    from ..services.job_sources.base import hide_keys

    if isinstance(event, str):
        return hide_keys(event)
    if isinstance(event, dict):
        return {key: hide_provider_keys(value) for key, value in event.items()}
    if isinstance(event, (list, tuple)):
        return [hide_provider_keys(value) for value in event]
    return event


def init_sentry() -> None:
    settings = get_settings()
    if not settings.SENTRY_DSN:
        return
    sentry_sdk.init(
        dsn=settings.SENTRY_DSN,
        environment=settings.APP_ENV,
        release=settings.APP_VERSION,
        traces_sample_rate=settings.SENTRY_TRACES_SAMPLE_RATE,
        profiles_sample_rate=settings.SENTRY_PROFILES_SAMPLE_RATE,
        before_send=hide_provider_keys,
        before_send_transaction=hide_provider_keys,
        # Requests hold letters, CVs, interviews and chats. An error report needs none of that.
        send_default_pii=False,
        max_request_body_size="never",
        include_local_variables=False,
    )


