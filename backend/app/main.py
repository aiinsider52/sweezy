from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import contextlib
import subprocess
from pathlib import Path
import os
import time as _time
import sys

import time
import uuid
from fastapi import FastAPI, HTTPException, Request
from starlette.middleware.base import BaseHTTPMiddleware
from fastapi.middleware.cors import CORSMiddleware

from .core.config import get_settings
from .core.rate_limit import limiter
from .core.logging import configure_logging, get_logger
from .core.sentry import init_sentry
from .routers.auth import router as auth_router
from .routers.guides import router as guides_router
from .routers.checklists import router as checklists_router
from .routers.templates import router as templates_router
from .routers.analytics import router as analytics_router
from .routers.appointments import router as appointments_router
from .routers.remote_config import router as remote_config_router
from .routers.media import public_router as media_public_router
from .routers.media import router as media_router
from .routers.news import router as news_router
from .routers.admin import router as admin_router
from .routers.admin_analytics import router as admin_analytics_router
from .routers.ai import router as ai_router
from .routers.career_ai import router as career_ai_router
from .routers.jobs import admin_router as jobs_admin_router
from .routers.jobs import router as jobs_router
from .routers.live import router as live_router
from .routers.translations import router as translations_router
from .routers.subscriptions import router as subscriptions_router
from .routers.telemetry import router as telemetry_router
from .routers.trainer import router as trainer_router
from .routers.legal import router as legal_router
from .routers.country_context import router as country_context_router
from .routers.marketplace import router as marketplace_router
from .routers.marketplace import admin_router as marketplace_admin_router
from .routers.events import router as events_router
from .routers.events import admin_router as events_admin_router
from .routers.moments import router as moments_router
from .routers.moments import admin_router as moments_admin_router
from .routers.experts import router as experts_router
from .routers.experts import admin_router as experts_admin_router
from .routers.chat import router as chat_router
from .routers.chat import admin_router as chat_admin_router
from .routers.chat import devices_router
from .routers.chat_media import router as chat_media_router
from .routers.chat_media import admin_router as chat_media_admin_router
from .routers.discovery import router as discovery_router
from .routers.discovery import admin_router as discovery_admin_router
from .routers.place_suggestions import router as place_suggestions_router
from .routers.notifications import router as notifications_router
from .routers.place_suggestions import admin_router as place_suggestions_admin_router
from .routers.incidents import router as incidents_router
from .routers.network import router as network_router
from .routers.social import router as social_router
from .routers.moderation import admin_router as moderation_admin_router, router as moderation_router
from .routers.business_discovery import (
    admin_router as business_discovery_admin_router,
    owner_router as business_owner_router,
    public_router as business_discovery_router,
)
from .routers.business import (
    admin_router as business_admin_router,
    public_router as business_public_router,
    router as business_router,
)

from slowapi import _rate_limit_exceeded_handler
from slowapi.errors import RateLimitExceeded
from slowapi.middleware import SlowAPIMiddleware

from prometheus_fastapi_instrumentator import Instrumentator


configure_logging()
settings = get_settings()
try:
    settings.assert_valid()
except Exception:
    # Fail fast on invalid configuration
    raise


async def _background_tick() -> None:
    from .services import content_import
    from .services.analytics_retention import remove_old_analytics

    interval = int(os.getenv("FEED_IMPORT_INTERVAL_SEC", "900"))
    brave_interval = int(os.getenv("BRAVE_REFRESH_INTERVAL_SEC", str(settings.BRAVE_REFRESH_INTERVAL_SEC)))
    last_run = 0.0
    last_brave_run = 0.0
    last_cleanup = 0.0
    while True:
        await asyncio.sleep(60)
        now = _time.monotonic()
        try:
            if now - last_run >= interval:
                last_run = now
                await asyncio.to_thread(content_import.import_feeds)
            if settings.BRAVE_API_KEY and now - last_brave_run >= brave_interval:
                last_brave_run = now
                await asyncio.to_thread(content_import.import_searches)
            if now - last_cleanup >= 24 * 60 * 60:
                last_cleanup = now
                await asyncio.to_thread(remove_old_analytics)
        except Exception as exc:
            log.error("background_tick_failed", error=str(exc))


@asynccontextmanager
async def lifespan(app: FastAPI):
    init_sentry()

    # NOTE: When `lifespan` is provided, FastAPI does not run `@app.on_event("startup")`
    # handlers. Therefore, all production-critical startup work must happen here.
    migrations_ok = await asyncio.to_thread(_run_migrations)
    if not migrations_ok:
        # Fail fast: running with an unmigrated DB will cause random 500s in production.
        raise RuntimeError("Database migrations failed (see logs for details)")

    from .services.business_launch import settings_problems
    for problem in settings_problems():
        log.error("business_offer_setting_invalid", problem=problem)

    # Seed default admin + optional demo user (idempotent)
    from .core.database import SessionLocal
    from .services.users import seed_admin_user
    try:
        # Optional: may not exist in older builds; never crash startup because of demo seeding.
        from .services.users import seed_demo_user  # type: ignore
    except ImportError:
        seed_demo_user = None  # type: ignore

    def _seed_admin() -> None:
        with SessionLocal() as db:
            seed_admin_user(db)

    try:
        await asyncio.to_thread(_seed_admin)
    except Exception as exc:
        # Seeding is helpful but not critical for serving requests; log and continue.
        log.warning("seed_admin_failed", error=str(exc))

    def _seed_demo() -> None:
        with SessionLocal() as db:
            if seed_demo_user is not None:
                seed_demo_user(db)

    try:
        await asyncio.to_thread(_seed_demo)
    except Exception as exc:
        # Demo seeding is optional; log and continue.
        log.warning("seed_demo_failed", error=str(exc))

    def _seed_moments() -> int:
        from .services.moments_seed import seed_swiss_moments

        with SessionLocal() as db:
            return seed_swiss_moments(db)

    try:
        inserted = await asyncio.to_thread(_seed_moments)
        if inserted:
            log.info("seed_moments_ok", inserted=inserted)
    except Exception as exc:
        log.warning("seed_moments_failed", error=str(exc))

    def _seed_content() -> dict:
        from .services.content_seed import seed_core_content

        with SessionLocal() as db:
            return seed_core_content(db)

    try:
        seeded = await asyncio.to_thread(_seed_content)
        if any(seeded.values()):
            log.info("seed_content_ok", **seeded)
    except Exception as exc:
        log.warning("seed_content_failed", error=str(exc))

    def _seed_public_events() -> int:
        from .services.events_seed import seed_public_events

        with SessionLocal() as db:
            return seed_public_events(db)

    try:
        added = await asyncio.to_thread(_seed_public_events)
        if added:
            log.info("seed_public_events_ok", changed=added)
    except Exception as exc:
        log.warning("seed_public_events_failed", error=str(exc))

    def _repair_listing_authors() -> dict:
        from .services.marketplace_author_repair import repair_orphan_listing_authors

        with SessionLocal() as db:
            return repair_orphan_listing_authors(db)

    try:
        repaired = await asyncio.to_thread(_repair_listing_authors)
        if repaired.get("repaired"):
            log.info("repair_listing_authors_ok", **repaired)
    except Exception as exc:
        log.warning("repair_listing_authors_failed", error=str(exc))

    from .services import chat_media_photo
    from .services.chat_media import chat_media_worker
    from .services.chat_realtime import chat_realtime
    from .services.push_notifications import notification_worker
    from .services.jobs_aggregator import jobs_sync_worker
    from .services.content_import import stopping as import_stopping

    import_stopping.clear()

    def _open_missing_cases() -> None:
        from .services.moderation import backfill_legacy_cases

        try:
            with SessionLocal() as db:
                opened = backfill_legacy_cases(db)
            if opened:
                log.info("moderation_cases_opened", opened=opened)
        except Exception as exc:
            log.warning("moderation_backfill_failed", error=str(exc))

    chat_media_photo.protect_memory()
    if settings.CHAT_ENABLED:
        await chat_realtime.start()
    cases_task = asyncio.create_task(asyncio.to_thread(_open_missing_cases))
    task = asyncio.create_task(_background_tick())
    jobs_task = asyncio.create_task(jobs_sync_worker())
    push_task = (
        asyncio.create_task(notification_worker())
        if settings.CHAT_ENABLED and settings.PUSH_NOTIFICATIONS_ENABLED
        else None
    )
    # The self-test runs even while media is switched off, so that the log answers before the switch is used.
    media_tasks = (
        [asyncio.create_task(asyncio.to_thread(chat_media_photo.self_test)), asyncio.create_task(chat_media_worker())]
        if settings.CHAT_ENABLED
        else []
    )
    try:
        yield
    finally:
        import_stopping.set()
        cases_task.cancel()
        task.cancel()
        jobs_task.cancel()
        if push_task:
            push_task.cancel()
        for media_task in media_tasks:
            media_task.cancel()
        # Suppress task cancellation on shutdown to avoid noisy tracebacks
        with contextlib.suppress(asyncio.CancelledError):
            await task
        with contextlib.suppress(asyncio.CancelledError):
            await jobs_task
        if push_task:
            with contextlib.suppress(asyncio.CancelledError):
                await push_task
        for media_task in media_tasks:
            with contextlib.suppress(asyncio.CancelledError):
                await media_task
        if settings.CHAT_ENABLED:
            await chat_realtime.stop()


app = FastAPI(
    title=settings.APP_NAME,
    version=settings.APP_VERSION,
    lifespan=lifespan,
    docs_url=None if settings.APP_ENV.lower() == "production" else "/docs",
    redoc_url=None if settings.APP_ENV.lower() == "production" else "/redoc",
    openapi_url=None if settings.APP_ENV.lower() == "production" else "/openapi.json",
)

# Attach global limiter to app state so slowapi decorators can access it
app.state.limiter = limiter

log = get_logger(module="main")

# Prometheus metrics instrumentator
instrumentator = Instrumentator(
    should_group_status_codes=True,
    should_ignore_untemplated=True,
    excluded_handlers={"/health", "/ready", "/metrics"},
)

# CORS (lock in production)
allowed_origins = list(getattr(settings, "parsed_cors_origins", lambda: settings.CORS_ORIGINS)())
if settings.APP_ENV.lower() == "production" and (not allowed_origins or "*" in allowed_origins):
    allowed_origins = []  # locked — must be provided explicitly by env

app.add_middleware(
    CORSMiddleware,
    allow_origins=allowed_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class RequestIDMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next):
        request_id = str(uuid.uuid4())
        start = time.perf_counter()
        response = None
        # Attach request identifier to structlog context
        import structlog

        structlog.contextvars.bind_contextvars(
            request_id=request_id,
            path=request.url.path,
            method=request.method,
        )
        try:
            response = await call_next(request)
            return response
        except Exception as exc:
            from .services.incidents import report_incident

            report_incident(
                source="http",
                title="Unhandled server exception",
                severity="critical",
                message=type(exc).__name__,
                context={"method": request.method, "path": request.url.path, "request_id": request_id},
                dedupe_key=f"{request.method}:{request.url.path}:{type(exc).__name__}",
            )
            raise
        finally:
            duration_ms = int((time.perf_counter() - start) * 1000)
            status_code = getattr(response, "status_code", 500) if response is not None else 500
            client_host = request.client.host if request.client else None

            # Enrich response with headers so clients can correlate logs
            if response is not None and hasattr(response, "headers"):
                response.headers["X-Request-ID"] = request_id
                response.headers["X-Response-Time"] = str(duration_ms)

            # Structured access log
            log.info(
                "http_request",
                request_id=request_id,
                method=request.method,
                path=str(request.url.path),
                query_keys=sorted(request.query_params.keys()),
                status_code=status_code,
                duration_ms=duration_ms,
                client_ip=client_host,
            )
            if response is not None and status_code >= 500:
                from .services.incidents import report_incident

                report_incident(
                    source="http",
                    title=f"HTTP {status_code} response",
                    severity="error",
                    context={"method": request.method, "path": request.url.path, "request_id": request_id},
                    dedupe_key=f"{request.method}:{request.url.path}:{status_code}",
                )

            # Clear contextvars for this request
            structlog.contextvars.clear_contextvars()


app.add_middleware(RequestIDMiddleware)


AI_BODY_LIMIT_BYTES = 256 * 1024


class AIBodyLimitMiddleware(BaseHTTPMiddleware):
    """AI endpoints take text, never files: refuse oversized bodies before they are parsed or
    forwarded to OpenAI. Uploads go through /media and keep their own limits."""

    async def dispatch(self, request: Request, call_next):
        if f"{API_PREFIX}/ai/" in request.url.path:
            length = request.headers.get("content-length")
            if length and length.isdigit() and int(length) > AI_BODY_LIMIT_BYTES:
                from fastapi.responses import JSONResponse

                return JSONResponse(status_code=413, content={"detail": {"code": "payload_too_large"}})
        return await call_next(request)


app.add_middleware(AIBodyLimitMiddleware)

# Rate limiting middleware & handler (slowapi)
app.add_exception_handler(RateLimitExceeded, _rate_limit_exceeded_handler)
app.add_middleware(SlowAPIMiddleware)

# Prometheus metrics must be registered BEFORE startup (instrumentator adds middleware).
if settings.APP_ENV.lower() not in {"test", "production"}:
    try:
        instrumentator.instrument(app).expose(app, endpoint="/metrics", include_in_schema=False)
        log.info("metrics_enabled", endpoint="/metrics")
    except Exception as exc:
        # Metrics are helpful but non‑critical; log and continue
        log.warning("metrics_init_failed", error=str(exc))


def _run_migrations() -> bool:
    """
    Apply Alembic migrations.

    Important:
    - We must NOT rely on the `alembic` shell entrypoint being on PATH in hosted envs.
    - In production, we want to fail fast if migrations cannot be applied.
    """
    backend_root = Path(__file__).resolve().parents[1]
    repository_root = backend_root.parent
    alembic_dir = backend_root / "alembic"
    alembic_config = backend_root / "alembic.ini"
    if not alembic_dir.exists() or not alembic_config.exists():
        log.warning("alembic_missing", path=str(alembic_dir))
        return False

    cmd = [sys.executable, "-m", "alembic", "-c", str(alembic_config), "upgrade", "head"]
    try:
        subprocess.run(
            cmd,
            check=True,
            capture_output=True,
            text=True,
            timeout=120,
            cwd=repository_root,
        )
        log.info("alembic_ok")
        return True
    except subprocess.TimeoutExpired:
        log.error("alembic_timeout", timeout_sec=120)
        return False
    except subprocess.CalledProcessError as exc:
        log.error(
            "alembic_failed",
            returncode=exc.returncode,
            stdout=(exc.stdout or "")[-4000:],
            stderr=(exc.stderr or "")[-4000:],
        )
        return False


@app.get("/health", operation_id="health")
def health() -> dict:
    # Liveness
    return {"status": "ok"}


@app.head("/health", include_in_schema=False)
def health_head() -> None:
    return None


@app.get("/ready", operation_id="ready")
def ready() -> dict:
    from .core.readiness import run_readiness_checks

    try:
        run_readiness_checks()
        return {"status": "ready"}
    except Exception as exc:
        log.warning("readiness_failed", error=str(exc))
        from .services.incidents import record_incident

        record_incident(
            source="readiness",
            title="Readiness check failed",
            severity="critical",
            message=type(exc).__name__,
            dedupe_key=type(exc).__name__,
        )
        raise HTTPException(status_code=503, detail="not ready") from exc


@app.head("/ready", include_in_schema=False)
def ready_head() -> None:
    ready()
    return None


# Routers (versioned)
API_PREFIX = "/api/v1"
app.include_router(auth_router, prefix=f"{API_PREFIX}/auth", tags=["auth"])
app.include_router(country_context_router, prefix=f"{API_PREFIX}/country-context", tags=["country-context"])
app.include_router(guides_router, prefix=f"{API_PREFIX}/guides", tags=["guides"])
app.include_router(checklists_router, prefix=f"{API_PREFIX}/checklists", tags=["checklists"])
app.include_router(templates_router, prefix=f"{API_PREFIX}/templates", tags=["templates"])
app.include_router(appointments_router, prefix=f"{API_PREFIX}/appointments", tags=["appointments"])
app.include_router(remote_config_router, prefix=f"{API_PREFIX}/remote-config", tags=["remote-config"])
app.include_router(admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin"])
app.include_router(admin_analytics_router, prefix=f"{API_PREFIX}/admin/analytics", tags=["admin-analytics"])
app.include_router(incidents_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "incidents"])
app.include_router(media_router, prefix=f"{API_PREFIX}/media", tags=["media"])
app.include_router(news_router, prefix=f"{API_PREFIX}/news", tags=["news"])
app.include_router(ai_router, prefix=f"{API_PREFIX}/ai", tags=["ai"])
app.include_router(career_ai_router, prefix=f"{API_PREFIX}/ai", tags=["ai", "career"])
app.include_router(trainer_router, prefix=f"{API_PREFIX}/ai/trainer", tags=["ai", "trainer"])
app.include_router(jobs_router, prefix=f"{API_PREFIX}/jobs", tags=["jobs"])
app.include_router(jobs_admin_router, prefix=f"{API_PREFIX}/admin/jobs", tags=["admin-jobs"])
app.include_router(live_router, prefix=f"{API_PREFIX}/live", tags=["live"])
app.include_router(translations_router, prefix=f"{API_PREFIX}/translations", tags=["translations"])
app.include_router(subscriptions_router, prefix=f"{API_PREFIX}/subscriptions", tags=["subscriptions"])
app.include_router(analytics_router, prefix=f"{API_PREFIX}/analytics", tags=["analytics"])
app.include_router(telemetry_router, prefix=f"{API_PREFIX}/telemetry", tags=["telemetry"])
app.include_router(marketplace_router, prefix=f"{API_PREFIX}/marketplace", tags=["marketplace"])
app.include_router(marketplace_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "marketplace"])
app.include_router(events_router, prefix=f"{API_PREFIX}/events", tags=["events"])
app.include_router(events_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "events"])
app.include_router(moments_router, prefix=f"{API_PREFIX}/moments", tags=["moments"])
app.include_router(moments_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "moments"])
app.include_router(experts_router, prefix=f"{API_PREFIX}/experts", tags=["experts"])
app.include_router(experts_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "experts"])
app.include_router(chat_router, prefix=f"{API_PREFIX}/chat", tags=["chat"])
app.include_router(chat_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "chat"])
app.include_router(chat_media_router, prefix=f"{API_PREFIX}/chat", tags=["chat"])
app.include_router(chat_media_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "chat"])
app.include_router(devices_router, prefix=f"{API_PREFIX}/devices", tags=["devices"])
app.include_router(notifications_router, prefix=f"{API_PREFIX}/notifications", tags=["notifications"])
app.include_router(discovery_router, prefix=f"{API_PREFIX}/discovery", tags=["discovery"])
app.include_router(discovery_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "discovery"])
app.include_router(place_suggestions_router, prefix=f"{API_PREFIX}/places", tags=["places"])
app.include_router(place_suggestions_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "places"])
app.include_router(network_router, prefix=f"{API_PREFIX}/network", tags=["network"])
app.include_router(social_router, prefix=f"{API_PREFIX}/friends", tags=["friends"])
app.include_router(moderation_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "reports-safety"])
app.include_router(moderation_router, prefix=f"{API_PREFIX}", tags=["moderation"])
app.include_router(business_router, prefix=f"{API_PREFIX}/business", tags=["business"])
app.include_router(business_owner_router, prefix=f"{API_PREFIX}/business", tags=["business"])
# Static discovery paths (/directory, /offers, ...) must be registered before the /{user_id} catch-all.
app.include_router(business_discovery_router, prefix=f"{API_PREFIX}/businesses", tags=["business", "public"])
app.include_router(business_public_router, prefix=f"{API_PREFIX}/businesses", tags=["business", "public"])
app.include_router(business_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "business"])
app.include_router(business_discovery_admin_router, prefix=f"{API_PREFIX}/admin", tags=["admin", "business"])
app.include_router(media_public_router)

# Public pages (App Store / legal)
app.include_router(legal_router, tags=["legal"])
