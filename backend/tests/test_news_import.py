"""News from outside: pictures can be opened, and the work of an editor is not undone."""

from __future__ import annotations

import uuid

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from backend.app.core.config import get_settings
from backend.app.core.database import SessionLocal
from backend.app.main import app
from backend.app.models.news import News
from backend.app.services import rss_importer
from backend.app.services.rss_importer import RSSImporter

PICTURE = b"\xff\xd8\xff\xe0" + b"0" * 64


@pytest.fixture
def feed(monkeypatch, tmp_path) -> dict:
    article = f"https://news.example/{uuid.uuid4().hex}"
    state = {"article": article, "title": "First title", "pictures": 0}

    def text(_client, _url, **_):
        return (
            f"""<?xml version="1.0"?><rss version="2.0"><channel><title>Paper</title><item><title>{state["title"]}</title>
            <link>{article}</link><pubDate>Tue, 01 Dec 2026 08:00:00 GMT</pubDate>
            <enclosure url="https://news.example/a.jpg" type="image/jpeg" length="1"/></item></channel></rss>""",
            "https://news.example/feed",
        )

    def picture(_client, _url, **_):
        state["pictures"] += 1
        return PICTURE, "image/jpeg"

    monkeypatch.setattr(rss_importer, "validate_public_http_url", lambda url: url)
    monkeypatch.setattr(rss_importer, "fetch_public_url", text)
    monkeypatch.setattr(rss_importer, "fetch_public_bytes", picture)
    monkeypatch.setattr(get_settings(), "MEDIA_LOCAL_DIR", str(tmp_path))
    return state


def _import(feed: dict) -> News:
    with SessionLocal() as db:
        RSSImporter.import_from_url(db, "https://news.example/feed", status="published")
        return db.scalars(select(News).where(News.url == feed["article"])).one()


def test_an_imported_picture_opens_and_is_loaded_once(feed) -> None:
    news = _import(feed)
    answer = TestClient(app).get(news.image_url)
    assert (answer.status_code, answer.content) == (200, PICTURE)
    assert "immutable" in answer.headers["cache-control"]
    assert _import(feed).image_url == news.image_url
    assert feed["pictures"] == 1


def test_a_new_import_does_not_publish_what_an_editor_took_down(feed) -> None:
    news_id = _import(feed).id
    with SessionLocal() as db:
        db.get(News, news_id).status = "archived"
        db.commit()
    feed["title"] = "Corrected title"
    again = _import(feed)
    assert (again.status, again.title) == ("archived", "Corrected title")


@pytest.mark.parametrize("encoding", ["windows-1251", "ISO-8859-1", "UTF-8"])
def test_letters_survive_whatever_encoding_the_feed_names(encoding: str) -> None:
    # The text has been read already, so what the feed says about its bytes is no longer true.
    text = f"""<?xml version="1.0" encoding="{encoding}"?><rss version="2.0"><channel><title>T</title>
    <item><title>Zürich і Київ</title><link>https://news.example/a</link></item></channel></rss>"""
    assert rss_importer._parse(text).entries[0].title == "Zürich і Київ"
