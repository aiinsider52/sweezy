"""Readers of every source and the rules of the sync. Hand-written samples, no provider is called."""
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
from backend.app.models.chat import NotificationOutbox
from backend.app.models.job import Job, JobAlert, JobLiveSearch, JobProviderState, JobSourceBudget
from backend.app.models.notification import NotificationPreference
from backend.app.services import jobs_aggregator
from backend.app.services.job_sources import adzuna, base, greenhouse, jooble, lever, personio, recruitee
from backend.app.services.job_sources.base import NormalizedJob
from backend.app.services.job_sources.board import KEY_LENGTH, Board
from backend.app.services.job_sources.boards import READERS, configured_boards
from backend.app.services.job_sources.words import load
from backend.app.services.users import UserService

configure_logging()  # so that caplog sees the log lines, also when this file runs alone
NOW = datetime(2027, 1, 12, 8, tzinfo=timezone.utc)
SWITCHES = (
    "JOB_BOARDS_ENABLED",
    "JOB_BOARDS_EXTRA",
    "JOB_BOARDS_OFF",
    "GREENHOUSE_BOARD_TOKENS",
    "LEVER_SITES",
    "PERSONIO_COMPANIES",
    "RECRUITEE_TOKENS",
    "ADZUNA_ENABLED",
    "ADZUNA_APP_ID",
    "ADZUNA_APP_KEY",
    "ADZUNA_DAILY_REQUESTS",
    "JOOBLE_API_KEY",
    "JOOBLE_API_KEY_CH",
    "JOOBLE_API_KEY_DE",
    "JOOBLE_API_KEY_AT",
    "JOOBLE_SHARED_KEY",
    "JOBS_COUNTRIES",
    "JOBS_STALE_AFTER_HOURS",
)


def _clean() -> None:
    with SessionLocal() as db:
        for model in (JobProviderState, JobSourceBudget, JobLiveSearch, JobAlert, Job):
            db.query(model).delete()
        db.commit()


@pytest.fixture(autouse=True)
def clean(monkeypatch):
    for name in SWITCHES:
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setattr(jobs_aggregator, "BOARD_PAUSE_SECONDS", 0)
    monkeypatch.setattr(base, "utcnow", lambda: NOW)
    _clean()
    yield
    _clean()


@pytest.fixture
def web(monkeypatch):
    """Answers by a part of the address. An address without an answer is a 404."""
    fake = SimpleNamespace(asked=[], answers={})

    def handler(request: httpx.Request) -> httpx.Response:
        fake.asked.append(request)
        for part, answer in fake.answers.items():
            if part in str(request.url):
                return answer(request) if callable(answer) else answer
        return httpx.Response(404)

    real_async, real_sync = httpx.AsyncClient, httpx.Client
    monkeypatch.setattr(
        jobs_aggregator.httpx, "AsyncClient", lambda **_: real_async(transport=httpx.MockTransport(handler))
    )
    monkeypatch.setattr(adzuna.httpx, "Client", lambda **_: real_sync(transport=httpx.MockTransport(handler)))

    def sync_at(moment: datetime = NOW, *, force: bool = False) -> dict:
        monkeypatch.setattr(base, "utcnow", lambda: moment)
        with SessionLocal() as db:
            return asyncio.run(jobs_aggregator.sync_jobs(db, force=force))

    fake.sync_at = sync_at
    fake.hosts = lambda: [request.url.host for request in fake.asked]
    return fake


def _jobs(**filters) -> list[Job]:
    with SessionLocal() as db:
        return db.query(Job).filter_by(**filters).order_by(Job.source_job_id).all()


def _statuses(source: str) -> dict[str, str]:
    return {job.source_job_id: job.status for job in _jobs(source=source)}


def _change(job_id: str, **values) -> None:
    with SessionLocal() as db:
        job = db.get(Job, job_id)
        for key, value in values.items():
            setattr(job, key, value)
        db.commit()


# ---------------------------------------------------------------- readers

PERSONIO = """<?xml version="1.0" encoding="UTF-8"?>
<workzag-jobs>
<position>
  <id>101</id><subcompany>Muster Pflege</subcompany><office>Wien</office>
  <name>Pflegeassistenz (m/w/d)</name>
  <jobDescriptions>
    <jobDescription><name>Deine Aufgaben</name><value><![CDATA[<ul><li>Pflege</li><li>Dokumentation</li></ul>]]></value></jobDescription>
    <jobDescription><name>Dein Profil</name><value><![CDATA[<p>Deutsch mindestens B2, Führerschein B von Vorteil</p>]]></value></jobDescription>
  </jobDescriptions>
  <employmentType>permanent</employmentType><schedule>part-time</schedule>
  <createdAt>2027-01-10T09:00:00+00:00</createdAt>
</position>
<position><id>102</id><office>Madrid</office><name>Cocinero</name></position>
</workzag-jobs>"""


def test_personio_reads_parts_schedule_and_place():
    board = Board("personio", "muster", "muster", "Muster AG", None, "com")
    rows = personio.parse(PERSONIO.encode(), board)
    assert [row.title for row in rows] == ["Pflegeassistenz (m/w/d)"]  # Madrid is none of our countries
    row = rows[0]
    assert (row.source, row.source_job_id, row.company, row.country) == ("personio:muster", "101", "Muster Pflege", "AT")
    assert row.apply_url == "https://muster.jobs.personio.com/job/101"
    assert row.employment_type == "part-time"
    assert row.description.startswith("Deine Aufgaben\n")
    assert "Pflege\n" in row.description and "<li>" not in row.description
    assert row.posted_at == datetime(2027, 1, 10, 9, tzinfo=timezone.utc)


def test_personio_refuses_entities():
    body = b'<!DOCTYPE x [<!ENTITY a "aaaa">]><workzag-jobs>&a;</workzag-jobs>'
    with pytest.raises(ValueError):
        personio.parse(body, Board("personio", "muster", "muster", "Muster"))


def _offer(number: int, **values) -> dict:
    return {
        "id": number,
        "status": "published",
        "title": "Reinigungskraft (m/w/d)",
        "careers_url": f"https://jobs.example.ch/o/{number}",
        "location": "Bern, Bern, Schweiz",
        "country_code": "CH",
        "state_code": "BE",
        "company_name": "Sauber AG",
        "employment_type_code": "parttime_permanent",
        "description": "<p>Wir suchen dich.</p>",
        "requirements": "<ul><li>Gute Deutschkenntnisse</li></ul>",
        "salary": {"min": "4000", "max": None, "period": "month", "currency": "CHF"},
        "options_cv": "required",
        "options_phone": "off",
        "options_cover_letter": "optional",
        "open_questions": [{"id": 1}, {"id": 2}],
        "published_at": "2027-01-11 10:03:02 UTC",
        "on_site": True,
        **values,
    }


@pytest.mark.parametrize("wrap", [lambda rows: rows, lambda rows: {"offers": rows}])
def test_recruitee_reads_documents_salary_and_region(wrap):
    board = Board("recruitee", "sauber", "sauber", "Sauber", "CH")
    rows = recruitee.parse(wrap([_offer(1), _offer(2, status="draft"), _offer(3, country_code="ES")]), board)
    assert [row.source_job_id for row in rows] == ["1"]
    row = rows[0]
    assert (row.canton, row.workplace_type, row.salary_min, row.salary_max) == ("BE", "on_site", 4000, None)
    assert (row.salary_currency, row.salary_period) == ("CHF", "month")
    assert row.apply_documents == {"cv": "required", "cover_letter": "optional", "phone": "off", "questions": 2}
    assert row.description == "Wir suchen dich.\n\n• Gute Deutschkenntnisse"


def test_lever_reads_milliseconds_and_blocks():
    payload = [
        {
            "id": "abc",
            "text": "Lagermitarbeiter",
            "hostedUrl": "https://jobs.lever.co/muster/abc",
            "createdAt": 1_799_700_000_000,
            "country": "DE",
            "categories": {"location": "Köln", "commitment": "Full-time"},
            "description": "<div>Hallo</div>",
            "lists": [{"text": "Profil", "content": "<li>Staplerschein</li>"}],
            "workplaceType": "onsite",
        }
    ]
    row = lever.parse(payload, Board("lever", "muster", "muster", "Muster"))[0]
    assert row.posted_at == datetime(2027, 1, 11, 20, 40, tzinfo=timezone.utc)
    assert (row.country, row.workplace_type) == ("DE", "on_site")
    assert "Profil\n• Staplerschein" in row.description


def test_greenhouse_reads_escaped_html_and_skips_other_countries():
    payload = {
        "jobs": [
            {
                "id": 7,
                "title": "Koch",
                "absolute_url": "https://boards.greenhouse.io/muster/jobs/7",
                "location": {"name": "Zürich"},
                "content": "&lt;p&gt;Kochen &amp;amp; Anrichten&lt;/p&gt;",
                "updated_at": "2027-01-11T10:00:00-05:00",
            },
            {
                "id": 8,
                "title": "Cook",
                "absolute_url": "https://boards.greenhouse.io/muster/jobs/8",
                "location": {"name": "London"},
            },
        ]
    }
    rows = greenhouse.parse(payload, Board("greenhouse", "muster", "muster", "Muster"))
    assert [(row.source_job_id, row.country, row.description) for row in rows] == [("7", "CH", "Kochen & Anrichten")]


def _ad(number: int, title: str = "Kellner", **values) -> dict:
    return {
        "id": str(number),
        "title": f"<strong>{title}</strong> (m/w/d)",
        "redirect_url": f"https://www.adzuna.de/land/ad/{number}?se=x",
        "company": {"display_name": "Gasthaus"},
        "location": {"display_name": "Bonn, Köln", "area": ["Deutschland", "Nordrhein-Westfalen", "Köln", "Bonn"]},
        "description": "Service im Restaurant …",
        "latitude": 50.7,
        "longitude": 7.1,
        "contract_time": "part_time",
        "contract_type": "permanent",
        "salary_min": 28000.4,
        "salary_max": 28000.4,
        "salary_is_predicted": "0",
        "created": "2027-01-11T10:00:00Z",
        **values,
    }


def test_adzuna_reads_region_and_only_real_salaries():
    rows = adzuna.parse({"results": [_ad(1), _ad(2, salary_is_predicted="1")]}, "DE")
    assert (rows[0].title, rows[0].canton, rows[0].employment_type) == (
        "Kellner (m/w/d)",
        base_region("Nordrhein-Westfalen"),
        "part-time, permanent",
    )
    assert (rows[0].salary_min, rows[0].salary_period, rows[0].salary_currency) == (28000, "year", "EUR")
    assert (rows[1].salary_min, rows[1].salary_period) == (None, None)


def base_region(name: str) -> str:
    from backend.app.services.job_sources.text import region_code

    code = region_code("DE", name)
    assert code
    return code


def test_only_web_addresses_are_taken():
    scope = jooble.Scope("DE", "key", "de.jooble.org", 96)
    rows = jooble.parse(
        {"jobs": [{"title": "Koch", "link": link, "id": n} for n, link in enumerate(
            ["javascript:alert(1)", "sweezy://jobs/apply", "https://", "https://de.jooble.org/desc/1"]
        )]},
        scope,
    )
    assert [row.apply_url for row in rows] == ["https://de.jooble.org/desc/1"]


# ---------------------------------------------------------------- switches


def test_nothing_is_asked_until_somebody_switches_it_on(web, monkeypatch):
    # Neither the lists of the old version nor keys alone are enough.
    monkeypatch.setenv("PERSONIO_COMPANIES", "muster")
    monkeypatch.setenv("ADZUNA_APP_ID", "id")
    monkeypatch.setenv("ADZUNA_APP_KEY", "key")
    result = web.sync_at()
    assert web.asked == []
    assert {name: row["status"] for name, row in result["providers"].items()} == dict.fromkeys(
        base.PROVIDERS, "disabled"
    )


def test_every_board_fits_into_the_column_and_has_a_reader(monkeypatch):
    monkeypatch.setenv("JOB_BOARDS_ENABLED", "1")
    boards = configured_boards().active
    assert len(boards) == len(load("job_boards.json")["boards"]) == 41
    for board in boards:
        assert len(board.source) <= Job.__table__.c.source.type.length == 40
        assert len(board.key) <= KEY_LENGTH
        assert board.provider in READERS and board.country in {"CH", "DE", "AT", None}


def test_a_long_name_of_an_extra_board_is_refused_and_logged(monkeypatch, caplog):
    monkeypatch.setenv("JOB_BOARDS_ENABLED", "1")
    long = "toyota-material-handling-austria-gmbh"
    monkeypatch.setenv(
        "JOB_BOARDS_EXTRA", f"personio:{long}:de:AT,personio:{long}:de:AT:toyota-two,personio:evil.example/x,ftp:abc"
    )
    extra = [board for board in configured_boards().active if board.board == long]
    assert {board.key for board in extra} == {"toyota-at", "toyota-two"}
    assert caplog.text.count("job_board_refused") == 3


@pytest.fixture
def two_boards(monkeypatch):
    """Only two boards, both reachable through the fake."""
    monkeypatch.setenv("JOB_BOARDS_ENABLED", "1")
    monkeypatch.setattr(
        "backend.app.services.job_sources.boards.load",
        lambda _: {
            "boards": [
                {"provider": "recruitee", "board": "sauber", "key": "sauber", "company": "Sauber", "country": "CH"},
                {"provider": "recruitee", "board": "kaputt", "key": "kaputt", "company": "Kaputt", "country": "CH"},
            ]
        },
    )


def _offers(*numbers: int, **values) -> httpx.Response:
    return httpx.Response(200, json={"offers": [_offer(n, title=f"Koch {n}", **values) for n in numbers]})


# ---------------------------------------------------------------- closed and expired


def test_a_missing_vacancy_is_closed_only_by_a_complete_answer(web, two_boards):
    web.answers = {"sauber": _offers(1, 2), "kaputt": _offers(3, company_name="Kaputt")}
    first = web.sync_at()
    assert first["providers"]["recruitee"] == {"status": "healthy", "count": 3, "new": 3, "closed": 0}
    assert all(job.is_verified and job.derived_version == 1 for job in _jobs())

    # One board is broken, the other one works on.
    web.answers = {"sauber": _offers(1), "kaputt": httpx.Response(500)}
    second = web.sync_at(NOW + timedelta(hours=4))
    assert second["providers"]["recruitee"]["closed"] == 1
    assert _statuses("recruitee:sauber") == {"1": "active", "2": "closed"}
    assert _statuses("recruitee:kaputt") == {"3": "active"}
    with SessionLocal() as db:
        states = {row.provider: row for row in db.query(JobProviderState)}
        boards = next(
            item.boards for item in jobs_aggregator.provider_health(db, include_errors=True) if item.provider == "recruitee"
        )
    assert states["recruitee:kaputt"].status == "error" and states["recruitee:kaputt"].consecutive_failures == 1
    assert states["recruitee"].status == "healthy"
    assert {board.board: board.status for board in boards} == {"sauber": "healthy", "kaputt": "error"}

    # Back on the board means open again.
    web.answers["sauber"] = _offers(1, 2)
    web.sync_at(NOW + timedelta(hours=8))
    assert _statuses("recruitee:sauber") == {"1": "active", "2": "active"}


def test_an_empty_answer_closes_only_the_second_time(web, two_boards):
    web.answers = {"sauber": _offers(1), "kaputt": _offers(3)}
    web.sync_at()
    web.answers["sauber"] = _offers()
    web.sync_at(NOW + timedelta(hours=4))
    assert _statuses("recruitee:sauber") == {"1": "active"}
    web.sync_at(NOW + timedelta(hours=8))
    assert _statuses("recruitee:sauber") == {"1": "closed"}


def test_a_board_that_is_down_for_days_closes_nothing_and_expires_after_a_month(web, two_boards):
    web.answers = {"sauber": _offers(1), "kaputt": _offers(3)}
    web.sync_at()
    web.answers["kaputt"] = httpx.Response(503)
    web.sync_at(NOW + timedelta(days=10))
    assert _statuses("recruitee:kaputt") == {"3": "active"}
    web.sync_at(NOW + timedelta(days=31))
    assert _statuses("recruitee:kaputt") == {"3": "expired"}


def test_a_board_that_is_switched_off_disappears_at_once(web, two_boards, monkeypatch):
    web.answers = {"sauber": _offers(1), "kaputt": _offers(3)}
    web.sync_at()
    monkeypatch.setenv("JOB_BOARDS_OFF", "recruitee:sauber")
    web.asked.clear()
    web.sync_at(NOW + timedelta(hours=4))
    assert web.hosts() == ["kaputt.recruitee.com"]
    assert _statuses("recruitee:sauber") == {"1": "expired"}
    assert _statuses("recruitee:kaputt") == {"3": "active"}


def test_recruitee_needs_a_token_from_february_2027_on(web, two_boards, monkeypatch):
    monkeypatch.setenv("RECRUITEE_TOKENS", "kaputt:very-secret-token")
    web.answers = {"sauber": _offers(1), "kaputt": _offers(3)}
    before = datetime(2027, 2, 9, 23, tzinfo=timezone.utc)
    web.sync_at(before)
    tokens = {request.url.host: request.headers.get("X-Careers-Sites-Token") for request in web.asked}
    assert tokens == {"sauber.recruitee.com": None, "kaputt.recruitee.com": "very-secret-token"}

    web.asked.clear()
    result = web.sync_at(before + timedelta(hours=6))
    assert web.hosts() == ["kaputt.recruitee.com"]
    assert "error" not in result["providers"]["recruitee"]
    assert _statuses("recruitee:sauber") == {"1": "active"}
    # Nobody knows whether it is filled, so it leaves the list as "expired" and not as "closed".
    web.sync_at(before + timedelta(hours=73))
    assert _statuses("recruitee:sauber") == {"1": "expired"}
    assert _statuses("recruitee:kaputt") == {"3": "active"}


def test_a_token_does_not_follow_a_redirect(web, two_boards, monkeypatch, caplog):
    monkeypatch.setenv("RECRUITEE_TOKENS", "sauber:very-secret-token")
    web.answers = {
        "sauber.recruitee.com": httpx.Response(302, headers={"Location": "https://elsewhere.example/very-secret-token"}),
        "kaputt": _offers(3),
    }
    web.sync_at()
    assert "elsewhere.example" not in web.hosts()
    assert "very-secret-token" not in caplog.text
    with SessionLocal() as db:
        assert "very-secret-token" not in " ".join(row.last_error or "" for row in db.query(JobProviderState))


def test_boards_are_asked_every_four_hours(web, two_boards):
    web.answers = {"recruitee.com": _offers(1)}
    for tick in range(9):
        web.sync_at(NOW + timedelta(minutes=30 * tick))
    assert len(web.asked) == 4  # two boards, at 8:00 and at 12:00


# ---------------------------------------------------------------- store


def _row(source: str = "recruitee:sauber", number: str = "1", **values) -> NormalizedJob:
    return NormalizedJob(
        **{
            "source": source,
            "source_job_id": number,
            "title": "Koch",
            "company": "Gasthaus AG",
            "location": "Bern",
            "apply_url": f"https://example.com/{source.replace(':', '-')}/{number}",
            **values,
        }
    )


def _store(*rows: NormalizedJob, at: datetime = NOW) -> list[str]:
    with SessionLocal() as db:
        _, created = jobs_aggregator._upsert_jobs(db, list(rows), at)
        db.commit()
        return [job.id for job in created]


@pytest.mark.parametrize("status", ["hidden", "rejected"])
def test_what_a_moderator_took_down_never_comes_back(status):
    [job_id] = _store(_row())
    _change(job_id, status=status)
    assert _store(_row(), _row("jooble", "77"), at=NOW + timedelta(days=1)) == []
    assert [job.status for job in _jobs()] == [status]


def test_the_better_copy_wins_and_no_second_one_is_stored():
    [job_id] = _store(_row("jooble", "77", description="Kurz …"))
    assert _store(_row("recruitee:sauber", "1", description="Der ganze Text")) == []
    _store(_row("jooble", "77", description="Kurz …"), at=NOW + timedelta(hours=6))
    [job] = _jobs()
    assert (job.id, job.source, job.description) == (job_id, "recruitee:sauber", "Der ganze Text")


def test_a_vacancy_closed_by_the_employer_is_not_reopened_by_a_job_site():
    [job_id] = _store(_row())
    _change(job_id, status="closed")
    assert _store(_row("jooble", "77"), at=NOW + timedelta(days=1)) == []
    assert [job.status for job in _jobs()] == ["closed"]
    # A month later the same words are a new vacancy.
    assert len(_store(_row("jooble", "78"), at=NOW + timedelta(days=31))) == 1


def test_one_employer_may_look_for_two_people():
    assert len(_store(_row(number="1"), _row(number="2"))) == 2


def test_a_vacancy_without_company_or_place_has_no_twin_by_title():
    assert len(_store(_row("jooble", "1", company=None), _row("adzuna", "2", company=None))) == 2


def test_a_job_of_a_sweezy_employer_is_never_changed_by_a_source():
    with SessionLocal() as db:
        user = UserService.create(db, email=f"boss_{uuid.uuid4().hex}@example.com", password="StrongPass1!")
        own = Job(
            source="sweezy",
            source_job_id=uuid.uuid4().hex,
            canonical_url="https://example.com/recruitee-sauber/1",
            apply_url="sweezy://jobs/apply",
            title="Unser Koch",
            employer_id=user.id,
            last_seen_at=NOW,
        )
        db.add(own)
        db.commit()
    _store(_row())
    assert sorted(job.title for job in _jobs()) == ["Koch", "Unser Koch"]


def test_long_values_fit_into_the_columns():
    """PostgreSQL refuses a text that is too long, SQLite does not."""
    offer = _offer(
        1,
        title="Reinigungskraft " * 40,
        company_name="Sauber " * 80,
        location="Bern, " * 90,
        employment_type_code="x" * 200,
        options_cv="y" * 200,
        salary={"min": "1" * 30, "currency": "CHFCHF"},
        careers_url="https://jobs.example.ch/o/" + "1" * 1100,
    )
    [row] = recruitee.parse([offer], Board("recruitee", "sauber", "sauber", "Sauber", "CH"))
    assert len(_store(row)) == 1


# ---------------------------------------------------------------- Adzuna


@pytest.fixture
def with_adzuna(monkeypatch):
    monkeypatch.setenv("ADZUNA_ENABLED", "1")
    monkeypatch.setenv("ADZUNA_APP_ID", "secret-app-id")
    monkeypatch.setenv("ADZUNA_APP_KEY", "secret-app-key")


def test_adzuna_stays_within_its_day_and_expires_when_switched_off(web, with_adzuna, monkeypatch):
    web.answers = {"api.adzuna.com": lambda _: httpx.Response(200, json={"results": [_ad(1)]})}
    for tick in range(48):
        web.sync_at(NOW.replace(hour=0) + timedelta(minutes=30 * tick))
    assert len(web.asked) == 24  # 3 countries, 2 pages, 4 times a day
    assert adzuna.live_cap() == 76
    assert _statuses("adzuna") == {"1": "active"}
    monkeypatch.setenv("ADZUNA_ENABLED", "0")
    web.sync_at(NOW + timedelta(days=1))
    assert _statuses("adzuna") == {"1": "expired"}


def test_a_refusal_of_adzuna_stops_the_day_without_showing_the_key(web, with_adzuna, caplog):
    web.answers = {"api.adzuna.com": httpx.Response(429)}
    result = web.sync_at()
    assert len(web.asked) == 1
    web.sync_at(NOW + timedelta(hours=7))
    assert len(web.asked) == 1
    with SessionLocal() as db:
        shown = " ".join(item.model_dump_json() for item in jobs_aggregator.provider_health(db, include_errors=True))
    for text in (json.dumps(result), shown, caplog.text):
        assert "secret-app" not in text


def test_a_search_asks_adzuna_once_in_six_hours_with_our_words_only(web, with_adzuna, monkeypatch):
    web.answers = {"api.adzuna.com": httpx.Response(200, json={"results": [_ad(1)]})}

    def search(q: str | None, place: str | None = None, *, allowed: bool = True, at: datetime = NOW) -> int:
        monkeypatch.setattr(base, "utcnow", lambda: at)
        web.asked.clear()
        with SessionLocal() as db:
            jobs_aggregator.refresh_from_adzuna(db, "DE", q, None, place, lambda: allowed)
        return len(web.asked)

    assert search("кельнер Köln, ich heisse Olena", allowed=False) == 0
    assert search("кельнер Köln, ich heisse Olena") == 1
    assert search("Kellner", "Köln") == 0  # the same question
    assert search("Kellner", "Köln", at=NOW + timedelta(hours=7)) == 1
    params = dict(web.asked[0].url.params)
    assert params["where"].lower() == "köln" and "Olena" not in str(params)
    assert search("Olena", "Musterweg 5") == 0  # nothing we know
    assert _statuses("adzuna") == {"1": "active"}


def test_the_search_leaves_the_regular_sync_its_share(web, with_adzuna, monkeypatch):
    monkeypatch.setenv("ADZUNA_DAILY_REQUESTS", "25")
    web.answers = {"api.adzuna.com": httpx.Response(200, json={"results": []})}
    with SessionLocal() as db:
        jobs_aggregator.refresh_from_adzuna(db, "DE", "Koch", None, None, lambda: True)
        jobs_aggregator.refresh_from_adzuna(db, "DE", "Kellner", None, None, lambda: True)
    assert len(web.asked) == 1


# ---------------------------------------------------------------- alerts


def test_one_push_per_alert_in_the_language_of_the_person(monkeypatch):
    monkeypatch.setattr(jobs_aggregator.settings, "PUSH_NOTIFICATIONS_ENABLED", True)
    with SessionLocal() as db:
        ids = {}
        for locale in ("uk", "de"):
            user = UserService.create(db, email=f"{locale}_{uuid.uuid4().hex}@example.com", password="StrongPass1!")
            ids[user.id] = locale
            db.add(NotificationPreference(user_id=user.id, locale=locale, timezone="Europe/Zurich"))
            db.add(JobAlert(user_id=user.id, name="Bern", keywords="водій Берн", country="CH", enabled=True))
        db.commit()
        rows = [_row(number=str(n), title=f"Chauffeur {n}", canton="BE") for n in range(3)]
        rows += [_row(number="9", title="Chauffeur", location="Genf"), _row("adzuna", "8", title="Chauffeur Kat. B")]
        _, created = jobs_aggregator._upsert_jobs(db, rows, NOW)
        assert jobs_aggregator._enqueue_alerts(db, created, NOW) == 2
        db.commit()
        pushes = {
            ids[row.recipient_id]: json.loads(row.payload_json)["aps"]["alert"]
            for row in db.query(NotificationOutbox).filter(NotificationOutbox.recipient_id.in_(ids))
        }
    assert pushes["uk"] == {"title": "Нові вакансії: Bern", "body": "Chauffeur 0 і ще 2"}
    assert pushes["de"] == {"title": "Neue Stellen: Bern", "body": "Chauffeur 0 und 2 weitere"}


# ---------------------------------------------------------------- old rows


def test_old_rows_get_the_new_columns_and_lose_the_middle_of_the_canton():
    with SessionLocal() as db:
        db.add(
            Job(
                source="jooble",
                source_job_id="old",
                canonical_url="https://example.com/old",
                apply_url="https://example.com/old",
                title="Reinigungskraft",
                description="Deutsch mindestens B1. Führerschein B.",
                latitude=46.9,
                longitude=7.4,
                last_seen_at=NOW,
            )
        )
        db.commit()
        assert jobs_aggregator._derive_old_rows(db) == 1
        assert jobs_aggregator._derive_old_rows(db) == 0
    [job] = _jobs()
    assert (job.occupation, job.german_level, job.german_level_stated) == ("cleaning", "b1", True)
    assert "driving_b" in {row["code"] for row in job.requirement_codes}
    assert (job.latitude, job.longitude) == (None, None)


def test_an_ordinary_failure_of_one_step_does_not_stop_the_worker(monkeypatch, caplog):
    done = []
    monkeypatch.setenv("JOBS_SYNC_ENABLED", "0")
    monkeypatch.setattr("backend.app.services.job_applications.tick", lambda db: done.append("clean-up"))
    monkeypatch.setattr(jobs_aggregator, "sync_jobs", lambda db: done.append("sync"))
    jobs_aggregator._tick()
    assert done == ["clean-up"]  # deleting personal data does not depend on the sync switch

    def broken(db) -> None:
        raise RuntimeError("no")

    async def sync(db) -> None:
        done.append("sync")

    monkeypatch.setenv("JOBS_SYNC_ENABLED", "1")
    monkeypatch.setattr("backend.app.services.job_applications.tick", broken)
    monkeypatch.setattr(jobs_aggregator, "sync_jobs", sync)
    jobs_aggregator._tick()
    assert done == ["clean-up", "sync"]
    assert "job_applications_tick_failed" in caplog.text
