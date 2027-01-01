from __future__ import annotations

from datetime import datetime, timedelta, timezone

from sqlalchemy import delete, select

from ..core.config import get_settings
from ..core.database import SessionLocal
from ..models.analytics import AnalyticsEvent, AnalyticsSession

_STEP = 5000


def remove_old_analytics(now: datetime | None = None) -> int:
    """Forgets what no page of the statistics can show any more. In small steps, so that no lock lasts long."""
    days = get_settings().ANALYTICS_RETENTION_DAYS
    if days is None:
        return 0
    cutoff = (now or datetime.now(timezone.utc)) - timedelta(days=days)
    removed = 0
    for model, moment in ((AnalyticsEvent, AnalyticsEvent.occurred_at), (AnalyticsSession, AnalyticsSession.last_seen_at)):
        while True:
            with SessionLocal() as db:
                old = select(model.id).where(moment < cutoff).limit(_STEP)
                count = db.execute(
                    delete(model).where(model.id.in_(old)).execution_options(synchronize_session=False)
                ).rowcount or 0
                db.commit()
            removed += count
            if count < _STEP:
                break
    return removed
