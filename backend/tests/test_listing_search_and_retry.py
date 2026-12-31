"""Words in the lists of the market and of events, and a form that is on its way twice at the same moment."""

from __future__ import annotations

import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event

from backend.app.core.database import SessionLocal, engine
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.event_listing import EventListing
from backend.app.models.marketplace import ServiceListing
from backend.app.services.users import UserService

client = TestClient(app)
MODELS = {"marketplace": ServiceListing, "events": EventListing}


def _headers() -> dict[str, str]:
    with SessionLocal() as db:
        user = UserService.create(
            db, email=f"words_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True
        )
        return {"Authorization": f"Bearer {create_access_token(subject=user.id)}"}


def _form(path: str, title: str = "One form", description: str = "Long enough for the description.", **changes) -> dict:
    form = {"title": title, "description": description, "canton": "ZH", "contact_type": "email", "contact_value": "a@example.test"}
    if path == "marketplace":
        form |= {"listing_type": "service", "category": "other", "author_name": "Owner", "image_urls": []}
    else:
        form |= {"category": "community", "city": "Winterthur", "starts_at": "2099-05-01T18:00:00Z", "organizer_name": "Owner"}
    return form | changes


def _publish(path: str, **values) -> str:
    created = client.post(f"/api/v1/{path}/", headers=_headers(), json=_form(path, **values))
    assert created.status_code == 201, created.text
    with SessionLocal() as db:
        db.get(MODELS[path], created.json()["id"]).status = "approved"
        db.commit()
    return created.json()["id"]


def _found(path: str, search: str, **params) -> tuple[set[str], dict]:
    page = client.get(f"/api/v1/{path}/", params={"search": search, **params})
    assert page.status_code == 200, page.text
    return {item["id"] for item in page.json()["items"]}, page.json()


@pytest.mark.parametrize("path", MODELS)
def test_every_word_has_to_be_somewhere(path: str) -> None:
    mark = f"w{uuid.uuid4().hex}"
    first = _publish(path, title=f"Piano lessons {mark}", description="For children and for adults.")
    second = _publish(path, title=f"Guitar lessons {mark}", description="For children only, at home.")
    assert _found(path, f"{mark.upper()}  lessons")[0] == {first, second}
    assert _found(path, f"adults {mark} PIANO")[0] == {first}
    assert _found(path, f"{mark} piano guitar")[0] == set()
    # The numbers are those of the filtered list.
    items, page = _found(path, mark, per_page=1)
    assert (len(items), page["total"], page["pages"]) == (1, 2, 2)


@pytest.mark.parametrize("path", MODELS)
def test_signs_of_the_database_are_plain_text(path: str) -> None:
    mark = f"w{uuid.uuid4().hex}"
    sale = _publish(path, title=f"Now 50% off {mark}")
    other = _publish(path, title=f"Now 500 off {mark}")
    assert _found(path, f"{mark} 50%")[0] == {sale}
    assert _found(path, f"{mark} n_w")[0] == set()
    assert _found(path, f"{mark} /")[0] == set()
    assert _found(path, f"{mark}\x00 ")[0] == {sale, other}
    assert client.get(f"/api/v1/{path}/", params={"search": "x" * 81}).status_code == 422


def test_names_and_places_are_searched_too() -> None:
    mark = f"w{uuid.uuid4().hex}"
    listing = _publish("marketplace", author_name=f"Studio {mark}")
    assert _found("marketplace", mark)[0] == {listing}
    organizer = _publish("events", organizer_name=f"Club {mark}")
    city = _publish("events", city=f"Town {mark}")
    venue = _publish("events", venue_name=f"Hall {mark}")
    assert _found("events", mark)[0] == {organizer, city, venue}


@pytest.mark.parametrize(
    ("path", "already", "moment"),
    [
        ("marketplace", 0, "INSERT INTO "),
        ("events", 0, "INSERT INTO "),
        # The other try takes the last free place after this one has looked for it.
        ("marketplace", 2, "SELECT count(*) AS count_1 \nFROM service_listings"),
    ],
)
def test_two_tries_at_the_same_moment_give_one(path: str, already: int, moment: str) -> None:
    headers = _headers()
    for _ in range(already):
        assert client.post(f"/api/v1/{path}/", headers=headers, json=_form(path)).status_code == 201
    key = {"Idempotency-Key": str(uuid.uuid4()).upper()}
    other_tries = []

    def send():
        return client.post(f"/api/v1/{path}/", headers=headers | key, json=_form(path))

    def overtake(_conn, _cursor, statement, *_):
        if not other_tries and statement.startswith(moment):
            other_tries.append(None)
            other_tries[0] = send()

    event.listen(engine, "before_cursor_execute", overtake)
    try:
        answer = send()
    finally:
        event.remove(engine, "before_cursor_execute", overtake)
    assert other_tries, "The other try has to come in between"
    assert (answer.status_code, other_tries[0].status_code) == (201, 201), answer.text
    assert answer.json()["id"] == other_tries[0].json()["id"]
    assert len(client.get(f"/api/v1/{path}/my", headers=headers).json()) == already + 1


def test_a_repeated_form_is_answered_before_the_free_limit() -> None:
    headers, key = _headers(), {"Idempotency-Key": str(uuid.uuid4())}
    first = client.post("/api/v1/marketplace/", headers=headers | key, json=_form("marketplace"))
    for _ in range(2):
        assert client.post("/api/v1/marketplace/", headers=headers, json=_form("marketplace")).status_code == 201
    assert client.post("/api/v1/marketplace/", headers=headers, json=_form("marketplace")).status_code == 402
    again = client.post("/api/v1/marketplace/", headers=headers | key, json=_form("marketplace"))
    assert (again.status_code, again.json()["id"]) == (201, first.json()["id"])
