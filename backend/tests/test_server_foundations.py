"""Things every screen leans on: repeated content, dates that come back, a server that stays up while a neighbour is down."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
import uuid

import pytest
from alembic.config import Config
from alembic.script import ScriptDirectory
from fastapi.testclient import TestClient
from sqlalchemy import event, select

from backend.app.core import readiness
from backend.app.core.database import SessionLocal, engine
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.analytics import AnalyticsEvent, AnalyticsSession
from backend.app.models.chat import ChatConversation, ChatMessage, ChatParticipant
from backend.app.models.news import News
from backend.app.models.swiss_moment import SwissMoment
from backend.app.core.config import Settings, get_settings
from backend.app.services.analytics_retention import remove_old_analytics
from backend.app.services.moments import current_window
from backend.app.services.moments_seed import _default_moments
from backend.app.services.users import UserService

client = TestClient(app)


def _moment(**changes) -> SwissMoment:
    values = dict(
        key=f"m_{uuid.uuid4().hex}", title="Tax return", description_md="Text", recurrence="yearly",
        starts_at=datetime(2026, 2, 1, tzinfo=timezone.utc), ends_at=datetime(2026, 2, 28, tzinfo=timezone.utc),
        audience_filters={}, cta_kind="link", cta_payload={"url": "https://example.com"}, priority=1, is_active=True, country_code="CH",
    )
    return SwissMoment(**(values | changes))


def test_yearly_and_quarterly_dates_come_back_by_themselves() -> None:
    starts, ends = current_window(_moment(), datetime(2028, 2, 28, 23, tzinfo=timezone.utc))
    assert (starts.year, starts.month) == (2028, 2)
    assert (ends.month, ends.day) == (2, 29)
    quarterly = _moment(recurrence="quarterly")
    starts, _ = current_window(quarterly, datetime(2026, 6, 10, tzinfo=timezone.utc))
    assert (starts.year, starts.month) == (2026, 8)
    once = _moment(recurrence="none")
    assert current_window(once, datetime(2028, 1, 1, tzinfo=timezone.utc))[0].year == 2026


@pytest.mark.parametrize("key", ["school_registration_de", "school_registration_at"])
def test_school_registration_is_open_in_january_when_it_was_added_in_january(key: str) -> None:
    spec = next(item for item in _default_moments(2027) if item["key"] == key)
    moment = _moment(starts_at=spec["starts_at"], ends_at=spec["ends_at"])
    january = datetime(2027, 1, 15, tzinfo=timezone.utc)
    starts, ends = current_window(moment, january)
    assert starts < january < ends
    assert current_window(moment, datetime(2027, 6, 1, tzinfo=timezone.utc))[0].year == 2027


def test_old_yearly_moment_is_listed_for_its_country_only() -> None:
    now = datetime.now(timezone.utc)
    row = _moment(
        country_code="DE", starts_at=(now - timedelta(days=730 + 5)), ends_at=(now - timedelta(days=730 - 5)), priority=9
    )
    with SessionLocal() as db:
        db.add(row)
        db.commit()
        key = row.key
    german = {item["key"]: item for item in client.get("/api/v1/moments", params={"country_code": "DE"}).json()}
    assert datetime.fromisoformat(german[key]["ends_at"].replace("Z", "+00:00")).year in {now.year, now.year + 1}
    # Version 2.5 does not send a country.
    assert key not in {item["key"] for item in client.get("/api/v1/moments/").json()}
    assert client.get("/api/v1/moments", params={"country_code": "FR"}).status_code == 422


def test_unchanged_content_is_not_sent_again_and_no_slash_is_no_redirect() -> None:
    first = client.get("/api/v1/news", follow_redirects=False)
    assert first.status_code == 200
    again = client.get("/api/v1/news", headers={"If-None-Match": first.headers["etag"]})
    assert (again.status_code, again.content) == (304, b"")
    with SessionLocal() as db:
        db.add(News(
            id=str(uuid.uuid4()),
            title=f"News {uuid.uuid4().hex}", summary="Summary", url=f"https://example.com/{uuid.uuid4().hex}",
            source="Test", language="uk", published_at=datetime.now(timezone.utc).replace(tzinfo=None), status="published",
        ))
        db.commit()
    changed = client.get("/api/v1/news/", headers={"If-None-Match": first.headers["etag"]})
    assert changed.status_code == 200
    assert changed.headers["etag"] != first.headers["etag"]
    assert client.get("/api/v1/news", params={"limit": 100_000}).status_code == 200


def test_the_old_server_stays_ready_while_the_next_version_migrates(monkeypatch) -> None:
    class Context:
        heads: tuple[str, ...] = ()

        def get_current_heads(self):
            return self.heads

    context = Context()
    monkeypatch.setattr(readiness.MigrationContext, "configure", lambda _connection: context)
    heads, known = readiness._revisions()
    context.heads = ("9999_not_known_here",)
    readiness.database_readiness()
    context.heads = (next(iter(known - heads)),)
    with pytest.raises(RuntimeError):
        readiness.database_readiness()


def test_there_is_one_newest_migration() -> None:
    config = Config(str(readiness.ALEMBIC_CONFIG))
    config.set_main_option("script_location", str(readiness.ALEMBIC_SCRIPTS))
    assert ScriptDirectory.from_config(config).get_heads() == ["0055_moment_country"]


def _person() -> tuple[str, dict[str, str]]:
    with SessionLocal() as db:
        user = UserService.create(db, email=f"base_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True)
        return user.id, {"Authorization": f"Bearer {create_access_token(subject=user.id)}"}


def _chat(owner: str, other: str, *, unread: int) -> None:
    with SessionLocal() as db:
        row = ChatConversation(
            buyer_id=other, seller_id=owner, listing_type="service", listing_title="Help", seller_name="Shop",
            last_message_at=datetime.now(timezone.utc),
        )
        db.add(row)
        db.flush()
        read_at = datetime.now(timezone.utc) - timedelta(hours=1)
        db.add_all([
            ChatParticipant(conversation_id=row.id, user_id=owner, last_read_at=read_at),
            ChatParticipant(conversation_id=row.id, user_id=other),
        ])
        for number in range(unread + 1):
            db.add(ChatMessage(
                conversation_id=row.id, sender_id=other, client_message_id=uuid.uuid4().hex, body="Hi",
                created_at=read_at + timedelta(minutes=number * 5 - 1),
            ))
        db.commit()


def test_the_list_of_chats_costs_the_same_for_one_and_for_many() -> None:
    owner, headers = _person()
    statements: list[str] = []

    def count(_conn, _cursor, statement, *_):
        statements.append(statement)

    def load() -> tuple[int, dict]:
        statements.clear()
        event.listen(engine, "before_cursor_execute", count)
        try:
            page = client.get("/api/v1/chat/conversations", headers=headers).json()
        finally:
            event.remove(engine, "before_cursor_execute", count)
        return len(statements), page

    _chat(owner, _person()[0], unread=1)
    alone, _ = load()
    for unread in (2, 0, 3):
        _chat(owner, _person()[0], unread=unread)
    many, page = load()
    assert many == alone
    assert sorted(item["unread_count"] for item in page["items"]) == [0, 1, 2, 3]
    assert client.get("/api/v1/chat/conversations/unread-count", headers=headers).json() == {"count": 6}


def test_an_empty_retention_setting_keeps_everything(monkeypatch) -> None:
    monkeypatch.setenv("ANALYTICS_RETENTION_DAYS", "")
    assert Settings(_env_file=None).ANALYTICS_RETENTION_DAYS is None


def test_old_statistics_go_only_when_the_owner_wants_it(monkeypatch) -> None:
    old = datetime.now(timezone.utc) - timedelta(days=500)
    with SessionLocal() as db:
        for moment in (old, datetime.now(timezone.utc)):
            session = AnalyticsSession(client_session_id=uuid.uuid4().hex, guest_id="old", started_at=moment, last_seen_at=moment)
            db.add(session)
            db.flush()
            db.add(AnalyticsEvent(
                id=uuid.uuid4().hex, session_id=session.id, guest_id="retention-test", occurred_at=moment, source="t", event_type="x",
            ))
        db.commit()
    assert remove_old_analytics() == 0
    monkeypatch.setattr(get_settings(), "ANALYTICS_RETENTION_DAYS", 400)
    assert remove_old_analytics() >= 2
    with SessionLocal() as db:
        left = db.scalars(select(AnalyticsEvent).where(AnalyticsEvent.guest_id == "retention-test")).all()
        assert len(left) == 1
