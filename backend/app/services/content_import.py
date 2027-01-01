"""The regular import of news. Everything here blocks (HTTP, database, parsing), so it runs in a thread."""

from __future__ import annotations

import time
from threading import Event

from sqlalchemy import select

from ..core.database import SessionLocal
from ..core.logging import get_logger
from ..models.brave_news_query import BraveNewsQuery
from ..models.rss_feed import RSSFeed
from .brave_search_importer import BraveSearchImporter
from .incidents import record_incident
from .rss_importer import RSSImporter

log = get_logger(component="content_import")

MAX_RUN_SECONDS = 8 * 60

# Set when the server shuts down: a thread cannot be cancelled, it has to look for itself.
stopping = Event()


def _run(kind: str, model, import_one) -> dict[str, int]:
    """One session per source, the one that waited longest first, so a slow source never starves the rest."""
    started = time.monotonic()
    with SessionLocal() as db:
        ids = db.execute(
            select(model.id)
            .where(model.enabled.is_(True))
            .order_by(model.last_imported_at.is_not(None), model.last_imported_at, model.id)
        ).scalars().all()
    result = {"imported": 0, "failed": 0, "left": 0}
    for position, source_id in enumerate(ids):
        if stopping.is_set() or time.monotonic() - started > MAX_RUN_SECONDS:
            result["left"] = len(ids) - position
            break
        with SessionLocal() as db:
            source = db.get(model, source_id)
            if source is None:
                continue
            try:
                import_one(db, source)
                result["imported"] += 1
            except Exception as exc:
                db.rollback()
                result["failed"] += 1
                log.warning("news_source_failed", kind=kind, source_id=source_id, error=str(exc)[:300])
    if result["failed"] or result["left"]:
        log.warning("news_import_incomplete", kind=kind, **result)
    if result["failed"] and not result["imported"]:
        record_incident(
            source="news_import",
            title=f"No {kind} source could be imported",
            severity="warning",
            context=result,
            dedupe_key=kind,
        )
    return result


def import_feeds() -> dict[str, int]:
    return _run("RSS", RSSFeed, RSSImporter.import_feed_record)


def import_searches() -> dict[str, int]:
    return _run("Brave", BraveNewsQuery, BraveSearchImporter.import_query)
