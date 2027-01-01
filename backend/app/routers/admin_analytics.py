from __future__ import annotations

from collections import Counter, defaultdict
from datetime import date, datetime, timedelta, timezone
from typing import Any

from fastapi import APIRouter, Query
from sqlalchemy import case, distinct, func, literal, literal_column

from ..dependencies import CurrentAdmin, DBSession
from ..models.analytics import AnalyticsEvent, AnalyticsSession


router = APIRouter()


def _window(days: int) -> datetime:
    return datetime.now(timezone.utc) - timedelta(days=max(1, min(days, 365)))


# One person: the account, or the installation of a guest. Counting is left to the database, because a year of events
# does not fit into the memory of the server.
_ACTOR = case(
    (AnalyticsEvent.user_id.is_not(None), literal("u:") + AnalyticsEvent.user_id),
    else_=literal("g:") + func.coalesce(AnalyticsEvent.guest_id, ""),
)


def _day(db: DBSession):
    """The day in UTC, as YYYY-MM-DD."""
    if db.get_bind().dialect.name == "postgresql":
        # Literals and not parameters: the same expression stands in SELECT and in GROUP BY.
        utc = func.timezone(literal_column("'UTC'"), AnalyticsEvent.occurred_at)
        return func.to_char(utc, literal_column("'YYYY-MM-DD'"))
    return func.date(AnalyticsEvent.occurred_at)


def _since(days: int):
    return AnalyticsEvent.occurred_at >= _window(days)


@router.get("/overview")
def overview(
    _: CurrentAdmin,
    db: DBSession,
    days: int = Query(30, ge=1, le=365),
    app_version: str | None = Query(None, max_length=64),
) -> dict[str, Any]:
    since = _window(days)
    event_query = db.query(AnalyticsEvent).filter(AnalyticsEvent.occurred_at >= since)
    session_query = db.query(AnalyticsSession).filter(AnalyticsSession.last_seen_at >= since)
    if app_version:
        event_query = event_query.filter(AnalyticsEvent.app_version == app_version)
        session_query = session_query.filter(AnalyticsSession.app_version == app_version)
    sessions = session_query.count()
    events, active_users, errors = event_query.with_entities(
        func.count(AnalyticsEvent.id),
        func.count(distinct(_ACTOR)),
        func.count(case((AnalyticsEvent.level == "error", 1))),
    ).one()
    day = _day(db)
    events_by_day = dict(event_query.with_entities(day, func.count(AnalyticsEvent.id)).group_by(day).all())
    top = _top_actions(event_query, 10)
    versions = sorted(
        version for (version,) in event_query.with_entities(AnalyticsEvent.app_version).distinct() if version
    )
    dates = [
        (since.date() + timedelta(days=offset)).isoformat()
        for offset in range((datetime.now(timezone.utc).date() - since.date()).days + 1)
    ]
    return {
        "since": since.isoformat(),
        "events": events,
        "sessions": sessions,
        "active_users": active_users,
        "errors": errors,
        "kpis": [
            {"key": "events", "label": "Events", "value": events},
            {"key": "sessions", "label": "Sessions", "value": sessions},
            {"key": "active_users", "label": "Active users", "value": active_users},
            {"key": "errors", "label": "Errors", "value": errors},
        ],
        "trends": [{"date": date, "events": events_by_day.get(date, 0)} for date in dates],
        "top": [{"name": action.replace("_", " ").title(), "count": count} for action, count in top],
        "funnels": [],
        "versions": versions,
    }


def _top_actions(query, limit: int) -> list[tuple[str, int]]:
    count = func.count(AnalyticsEvent.id)
    return [
        (action, number)
        for action, number in query.with_entities(AnalyticsEvent.event_type, count)
        .group_by(AnalyticsEvent.event_type)
        .order_by(count.desc(), AnalyticsEvent.event_type)
        .limit(limit)
    ]


@router.get("/realtime")
def realtime(_: CurrentAdmin, db: DBSession, minutes: int = Query(30, ge=1, le=1440)) -> dict[str, Any]:
    since = datetime.now(timezone.utc) - timedelta(minutes=minutes)
    events, people, sessions = (
        db.query(
            func.count(AnalyticsEvent.id), func.count(distinct(_ACTOR)), func.count(distinct(AnalyticsEvent.session_id))
        )
        .filter(AnalyticsEvent.occurred_at >= since)
        .one()
    )
    return {"since": since.isoformat(), "events": events, "active_users": people, "active_sessions": sessions}


@router.get("/active-users")
def active_users(_: CurrentAdmin, db: DBSession) -> dict[str, int]:
    def count(days: int) -> int:
        return db.query(func.count(distinct(_ACTOR))).filter(_since(days)).scalar() or 0

    return {"dau": count(1), "wau": count(7), "mau": count(30)}


@router.get("/retention")
def retention(_: CurrentAdmin, db: DBSession, days: int = Query(30, ge=2, le=90)) -> dict[str, Any]:
    actor_days: dict[str, set[date]] = defaultdict(set)
    for actor, day in db.query(_ACTOR, _day(db)).filter(_since(days)).distinct():
        actor_days[actor].add(date.fromisoformat(day))
    cohorts: dict[date, dict[str, Any]] = {}
    for actor, seen_days in actor_days.items():
        first = min(seen_days)
        cohort = cohorts.setdefault(first, {"size": 0, "returns": Counter()})
        cohort["size"] += 1
        for seen in seen_days:
            cohort["returns"][(seen - first).days] += 1
    return {
        "cohorts": [
            {
                "date": cohort_date.isoformat(),
                "size": values["size"],
                "retention": {
                    str(day): round(count / values["size"], 4)
                    for day, count in sorted(values["returns"].items())
                    if day > 0
                },
            }
            for cohort_date, values in sorted(cohorts.items())
        ]
    }


@router.get("/top-actions")
def top_actions(_: CurrentAdmin, db: DBSession, days: int = 30, limit: int = Query(20, ge=1, le=100)) -> dict[str, Any]:
    top = _top_actions(db.query(AnalyticsEvent).filter(_since(days)), limit)
    return {"actions": [{"action": action, "count": count} for action, count in top]}


@router.get("/funnels")
def funnels(
    _: CurrentAdmin,
    db: DBSession,
    steps: list[str] = Query(..., min_length=2, max_length=10),
    days: int = 30,
) -> dict[str, Any]:
    counts = [0] * len(steps)
    current, position = None, 0
    rows = (
        db.query(_ACTOR, AnalyticsEvent.event_type)
        .filter(_since(days), AnalyticsEvent.event_type.in_(set(steps)))
        .order_by(_ACTOR, AnalyticsEvent.occurred_at, AnalyticsEvent.id)
        .yield_per(1000)
    )
    for actor, event_type in rows:
        if actor != current:
            current, position = actor, 0
        if position < len(steps) and event_type == steps[position]:
            counts[position] += 1
            position += 1
    return {
        "steps": [
            {
                "action": step,
                "users": counts[index],
                "conversion": round(counts[index] / counts[0], 4) if counts[0] else 0,
            }
            for index, step in enumerate(steps)
        ]
    }


@router.get("/app-versions")
def app_versions(_: CurrentAdmin, db: DBSession, days: int = 30) -> dict[str, Any]:
    rows = (
        db.query(AnalyticsEvent.app_version, func.count(AnalyticsEvent.id))
        .filter(AnalyticsEvent.occurred_at >= _window(days))
        .group_by(AnalyticsEvent.app_version)
        .order_by(func.count(AnalyticsEvent.id).desc())
        .all()
    )
    return {"versions": [{"version": version or "unknown", "events": count} for version, count in rows]}


@router.get("/errors")
def errors(_: CurrentAdmin, db: DBSession, days: int = 30, limit: int = Query(50, ge=1, le=200)) -> dict[str, Any]:
    rows = (
        db.query(AnalyticsEvent)
        .filter(AnalyticsEvent.occurred_at >= _window(days), AnalyticsEvent.level == "error")
        .order_by(AnalyticsEvent.occurred_at.desc())
        .limit(limit)
        .all()
    )
    return {
        "errors": [
            {
                "id": row.id,
                "occurred_at": row.occurred_at.isoformat(),
                "source": row.source,
                "type": row.event_type,
                "message": row.message,
                "app_version": row.app_version,
                "properties": row.properties,
            }
            for row in rows
        ]
    }


# --- Growth: acquisition → activation → payment, split by install source -----------------------

ACTIVATION_EVENTS = {
    "letter_explained",
    "office_visit_scheduled",
    "guide_read",
    "checklist_step_completed",
    "retention_roadmap_task_completed",
    "retention_job_search_performed",
    "retention_marketplace_contact_tapped",
    "retention_deadline_reminder_scheduled",
}
GROWTH_STEPS = (
    ("installs", {"install_attributed"}),
    ("onboarded", {"onboarding_completed"}),
    ("registered", {"account_registered", "account_signed_in"}),
    ("activated", ACTIVATION_EVENTS),
    ("paywall", {"paywall_viewed"}),
    ("paid", {"plus_purchased"}),
)


# Telemetry stamps every event with the install id, so guest and signed-in events join up.
_INSTALL = AnalyticsEvent.properties["install_id"].as_string()


def _source_label(properties: dict[str, str]) -> str:
    if properties.get("source") != "apple_search_ads":
        return "organic"
    campaign = properties.get("campaign_id")
    return f"apple_search_ads:{campaign}" if campaign else "apple_search_ads"


@router.get("/growth")
def growth(_: CurrentAdmin, db: DBSession, days: int = Query(30, ge=1, le=180)) -> dict[str, Any]:
    known = (_since(days), _INSTALL.is_not(None), _INSTALL != "")
    first_seen: dict[str, date] = {}
    source_of: dict[str, str] = {}
    keyword_of: dict[str, str] = {}
    reached: dict[str, set[str]] = defaultdict(set)
    active_days: dict[str, set[date]] = defaultdict(set)

    for install, day in db.query(_INSTALL, _day(db)).filter(*known).distinct():
        active_days[install].add(date.fromisoformat(day))
    for install, seen_days in active_days.items():
        first_seen[install] = min(seen_days)
    step_types = {event_type for _, types in GROWTH_STEPS for event_type in types}
    for install, event_type in (
        db.query(_INSTALL, AnalyticsEvent.event_type).filter(*known, AnalyticsEvent.event_type.in_(step_types)).distinct()
    ):
        reached[install].update(step for step, types in GROWTH_STEPS if event_type in types)
    for install, properties in (
        db.query(_INSTALL, AnalyticsEvent.properties)
        .filter(*known, AnalyticsEvent.event_type == "install_attributed")
        .order_by(AnalyticsEvent.occurred_at)
    ):
        source_of[install] = _source_label(properties or {})
        if keyword := (properties or {}).get("keyword_id"):
            keyword_of[install] = keyword

    by_source: dict[str, list[str]] = defaultdict(list)
    for install in first_seen:
        # Installs that predate attribution (or declined consent before it ran) count as unknown.
        by_source[source_of.get(install, "unknown")].append(install)

    def retained(installs: list[str], offset: int) -> float | None:
        eligible = [i for i in installs if first_seen[i] + timedelta(days=offset) <= datetime.now(timezone.utc).date()]
        if not eligible:
            return None
        kept = sum((first_seen[i] + timedelta(days=offset)) in active_days[i] for i in eligible)
        return round(kept / len(eligible), 4)

    sources = []
    for source, installs in sorted(by_source.items(), key=lambda item: -len(item[1])):
        counts = {step: sum(step in reached[i] for i in installs) for step, _ in GROWTH_STEPS}
        counts["installs"] = len(installs)
        sources.append({
            "source": source,
            "funnel": [
                {"step": step, "users": counts[step], "rate": round(counts[step] / len(installs), 4)}
                for step, _ in GROWTH_STEPS
            ],
            "retention": {"d1": retained(installs, 1), "d7": retained(installs, 7), "d30": retained(installs, 30)},
        })

    keywords = Counter(keyword_of.values())
    return {
        "since": _window(days).isoformat(),
        "installs": len(first_seen),
        "sources": sources,
        "top_keywords": [{"keyword_id": key, "installs": count} for key, count in keywords.most_common(20)],
    }
