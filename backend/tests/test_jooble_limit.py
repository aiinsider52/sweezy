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
from backend.app.core.logging import configure_logging
from backend.app.models.job import Job, JobApplication, JobProviderState, JobSourceBudget
from backend.app.services import jobs_aggregator
from backend.app.services.job_sources import base
from backend.app.services.job_sources.words import occupations

configure_logging()  # so that caplog sees the log lines, also when this file runs alone
DAY = datetime(2027, 3, 10, tzinfo=timezone.utc)
KEYS = {"CH": "secret-ch-key", "DE": "secret-de-key", "AT": "secret-at-key"}


def _clean() -> None:
    with SessionLocal() as db:
        db.query(JobProviderState).delete()
        db.query(JobSourceBudget).delete()
        db.query(Job).filter(Job.source == "jooble").delete()
        db.commit()


@pytest.fixture
def jooble(monkeypatch):
    """A counting fake of Jooble with one key per country."""
    for name in ("JOOBLE_API_KEY", "JOOBLE_SHARED_KEY", "JOOBLE_DAILY_REQUESTS", "JOBS_COUNTRIES"):
        monkeypatch.delenv(name, raising=False)
    for name in ("JOB_BOARDS_ENABLED", "ADZUNA_ENABLED", "JOBS_STALE_AFTER_HOURS"):
        monkeypatch.delenv(name, raising=False)
    for country, key in KEYS.items():
        monkeypatch.setenv(f"JOOBLE_API_KEY_{country}", key)

    fake = SimpleNamespace(asked=[], answer=lambda request, number: httpx.Response(200, json={"jobs": []}))

    def handler(request: httpx.Request) -> httpx.Response:
        fake.asked.append((request.url.host, request.url.path, json.loads(request.content)))
        return fake.answer(request, len(fake.asked))

    real_client = httpx.AsyncClient
    monkeypatch.setattr(
        jobs_aggregator.httpx, "AsyncClient", lambda **_: real_client(transport=httpx.MockTransport(handler))
    )

    def at(moment: datetime, *, force: bool = False) -> dict:
        monkeypatch.setattr(base, "utcnow", lambda: moment)
        with SessionLocal() as db:
            result = asyncio.run(jobs_aggregator.sync_jobs(db, ["jooble"], force=force))
        return result["providers"]["jooble"]

    fake.sync_at = at
    fake.per_host = lambda: {
        host: sum(1 for asked, _, _ in fake.asked if asked == host) for host in {row[0] for row in fake.asked}
    }
    _clean()
    yield fake
    _clean()


def _vacancy(number: int, location: str = "Bern") -> dict:
    return {
        "id": f"{number}-{uuid.uuid4().hex}",
        "title": f"Fahrer {uuid.uuid4().hex}",
        "link": f"https://ch.jooble.org/desc/{uuid.uuid4().hex}",
        "location": location,
        "snippet": "Fahrer gesucht",
    }


def _add_job(last_seen: datetime, **values) -> str:
    with SessionLocal() as db:
        job = Job(
            source="jooble",
            source_job_id=uuid.uuid4().hex,
            canonical_url=f"https://example.com/{uuid.uuid4().hex}",
            apply_url="https://example.com/a",
            title="Fahrer",
            country="CH",
            last_seen_at=last_seen,
            posted_at=last_seen,
            **values,
        )
        db.add(job)
        db.commit()
        return job.id


def _status(job_id: str) -> str:
    with SessionLocal() as db:
        return db.get(Job, job_id).status


def _state(name: str) -> JobProviderState:
    with SessionLocal() as db:
        return db.get(JobProviderState, name)


def test_a_whole_day_of_ticks_stays_below_the_limit_of_every_key(jooble) -> None:
    # The worker wakes up every 30 minutes, 48 times a day.
    for tick in range(48):
        jooble.sync_at(DAY + timedelta(minutes=30 * tick))
    assert jooble.per_host() == {"ch.jooble.org": 96, "de.jooble.org": 96, "at.jooble.org": 96}
    asked = {body["keywords"] for host, _, body in jooble.asked if host == "ch.jooble.org"}
    assert asked == {item.query for item in occupations()}


def test_every_key_goes_to_the_host_of_its_country_and_asks_page_one(jooble) -> None:
    jooble.sync_at(DAY)
    assert {(host, path) for host, path, _ in jooble.asked} == {
        (f"{country.lower()}.jooble.org", f"/api/{key}") for country, key in KEYS.items()
    }
    assert {body["page"] for _, _, body in jooble.asked} == {"1"}
    assert jooble.per_host() == {"ch.jooble.org": 24, "de.jooble.org": 24, "at.jooble.org": 24}


def test_the_limit_holds_from_the_91st_request_on_and_over_a_restart(jooble) -> None:
    def used(moment: datetime, times: int) -> int:
        """Every session is new, so this is what a restarted server sees."""
        count = 0
        for _ in range(times):
            with SessionLocal() as db, pytest.MonkeyPatch.context() as patch:
                patch.setattr(base, "utcnow", lambda: moment)
                count += base.take_request(db, "jooble", "CH", 96)
        return count

    assert used(DAY, 90) == 90
    assert used(DAY + timedelta(hours=12), 7) == 6  # 91st to 96th yes, 97th no
    assert used(DAY + timedelta(hours=23, minutes=59), 1) == 0
    assert used(DAY + timedelta(days=1), 1) == 1


def test_the_admins_button_ignores_the_pace_but_never_the_budget(jooble) -> None:
    for minute in range(10):
        jooble.sync_at(DAY + timedelta(minutes=minute), force=True)
    assert set(jooble.per_host().values()) == {96}
    # Used up is no failure, and nothing claims a fresh success.
    result = jooble.sync_at(DAY + timedelta(minutes=30), force=True)
    assert result["status"] == "waiting" and "error" not in result
    assert _state("jooble").status == "healthy"


def test_restarts_do_not_ask_twice_within_six_hours(jooble) -> None:
    assert jooble.sync_at(DAY + timedelta(minutes=2))["status"] == "healthy"
    again = jooble.sync_at(DAY + timedelta(minutes=4))
    assert again["status"] == "waiting"
    assert again["next_sync_at"] == "2027-03-10T06:02:00+00:00"
    assert len(jooble.asked) == 72


def test_too_many_requests_for_switzerland_leaves_the_others_running(jooble) -> None:
    old = _add_job(DAY - timedelta(days=5))
    jooble.answer = lambda request, _: (
        httpx.Response(429) if request.url.host == "ch.jooble.org" else httpx.Response(200, json={"jobs": []})
    )
    for tick in range(48):
        jooble.sync_at(DAY + timedelta(minutes=30 * tick))
    assert jooble.per_host() == {"ch.jooble.org": 1, "de.jooble.org": 96, "at.jooble.org": 96}
    assert _status(old) == "active"
    assert _state("jooble:CH").status == "error"
    assert _state("jooble:DE").status == _state("jooble").status == "healthy"
    # A new day in UTC, a new try.
    jooble.answer = lambda request, _: httpx.Response(200, json={"jobs": []})
    jooble.sync_at(DAY + timedelta(days=1))
    assert jooble.per_host()["ch.jooble.org"] == 25
    assert _state("jooble:CH").status == "healthy"


def test_refused_requests_keep_what_came_in(jooble, monkeypatch) -> None:
    monkeypatch.setenv("JOBS_COUNTRIES", "CH")
    jooble.answer = lambda _, number: (
        httpx.Response(429) if number > 3 else httpx.Response(200, json={"jobs": [_vacancy(number)]})
    )
    assert jooble.sync_at(DAY) == {"status": "healthy", "count": 3, "new": 3, "closed": 0}
    assert len(jooble.asked) == 4


def test_one_broken_answer_does_not_lose_the_sync(jooble, monkeypatch) -> None:
    monkeypatch.setenv("JOBS_COUNTRIES", "CH")
    jooble.answer = lambda _, number: (
        httpx.Response(502) if number == 2 else httpx.Response(200, json={"jobs": []})
    )
    jooble.sync_at(DAY)
    assert len(jooble.asked) == 24


def test_the_country_comes_from_the_place_in_the_answer(jooble, monkeypatch) -> None:
    """The key for Germany also asks about Switzerland and Austria until those have keys of their
    own. Its answers for them are kept only when the place surely lies there."""
    for country in ("CH", "AT"):
        monkeypatch.delenv(f"JOOBLE_API_KEY_{country}")
    monkeypatch.setenv("JOOBLE_SHARED_KEY", "1")
    monkeypatch.setenv("JOBS_COUNTRIES", "CH")
    monkeypatch.setenv("JOOBLE_DAILY_REQUESTS", "8")
    places = ["Zürich", "Freiburg im Breisgau", "Irgendwo", "Wien"]
    jooble.answer = lambda _, number: httpx.Response(
        200, json={"jobs": [_vacancy(number, place) for place in places] if number == 1 else []}
    )
    jooble.sync_at(DAY)
    assert set(jooble.per_host()) == {"de.jooble.org"}
    with SessionLocal() as db:
        rows = db.query(Job).filter(Job.source == "jooble").all()
        assert [(row.location, row.country, row.canton) for row in rows] == [("Zürich", "CH", "ZH")]


def test_a_shared_key_shares_one_limit(jooble, monkeypatch) -> None:
    for country in ("CH", "AT"):
        monkeypatch.delenv(f"JOOBLE_API_KEY_{country}")
    monkeypatch.setenv("JOOBLE_SHARED_KEY", "0")
    jooble.sync_at(DAY)
    assert {body["location"] for _, _, body in jooble.asked} == {"Germany"}
    # Without the setting, as on the server before the deploy, one key goes on serving all three.
    monkeypatch.delenv("JOOBLE_SHARED_KEY")
    jooble.asked.clear()
    for tick in range(48):
        jooble.sync_at(DAY + timedelta(days=1, minutes=30 * tick))
    assert jooble.per_host() == {"de.jooble.org": 96}
    assert {body["location"] for _, _, body in jooble.asked} == {"Switzerland", "Germany", "Austria"}


def test_the_key_never_reaches_logs_the_database_or_the_admin(jooble, caplog) -> None:
    jooble.answer = lambda *_: httpx.Response(429)
    result = jooble.sync_at(DAY)
    assert result["status"] == "error"
    assert result["error"].endswith("jooble.org, request limit reached")

    def unreachable(request: httpx.Request, _: int) -> httpx.Response:
        raise httpx.ConnectError(f"no route to {request.url}")

    jooble.answer = unreachable
    result = jooble.sync_at(DAY + timedelta(days=1))
    with SessionLocal() as db:
        stored = " ".join(row.last_error or "" for row in db.query(JobProviderState))
        shown = " ".join(item.model_dump_json() for item in jobs_aggregator.provider_health(db, include_errors=True))
    assert "no route to" in stored and "no route to" in shown
    assert "job_provider_sync_failed" in caplog.text
    for text in (json.dumps(result), stored, shown, caplog.text):
        assert not any(key in text for key in KEYS.values())


def test_the_key_never_reaches_sentry(monkeypatch) -> None:
    """Sentry keeps the address of every request as a breadcrumb and as a span."""
    import sentry_sdk

    from backend.app.core import sentry

    monkeypatch.setenv("JOOBLE_API_KEY_CH", KEYS["CH"])
    monkeypatch.setattr(sentry.get_settings(), "SENTRY_DSN", "https://public@sentry.example/1")
    options: dict = {}
    monkeypatch.setattr(sentry_sdk, "init", lambda **values: options.update(values))
    sentry.init_sentry()
    address = f"https://ch.jooble.org/api/{KEYS['CH']}"
    event = {
        "message": address,
        "breadcrumbs": {"values": [{"data": {"url": address, "status_code": 429}}]},
        "spans": [{"description": f"POST {address}"}],
        "exception": {"values": [{"stacktrace": {"frames": [{"vars": {"key": f"'{KEYS['CH']}'"}}]}}]},
    }
    for hook in ("before_send", "before_send_transaction"):
        cleaned = options[hook](event, {})
        assert KEYS["CH"] not in json.dumps(cleaned)
        assert cleaned["breadcrumbs"]["values"][0]["data"]["status_code"] == 429


def test_a_key_stored_by_the_old_code_is_not_shown_and_gets_cleaned(jooble) -> None:
    # What httpx wrote for every failed sync. The stored key may differ from today's one.
    leaked = (
        "Client error '429 Too Many Requests' for url 'https://de.jooble.org/api/old-key'\n"
        "For more information check: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/429"
    )
    with SessionLocal() as db:
        db.add(JobProviderState(provider="jooble", configured=True, status="error", last_error=leaked))
        db.add(JobProviderState(provider="linkedin", configured=False, status="error", last_error=leaked))
        db.commit()
        health = jobs_aggregator.provider_health(db, include_errors=True)
        shown = next(item for item in health if item.provider == "jooble")
        assert "429" in shown.message and "old-key" not in shown.message
    jooble.sync_at(DAY)
    # Also in the row of a source that no longer exists.
    assert "https://de.jooble.org/..." in _state("linkedin").last_error
    with SessionLocal() as db:
        assert not any("old-key" in (row.last_error or "") for row in db.query(JobProviderState))


def test_an_outage_expires_nothing(jooble) -> None:
    jooble.sync_at(DAY)
    seen = _add_job(DAY)
    jooble.answer = lambda *_: httpx.Response(503)
    for day in range(1, 8):
        jooble.sync_at(DAY + timedelta(days=day))
    assert _status(seen) == "active"


def test_a_vacancy_only_ages_after_every_word_was_asked_again(jooble, monkeypatch) -> None:
    monkeypatch.setenv("JOOBLE_DAILY_REQUESTS", "8")  # two words per run, so a round takes over four days
    jooble.sync_at(DAY)
    seen = _add_job(DAY + timedelta(minutes=1))
    saved = _add_job(DAY + timedelta(minutes=1))
    with SessionLocal() as db:
        from backend.app.services.users import UserService

        user = UserService.create(db, email=f"saver_{uuid.uuid4().hex}@example.com", password="StrongPass1!")
        db.add(
            JobApplication(
                user_id=user.id,
                job_id=saved,
                job_title="Fahrer",
                source="jooble",
                job_url="https://example.com/a",
                status="saved",
            )
        )
        db.commit()
    rounds = 0
    for tick in range(1, 4 * 9 + 1):
        jooble.sync_at(DAY + timedelta(hours=6 * tick))
        with SessionLocal() as db:
            covered = db.get(JobSourceBudget, ("jooble", "CH")).covered_since
        if _status(seen) == "expired":
            break
        rounds = tick
    assert covered is not None and base.aware(covered) > DAY + timedelta(minutes=1)
    assert rounds >= 4 * 4, "expired before every word was asked again"
    # Not "closed": nobody knows that. And what somebody saved stays for 30 days after publishing.
    assert _status(seen) == "expired"
    assert _status(saved) == "active"
    jooble.sync_at(DAY + timedelta(days=31))
    assert _status(saved) == "expired"
