"""Search, catalog, match and favourites of the stored vacancies. No provider is called."""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from backend.app.core.database import SessionLocal
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.job import Job, JobApplication, JobProviderState
from backend.app.services import jobs_aggregator, jobs_catalog
from backend.app.services.job_sources.text import derive
from backend.app.services.job_sources.words import occupations
from backend.app.services.jobs_catalog import matches_search, understand
from backend.app.services.users import UserService

client = TestClient(app)
SEARCH = "/api/v1/jobs/search"


@pytest.fixture(autouse=True)
def clean(monkeypatch):
    for name in ("JOB_BOARDS_ENABLED", "ADZUNA_ENABLED", "JOOBLE_API_KEY", "JOB_IN_APP_APPLY_COUNTRIES"):
        monkeypatch.delenv(name, raising=False)

    def empty() -> None:
        with SessionLocal() as db:
            db.query(Job).delete()
            db.query(JobProviderState).delete()
            db.commit()

    empty()
    yield
    empty()


def _login() -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(
            db, email=f"search_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True
        )
        token = create_access_token(subject=user.id, is_admin=False, role=user.role)
        return {"Authorization": f"Bearer {token}"}, user.id


def _job(title: str, *, days_old: float = 0, **values) -> str:
    now = datetime.now(timezone.utc)
    number = uuid.uuid4().hex
    with SessionLocal() as db:
        job = Job(
            **{
                "source": "personio:muster",
                "source_job_id": number,
                "canonical_url": f"https://example.com/{number}",
                "apply_url": f"https://example.com/{number}",
                "title": title,
                "company": "Muster AG",
                "country": "CH",
                "status": "active",
                "last_seen_at": now,
                "posted_at": now - timedelta(days=days_old),
                **values,
            }
        )
        derive(job)
        db.add(job)
        db.commit()
        return job.id


def _titles(**params) -> list[str]:
    response = client.get(SEARCH, params=params)
    assert response.status_code == 200, response.text
    return [item["title"] for item in response.json()["items"]]


# ---------------------------------------------------------------- what somebody types


def test_a_ukrainian_search_finds_german_and_french_titles_in_the_right_town():
    _job("Chauffeur Kat. B (m/w/d)", location="Bern")
    _job("Chauffeur-livreur", location="Berne")
    _job("Chauffeur", location="Zürich")
    _job("Pflegehelferin", location="Bern")
    assert sorted(_titles(q="водій Берн")) == ["Chauffeur Kat. B (m/w/d)", "Chauffeur-livreur"]
    assert _titles(q="водій", place="Цюрих") == ["Chauffeur"]


def test_a_place_is_a_whole_word_or_the_region():
    _job("A", location="Wil SG")
    _job("B", location="Wilderswil")
    _job("C", location="8400 Winterthur")
    _job("D", location="Basel-Stadt, Basel")
    _job("E", location="Rorbas (Zürich)")
    assert _titles(place="Wil") == ["A"]
    assert sorted(_titles(place="Kanton Zürich")) == ["C", "E"]
    assert _titles(place="Basel") == ["D"]
    assert _titles(place="100%") == []


def test_all_other_words_must_appear_somewhere():
    _job("Verkäuferin", company="Migros", description="Du arbeitest am Samstag.")
    _job("Verkäuferin", company="Coop")
    assert len(_titles(q="Verkäuferin")) == 2
    assert len(_titles(q="Verkauf Migros Samstag")) == 1
    assert _titles(q="Verkauf Migros Sonntag") == []


@pytest.mark.parametrize("text", ["%", "_", "' OR 1=1 --", "\\", "a" * 300, "((((", "%%%_"])
def test_strange_searches_are_only_words(text):
    _job("Koch")
    assert client.get(SEARCH, params={"q": text, "place": text[:80]}).status_code == 200


def test_the_order_is_title_then_profession_then_the_rest():
    _job("Küchenhilfe", days_old=5, description="Du hilfst dem Koch.")
    _job("Koch", days_old=9)
    _job("Köchin", days_old=1)
    _job("Souschef", days_old=2)
    ids = _titles(q="Koch")
    assert ids[0] == "Koch" and set(ids[1:]) <= {"Köchin", "Souschef", "Küchenhilfe"}
    assert _titles(q="Koch", sort="newest")[0] == "Köchin"
    assert _titles()[0] == "Köchin"


def test_at_most_two_paid_vacancies_stand_on_top():
    for number in range(4):
        _job(f"Paid {number}", days_old=10 + number, is_promoted=True)
    _job("New", days_old=0)
    _job("Old", days_old=11.5)
    assert _titles() == ["Paid 0", "Paid 1", "New", "Old", "Paid 2", "Paid 3"]
    # The same order over several pages: nothing twice, nothing lost.
    pages = [title for page in (1, 2, 3) for title in _titles(page=page, per_page=2)]
    assert pages == _titles()


# ---------------------------------------------------------------- filters


def test_german_filter_keeps_what_says_nothing_and_shows_the_stated_first():
    _job("Says nothing", days_old=0)
    _job("A2", days_old=3, description="Deutsch mindestens A2")
    _job("B2", days_old=1, description="Deutsch mindestens B2")
    assert _titles(german_max="b1") == ["A2", "Says nothing"]
    assert _titles(german_max="b2") == ["B2", "A2", "Says nothing"]
    assert client.get(SEARCH, params={"german_max": "b3"}).status_code == 422


def test_workload_filter_understands_every_source():
    _job("fulltime", employment_type="fulltime_permanent")
    _job("part", employment_type="part-time")
    _job("percent", workload_min=40, workload_max=60)
    _job("range", workload_min=80, workload_max=100, employment_type="permanent")
    _job("Minijob im Lager")
    _job("only permanent", employment_type="permanent")
    assert sorted(_titles(workload="part")) == ["part", "percent"]
    assert sorted(_titles(workload="full")) == ["fulltime", "only permanent", "range"]
    assert _titles(workload="mini") == ["Minijob im Lager"]


def test_filters_for_the_way_to_apply_age_and_profession():
    _job("Koch", days_old=1, description="Bewerbung an jobs@muster.ch")
    _job("Kellner", days_old=20)
    assert _titles(apply_kind="email") == ["Koch"]
    assert _titles(posted_within=7) == ["Koch"]
    assert _titles(occupation="waiter") == ["Kellner"]
    assert client.get(SEARCH, params={"occupation": "astronaut"}).status_code == 422
    assert client.get(SEARCH, params={"posted_within": 61}).status_code == 422
    assert client.get(SEARCH, params={"place": "x" * 81}).status_code == 422


# ---------------------------------------------------------------- the answer


def test_an_item_carries_the_new_fields():
    _job(
        "Pflegehelferin SRK",
        description="Deutsch mindestens B1.\nFührerschein Kat. B von Vorteil.\nBewerbung: jobs@muster.ch",
        apply_documents={"cv": "required", "questions": 2},
    )
    item = client.get(SEARCH).json()["items"][0]
    assert (item["occupation"], item["german_level"], item["german_level_stated"]) == ("care", "b1", True)
    assert (item["apply_email"], item["apply_documents"]["questions"]) == ("jobs@muster.ch", 2)
    assert item["has_full_text"] is True and item["apply_open"] is None
    assert item["attribution"] == {"name": "Muster AG", "url": item["url"], "style": "text"}
    licence = next(row for row in item["requirements"] if row["code"] == "driving_b")
    assert licence["kind"] == "document" and licence["wish"] is True and licence["words"]
    assert licence["uk"] and licence["en"] and licence["de"]


@pytest.mark.parametrize(
    "source, country, url, expected",
    [
        ("adzuna", "AT", "https://www.adzuna.at/land/ad/1", ("Adzuna", "https://www.adzuna.at", "badge")),
        ("jooble", "CH", "https://ch.jooble.org/desc/1", ("Jooble", "https://ch.jooble.org", "text")),
        ("jooble", "CH", "https://de.jooble.org/desc/1", ("Jooble", "https://de.jooble.org", "text")),
        ("jooble", "AT", "https://jooble.org.evil.example/1", ("Jooble", "https://at.jooble.org", "text")),
    ],
)
def test_every_source_is_named(source, country, url, expected):
    _job("Koch", source=source, country=country, apply_url=url)
    item = client.get(SEARCH, params={"country": country, "client": 2}).json()["items"][0]
    assert tuple(item["attribution"].values()) == expected
    assert item["has_full_text"] is False


def test_adzuna_is_hidden_from_an_app_without_its_label():
    _job("Koch", source="adzuna")
    old = client.get(SEARCH).json()
    assert (old["items"], old["total"], old["sources"]) == ([], 0, {})
    new = client.get(SEARCH, params={"client": 2}).json()
    assert (new["total"], new["sources"]) == (1, {"adzuna": 1})
    headers, _ = _login()
    body = {"desired_position": "Koch", "country": "CH"}
    assert client.post("/api/v1/jobs/match", headers=headers, json=body).json()["items"] == []
    assert len(client.post("/api/v1/jobs/match", headers=headers, json={**body, "client": 2}).json()["items"]) == 1


def test_no_hits_is_not_an_outage():
    assert client.get(SEARCH).json()["catalog_status"] == "source_unavailable"
    _job("Koch")
    assert client.get(SEARCH, params={"q": "Astronaut"}).json()["catalog_status"] == "empty"
    assert client.get(SEARCH).json()["catalog_status"] == "ready"
    # Another country is still without any vacancy.
    assert client.get(SEARCH, params={"country": "AT"}).json()["catalog_status"] == "source_unavailable"


def test_the_public_answer_never_shows_errors_or_budgets():
    with SessionLocal() as db:
        db.add(JobProviderState(provider="jooble", status="error", last_error="secret detail", configured=True))
        db.commit()
    text = client.get(SEARCH).text + client.get("/api/v1/jobs/sources").text
    assert "secret detail" not in text
    assert client.get("/api/v1/admin/jobs/sources").status_code in {401, 403}


def test_links_to_the_portals_carry_the_search():
    links = {row["title"]: row["url"] for row in client.get(SEARCH, params={"q": "водій Берн"}).json()["outside_links"]}
    assert links["jobs.ch"] == "https://www.jobs.ch/de/stellenangebote/?term=Fahrer&location=Bern"
    links = client.get(SEARCH, params={"q": "a&b=c /../ ?x#y", "country": "AT"}).json()["outside_links"]
    for row in links:
        assert row["url"].startswith("https://") and "a&b" not in row["url"] and "/../" not in row["url"]
    titles = {row["title"] for row in client.get(SEARCH, params={"country": "DE"}).json()["outside_links"]}
    assert titles == {"Bundesagentur für Arbeit", "EURES"}


def test_the_search_is_limited_per_address():
    codes = [client.get(SEARCH).status_code for _ in range(61)]
    assert codes[:60] == [200] * 60 and codes[60] == 429


def test_the_catalog_is_public_and_cached():
    response = client.get("/api/v1/jobs/catalog")
    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "public, max-age=86400"
    body = response.json()
    assert [row["id"] for row in body["occupations"]] == [item.id for item in occupations()]
    assert all(row["icon"] and row["uk"] and row["en"] and row["de"] and row["words"] for row in body["occupations"])
    assert body["occupation_scored"] is False
    assert body["in_app_countries"] == []
    assert any("chef de rang" in row["words"] for row in body["exceptions"])


def test_a_search_asks_adzuna_only_for_the_new_app(monkeypatch):
    asked = []
    monkeypatch.setattr("backend.app.routers.jobs.refresh_from_adzuna", lambda *args: asked.append(args[1:5]))
    client.get(SEARCH, params={"q": "Koch"})
    client.get(SEARCH, params={"q": "Koch", "client": 2, "page": 2})
    assert asked == []
    client.get(SEARCH, params={"q": "Koch", "client": 2})
    assert asked == [("CH", "Koch", None, None)]


# ---------------------------------------------------------------- version 2.4

# What 2.4 sends and which keys it cannot do without (JobItem in APIClient.swift).
OLD_SEARCH = {
    "q": "Verkauf",
    "country": "CH",
    "canton": "ZH",
    "employment_type": "full",
    "no_experience": "true",
    "no_degree": "true",
    "min_salary": "4000",
    "page": "1",
    "per_page": "20",
}
OLD_KEYS = {
    "id", "source", "title", "company", "location", "canton", "url", "posted_at", "employment_type", "salary", "snippet",
    "description", "country", "workplace_type", "workload_min", "workload_max", "salary_min", "salary_max",
    "salary_currency", "salary_period", "languages", "skills", "permit_requirements", "experience_level",
    "no_experience_required", "degree_required", "recognition_required", "latitude", "longitude", "is_verified",
    "is_promoted", "can_message", "status", "freshness", "expires_at",
}  # fmt: skip


def test_a_request_of_version_24_still_gets_its_answer():
    headers, _ = _login()
    _job(
        "Verkäuferin 100%",
        location="Zürich",
        employment_type="full",
        description="Quereinsteiger willkommen, auch ohne Erfahrung.",
        salary_min=4200,
        salary_max=4800,
        degree_required=False,
    )
    response = client.get(SEARCH, headers=headers, params=OLD_SEARCH)
    assert response.status_code == 200, response.text
    body = response.json()
    assert {"items", "total", "page", "per_page", "pages", "sources", "catalog_status", "is_stale", "providers"} <= set(body)
    [item] = body["items"]
    assert OLD_KEYS <= set(item)
    assert all(isinstance(item[key], str) and item[key] for key in ("id", "source", "title", "url"))
    assert all(isinstance(item[key], list) for key in ("languages", "skills", "permit_requirements"))
    assert body["catalog_status"] in {"ready", "stale", "empty", "source_unavailable"}


def test_match_of_version_24_keeps_its_shape():
    headers, _ = _login()
    _job("Koch", location="Zürich", description="Deutsch mindestens B1. Erfahrung in der Küche.")
    response = client.post(
        "/api/v1/jobs/match",
        headers=headers,
        json={
            "desired_position": "Кухар",
            "skills": ["Готую", "Führerschein B"],
            "country": "CH",
            "remote": False,
            "limit": 20,
            "canton": "ZH",
            "employment_type": "full",
            "experience_level": "junior",
        },
    )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["method"] == "explainable" and isinstance(body["profile_quality"], int)
    [item] = body["items"]
    assert isinstance(item["score"], int) and 0 <= item["score"] <= 100
    assert item["reasons"] and isinstance(item["missing"], list) and item["method"] == "explainable"


# ---------------------------------------------------------------- match


def _match(headers: dict[str, str], language: str = "uk", **profile) -> dict[str, dict]:
    response = client.post(
        "/api/v1/jobs/match", headers={**headers, "Accept-Language": language}, json={"country": "CH", **profile}
    )
    assert response.status_code == 200, response.text
    return {item["job"]["title"]: item for item in response.json()["items"]}


def test_match_calls_no_ai_and_says_what_is_missing(monkeypatch):
    monkeypatch.setattr(jobs_aggregator.settings, "OPENAI_API_KEY", "must-not-be-used")
    monkeypatch.setattr("openai.AsyncOpenAI", lambda **_: pytest.fail("no AI in the match"))
    headers, _ = _login()
    _job("Chauffeur Kat. B", description="Deutsch mindestens B2. Führerschein Kat. B zwingend.")
    _job("Chauffeur Hilfe", description="Keine Deutschkenntnisse nötig. Quereinsteiger willkommen.")
    _job("Pflegehelferin")
    profile = {"desired_position": "Chauffeur", "skills": ["Kochen"], "languages": ["de:a1"]}
    rows = _match(headers, **profile)
    assert set(rows) == {"Chauffeur Kat. B", "Chauffeur Hilfe"}
    hard = rows["Chauffeur Kat. B"]
    assert {"driving_b", "german"} <= set(hard["missing_codes"])
    assert "Німецька B2" in hard["missing"] and "Права кат. B" in hard["missing"]
    assert hard["score"] <= 49 < rows["Chauffeur Hilfe"]["score"]
    assert list(rows) == ["Chauffeur Hilfe", "Chauffeur Kat. B"]
    german = _match(headers, "de-CH,de;q=0.9", **profile)["Chauffeur Kat. B"]
    assert "Deutsch B2" in german["missing"] and len(german["missing"]) == len(german["missing_codes"])
    assert "German B2" in _match(headers, "en-GB", **profile)["Chauffeur Kat. B"]["missing"]


def test_match_gives_no_points_for_the_profession_before_the_gate(monkeypatch):
    headers, _ = _login()
    _job("Chauffeur", days_old=1)
    before = _match(headers, desired_position="водій")["Chauffeur"]
    assert "title" not in before["reason_codes"]
    literal = _match(headers, desired_position="Chauffeur")["Chauffeur"]
    assert "title" in literal["reason_codes"] and literal["score"] > before["score"]
    monkeypatch.setattr(jobs_catalog, "OCCUPATION_SCORED", True)
    assert _match(headers, desired_position="водій")["Chauffeur"]["score"] > before["score"]


def test_one_of_two_requirements_with_or_is_enough_and_a_wish_costs_nothing():
    headers, _ = _login()
    _job("Koch A", description="Abgeschlossene Ausbildung oder Studium. Excel von Vorteil.")
    row = _match(headers, desired_position="Koch", skills=["Teamarbeit"])["Koch A"]
    assert row["missing"] == []


# ---------------------------------------------------------------- alerts use the same words


@pytest.mark.parametrize(
    "keywords, title, location, expected",
    [
        ("водій Берн", "Chauffeur", "Bern", True),
        ("водій Берн", "Chauffeur", "Zürich", False),
        ("pflege zürich", "Pflegefachfrau", "8001 Zürich", True),
        ("Koch, Kellner", "Kellnerin", "Basel", True),
        ("Koch", "Pflegefachfrau", "Bern", False),
        ("робота", "Koch", "Bern", False),
    ],
)
def test_an_alert_means_the_same_as_the_search(keywords, title, location, expected):
    job_id = _job(title, location=location)
    with SessionLocal() as db:
        job = db.get(Job, job_id)
        assert matches_search(job, keywords) is expected
    if "," not in keywords and understand("CH", keywords).typed:
        assert (title in _titles(q=keywords)) is expected


# ---------------------------------------------------------------- favourites of 2.4


def test_favourites_of_the_old_app_appear_in_the_new_list():
    headers, user_id = _login()
    job_id = _job("Koch")
    payload = {"job_id": job_id, "source": "personio:muster", "title": "Koch", "url": "https://example.com/1"}

    def applications() -> list[dict]:
        return client.get("/api/v1/jobs/applications", headers=headers).json()

    assert client.post("/api/v1/jobs/favorites", headers=headers, json=payload).status_code == 201
    [row] = applications()
    assert (row["job_id"], row["status"], row["job_status"]) == (job_id, "saved", "active")
    assert client.delete(f"/api/v1/jobs/favorites/by-job/{job_id}", headers=headers).status_code == 204
    assert applications() == []

    # Once something was written, taking the heart away keeps it.
    client.post("/api/v1/jobs/favorites", headers=headers, json=payload)
    body = {"job_id": job_id, "status": "saved", "notes": "call them"}
    client.put(f"/api/v1/jobs/applications/{job_id}", headers=headers, json=body)
    client.delete(f"/api/v1/jobs/favorites/by-job/{job_id}", headers=headers)
    assert [row["notes"] for row in applications()] == ["call them"]
    with SessionLocal() as db:
        assert db.query(JobApplication).filter_by(user_id=user_id).count() == 1


def test_the_admin_sees_requests_and_boards(monkeypatch):
    monkeypatch.setenv("JOOBLE_API_KEY_DE", "secret-key-de")
    monkeypatch.setenv("JOB_BOARDS_ENABLED", "1")
    with SessionLocal() as db:
        admin = UserService.create(
            db,
            email=f"admin_{uuid.uuid4().hex}@example.com",
            password="StrongPass1!",
            is_superuser=True,
            role="admin",
            email_verified=True,
        )
        token = create_access_token(subject=admin.id, is_admin=True, role="admin")
    response = client.get("/api/v1/admin/jobs/sources", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 200, response.text
    rows = {row["provider"]: row for row in response.json()}
    assert (rows["jooble"]["requests_used"], rows["jooble"]["requests_cap"]) == (0, 96)
    assert rows["jooble"]["consecutive_failures"] == 0
    assert {"board", "company", "country", "count", "error"} <= set(rows["personio"]["boards"][0])
    assert "secret-key-de" not in json.dumps(rows)
