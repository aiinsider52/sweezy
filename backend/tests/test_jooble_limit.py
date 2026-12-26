"""The free Jooble key allows 100 requests per UTC day. No provider is called here."""
from __future__ import annotations

import asyncio
import json
import uuid
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import httpx
import pytest

from backend.app.core.database import SessionLocal
from backend.app.models.job import Job, JobProviderState
from backend.app.services import jobs_aggregator

DAY = datetime(2027, 3, 10, tzinfo=timezone.utc)


@pytest.fixture
def jooble(monkeypatch):
    """The production settings that asked 90 requests per sync, with a counting fake of Jooble."""
    monkeypatch.setenv("JOOBLE_API_KEY", "secret-test-key")
    monkeypatch.setenv("JOOBLE_SYNC_QUERIES", "software,nurse,driver,warehouse,sales,marketing")
    monkeypatch.setenv("JOOBLE_SYNC_PAGES", "5")
    monkeypatch.delenv("JOOBLE_DAILY_REQUESTS", raising=False)
    monkeypatch.delenv("JOOBLE_API_BASE_URL", raising=False)
    monkeypatch.delenv("JOBS_COUNTRIES", raising=False)

    fake = SimpleNamespace(
        asked=[], answer=lambda number: httpx.Response(200, json={"jobs": []})
    )

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        fake.asked.append((body["location"], body["keywords"], body["page"]))
        return fake.answer(len(fake.asked))

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        jobs_aggregator.httpx,
        "AsyncClient",
        lambda **_: real_client(transport=httpx.MockTransport(handler)),
    )

    def at(moment: datetime) -> dict:
        class Clock(datetime):
            @classmethod
            def now(cls, tz=None):
                return moment

        monkeypatch.setattr(jobs_aggregator, "datetime", Clock)
        with SessionLocal() as db:
            result = asyncio.run(jobs_aggregator.sync_jobs(db, ["jooble"]))
        return result["providers"]["jooble"]

    fake.sync_at = at
    with SessionLocal() as db:
        db.query(JobProviderState).delete()
        db.query(Job).filter(Job.source == "jooble").delete()
        db.commit()
    yield fake
    with SessionLocal() as db:
        db.query(JobProviderState).delete()
        db.query(Job).filter(Job.source == "jooble").delete()
        db.commit()


def _vacancy(number: int) -> dict:
    return {
        "id": number,
        "title": f"Fahrer {uuid.uuid4().hex}",
        "link": f"https://de.jooble.org/desc/{uuid.uuid4().hex}",
        "location": "Bern",
        "snippet": "Fahrer gesucht",
    }


def _add_job(last_seen: datetime) -> str:
    with SessionLocal() as db:
        job = Job(
            source="jooble",
            source_job_id=uuid.uuid4().hex,
            canonical_url=f"https://example.com/{uuid.uuid4().hex}",
            apply_url="https://example.com/a",
            title="Fahrer",
            last_seen_at=last_seen,
        )
        db.add(job)
        db.commit()
        return job.id


def _status(job_id: str) -> str:
    with SessionLocal() as db:
        return db.get(Job, job_id).status


def test_a_whole_day_of_ticks_stays_below_the_limit_and_asks_everything(jooble) -> None:
    # The worker wakes up every 30 minutes, 48 times a day.
    for tick in range(48):
        jooble.sync_at(DAY + timedelta(minutes=30 * tick))
    assert len(jooble.asked) == 96
    # 3 countries x 6 words x 5 pages, each of them at least once within the day.
    assert len(set(jooble.asked)) == 90


def test_restarts_and_manual_syncs_do_not_spend_the_limit_twice(jooble) -> None:
    first = jooble.sync_at(DAY + timedelta(minutes=2))
    again = jooble.sync_at(DAY + timedelta(minutes=4))
    late = jooble.sync_at(DAY + timedelta(hours=5, minutes=59))
    assert first["status"] == "healthy"
    assert again["status"] == late["status"] == "waiting"
    assert again["next_sync_at"] == "2027-03-10T06:00:00+00:00"
    assert len(jooble.asked) == 24
    # Waiting is not a failure: the source stays healthy for the search.
    with SessionLocal() as db:
        assert db.get(JobProviderState, "jooble").status == "healthy"


def test_refused_requests_keep_what_came_in_and_stop(jooble) -> None:
    jooble.answer = lambda number: (
        httpx.Response(429) if number > 3 else httpx.Response(200, json={"jobs": [_vacancy(number)]})
    )
    result = jooble.sync_at(DAY)
    assert result == {"status": "healthy", "count": 3, "new": 3}
    assert len(jooble.asked) == 4


def test_one_broken_answer_does_not_lose_the_sync(jooble) -> None:
    jooble.answer = lambda number: (
        httpx.Response(502) if number == 2 else httpx.Response(200, json={"jobs": []})
    )
    jooble.sync_at(DAY)
    assert len(jooble.asked) == 24


def test_the_key_never_reaches_logs_or_the_admin(jooble, caplog) -> None:
    def refuse(_: int) -> httpx.Response:
        return httpx.Response(429)

    jooble.answer = refuse
    result = jooble.sync_at(DAY)
    assert result["status"] == "error"
    assert result["error"] == "HTTP 429 from de.jooble.org, request limit reached"
    with SessionLocal() as db:
        assert "secret-test-key" not in db.get(JobProviderState, "jooble").last_error

    def unreachable(_: int) -> httpx.Response:
        raise httpx.ConnectError("no route to https://de.jooble.org/api/secret-test-key")

    jooble.answer = unreachable
    assert "secret-test-key" not in jooble.sync_at(DAY + timedelta(hours=6))["error"]
    assert caplog.text.count("job_provider_sync_failed") == 2
    assert "secret-test-key" not in caplog.text


def test_a_key_stored_by_the_old_code_is_not_shown_and_gets_cleaned(jooble) -> None:
    # What httpx wrote for every failed sync. The stored key may differ from today's one.
    leaked = (
        "Client error '429 Too Many Requests' for url 'https://de.jooble.org/api/old-key'\n"
        "For more information check: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/429"
    )
    with SessionLocal() as db:
        db.add(
            JobProviderState(
                provider="jooble",
                configured=True,
                status="error",
                last_error=leaked,
                last_started_at=DAY + timedelta(minutes=5),
            )
        )
        db.commit()
        shown = next(
            item
            for item in jobs_aggregator.provider_health(db, include_errors=True)
            if item.provider == "jooble"
        )
        assert "429" in shown.message and "old-key" not in shown.message
    # Same six hours: nothing is asked, but the stored text is cleaned.
    assert jooble.sync_at(DAY + timedelta(minutes=35))["status"] == "waiting"
    with SessionLocal() as db:
        stored = db.get(JobProviderState, "jooble").last_error
    assert "old-key" not in stored
    assert "https://de.jooble.org/..." in stored


def test_an_outage_expires_nothing(jooble) -> None:
    seen = _add_job(DAY)
    jooble.sync_at(DAY + timedelta(hours=1))
    jooble.answer = lambda _: httpx.Response(429)
    for day in range(1, 6):
        jooble.sync_at(DAY + timedelta(days=day))
    assert _status(seen) == "active"


def test_a_vacancy_missing_for_three_days_of_answers_expires(jooble) -> None:
    seen = _add_job(DAY)
    jooble.sync_at(DAY + timedelta(hours=60))
    assert _status(seen) == "active"
    jooble.sync_at(DAY + timedelta(hours=73))
    assert _status(seen) == "expired"
