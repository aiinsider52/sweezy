from __future__ import annotations

from functools import lru_cache
from pathlib import Path

from alembic.config import Config
from alembic.migration import MigrationContext
from alembic.script import ScriptDirectory
from sqlalchemy import text

from .config import get_settings
from .database import engine


BACKEND_ROOT = Path(__file__).resolve().parents[2]
ALEMBIC_CONFIG = BACKEND_ROOT / "alembic.ini"
ALEMBIC_SCRIPTS = BACKEND_ROOT / "alembic"


@lru_cache(maxsize=1)
def _revisions() -> tuple[frozenset[str], frozenset[str]]:
    """The newest migrations of this code and all it knows. Files do not change while the server runs."""
    config = Config(str(ALEMBIC_CONFIG))
    config.set_main_option("script_location", str(ALEMBIC_SCRIPTS))
    scripts = ScriptDirectory.from_config(config)
    return frozenset(scripts.get_heads()), frozenset(item.revision for item in scripts.walk_revisions())


def database_readiness() -> str:
    expected_heads, known = _revisions()
    with engine.connect() as connection:
        connection.execute(text("SELECT 1"))
        current_heads = frozenset(MigrationContext.configure(connection).get_current_heads())

    # A migration this code has never heard of means that the next version is being deployed right now.
    # The old server has to go on answering until the new one takes over.
    if current_heads != expected_heads and not current_heads - known:
        raise RuntimeError(
            f"Database migration mismatch: current={sorted(current_heads)} expected={sorted(expected_heads)}"
        )
    return ",".join(sorted(current_heads))


def redis_readiness() -> str:
    """Never an error: without Redis the chat works on this server alone, and everything else does not need it."""
    settings = get_settings()
    if not settings.CHAT_ENABLED:
        return "disabled"
    from ..services.chat_realtime import chat_realtime

    return "ok" if chat_realtime.connected else "degraded"


def run_readiness_checks() -> dict[str, str]:
    settings = get_settings()
    return {
        "database": "ok",
        "migrations": database_readiness(),
        "redis": redis_readiness(),
        "apns": "configured" if settings.PUSH_NOTIFICATIONS_ENABLED else "disabled",
        "fcm": "configured" if settings.PUSH_NOTIFICATIONS_ENABLED and settings.FCM_SERVICE_ACCOUNT_JSON else "disabled",
        "email": "configured" if settings.RESEND_API_KEY and settings.RESEND_FROM_EMAIL else "disabled",
    }
