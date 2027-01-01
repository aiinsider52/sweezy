"""Photos and voice messages in the chat, over HTTP: who may send and read what, and what is left afterwards."""

from __future__ import annotations

import asyncio
import json
import os
import re
import subprocess
import sys
import threading
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event, func, inspect, select

from backend.app.core.config import get_settings
from backend.app.core.database import Base, SessionLocal, engine
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.audit_log import AuditLog
from backend.app.models.business import BusinessProfile
from backend.app.models.chat import ChatConversation, ChatMessage, ChatParticipant, NotificationOutbox
from backend.app.models.chat_media import ChatMedia, ChatMediaFile
from backend.app.models.incident import Incident
from backend.app.models.marketplace import ServiceListing
from backend.app.models.moderation import ModerationCase
from backend.app.models.notification import NotificationPreference
from backend.app.models.user import User
from backend.app.routers import chat_media as media_router
from backend.app.services import business_receptionist, chat_media, chat_media_photo
from backend.app.services.chat_realtime import chat_realtime
from backend.app.services.users import UserService

from .chat_media_samples import HOSTILE_PHOTOS, HOSTILE_VOICES, adts, jpeg, jpeg_with_gps

client = TestClient(app, raise_server_exceptions=False)
API = "/api/v1/chat"
WAVE = "0123456789abcdef" * 3
PHOTO, VOICE = jpeg((320, 240)), adts(288, payload=40)


@pytest.fixture(scope="module", autouse=True)
def decoder():
    chat_media_photo.protect_memory()
    assert chat_media_photo.self_test()


@pytest.fixture(autouse=True)
def switches(monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "CHAT_MEDIA_ENABLED", True)
    monkeypatch.setattr(settings, "PUSH_NOTIFICATIONS_ENABLED", True)
    monkeypatch.setattr(settings, "PUSH_SHOW_MESSAGE_PREVIEW", False)
    # Other tests of this run may have left media behind.
    with SessionLocal() as db:
        db.query(ChatMediaFile).delete()
        db.query(ChatMedia).delete()
        db.commit()
    return settings


@pytest.fixture
def events(monkeypatch) -> list[tuple[str, dict]]:
    seen: list[tuple[str, dict]] = []

    async def publish(user_id: str, payload: dict) -> None:
        seen.append((user_id, payload))

    monkeypatch.setattr(chat_realtime, "publish", publish)
    return seen


class Person:
    def __init__(self, *, admin: bool = False, verified: bool = True, locale: str | None = None) -> None:
        with SessionLocal() as db:
            user = User(
                email=f"media_{uuid.uuid4().hex}@example.com", hashed_password="x", email_verified=verified,
                is_superuser=admin, role="admin" if admin else "viewer",
            )
            db.add(user)
            db.flush()
            if locale:
                db.add(NotificationPreference(user_id=user.id, locale=locale))
            db.commit()
            self.id = user.id
            self.auth = {"Authorization": f"Bearer {create_access_token(subject=user.id, is_admin=admin, role=user.role)}"}


class Chat:
    """`buyer` writes first. By default both have already written a word."""

    def __init__(self, kind: str = "service", *, answered: bool = True, seller: Person | None = None, buyer: Person | None = None, listing_id: str | None = None) -> None:
        self.buyer, self.seller = buyer or Person(), seller or Person()
        with SessionLocal() as db:
            row = ChatConversation(
                buyer_id=self.buyer.id, seller_id=self.seller.id, listing_type=kind, listing_title="Umzug",
                seller_name="Owner", listing_id=listing_id,
            )
            db.add(row)
            db.flush()
            db.add_all(ChatParticipant(conversation_id=row.id, user_id=person.id) for person in (self.buyer, self.seller))
            db.commit()
            self.id = row.id
        if answered:
            self.write(self.buyer)
            self.write(self.seller)

    def write(self, person: Person, kind: str = "text", minutes_ago: float = 5) -> str:
        with SessionLocal() as db:
            row = ChatMessage(
                conversation_id=self.id, sender_id=person.id, client_message_id=str(uuid.uuid4()), kind=kind,
                body="Hallo", created_at=datetime.now(timezone.utc) - timedelta(minutes=minutes_ago),
            )
            db.add(row)
            db.commit()
            return row.id

    def send(self, person: Person | None = None, kind: str = "photo", data: bytes | None = None, *, key: str | None = None, name: str = "a.jpg", content_type: str = "image/jpeg", **fields):
        form = {"client_message_id": key or str(uuid.uuid4()), "kind": kind}
        if kind == "voice":
            form["waveform"] = WAVE
        form.update(fields)
        data = (PHOTO if kind == "photo" else VOICE) if data is None else data
        return client.post(
            f"{API}/conversations/{self.id}/media", headers=(person or self.buyer).auth, data=form,
            files={"file": (name, data, content_type)},
        )

    def sent(self, person: Person | None = None, kind: str = "photo", **fields) -> dict:
        response = self.send(person, kind, **fields)
        assert response.status_code == 201, response.text
        return response.json()

    def view(self, person: Person) -> dict:
        response = client.get(f"{API}/conversations/{self.id}", headers=person.auth)
        assert response.status_code == 200, response.text
        return response.json()

    def messages(self, person: Person) -> list[dict]:
        response = client.get(f"{API}/conversations/{self.id}/messages", headers=person.auth)
        assert response.status_code == 200, response.text
        return response.json()["items"]


def load(message: dict | str, variant: str, person: Person):
    message_id = message if isinstance(message, str) else message["id"]
    return client.get(f"{API}/messages/{message_id}/media/{variant}", headers=person.auth)


def take_back(message: dict, person: Person):
    return client.delete(f"{API}/messages/{message['id']}/media", headers=person.auth)


def report(message: dict, person: Person, reason: str = "sexual"):
    return client.post(f"{API}/messages/{message['id']}/report", headers=person.auth, json={"reason": reason})


def evidence(message: dict, variant: str, admin: Person):
    return client.get(f"/api/v1/admin/chat/messages/{message['id']}/media/{variant}", headers=admin.auth)


def code(response) -> tuple[int, str | None]:
    detail = response.json().get("detail")
    return response.status_code, detail.get("code") if isinstance(detail, dict) else None


def count(table, *where) -> int:
    with SessionLocal() as db:
        return db.scalar(select(func.count()).select_from(table).where(*where))


def change(table, key: str, **values) -> None:
    with SessionLocal() as db:
        row = db.get(table, key)
        for name, value in values.items():
            setattr(row, name, value)
        db.commit()


def ago(**time) -> datetime:
    return datetime.now(timezone.utc) - timedelta(**time)


# From sending to reading


def test_photo_from_sending_to_reading(events) -> None:
    chat = Chat()
    sent = chat.sent(data=jpeg_with_gps(), caption="  Ось подряпина \r\n")
    assert sent["kind"] == "text"
    assert sent["body"] == "Фото: Ось подряпина\nОнови Sweezy, щоб його побачити."
    media = sent["media"]
    assert set(media) == {
        "kind", "caption", "width", "height", "tone", "duration_ms", "waveform", "played_at", "removed",
    }
    assert (media["kind"], media["caption"], media["width"], media["height"]) == ("photo", "Ось подряпина", 800, 600)
    assert len(media["tone"]) == 6 and media["removed"] is False
    assert media["duration_ms"] is media["waveform"] is media["played_at"] is None

    for person in (chat.buyer, chat.seller):
        assert chat.messages(person)[-1]["media"] == media
        for variant in ("thumb", "full"):
            response = load(sent, variant, person)
            assert response.status_code == 200
            assert response.content[:3] == b"\xff\xd8\xff"
            assert b"Exif" not in response.content and b"Secret" not in response.content
            assert {
                name: response.headers.get(name)
                for name in (
                    "content-type", "content-length", "x-content-type-options", "content-disposition",
                    "content-security-policy", "cross-origin-resource-policy", "cache-control",
                )
            } == {
                "content-type": "image/jpeg",
                "content-length": str(len(response.content)),
                "x-content-type-options": "nosniff",
                "content-disposition": 'attachment; filename="photo.jpg"',
                "content-security-policy": "default-src 'none'; sandbox",
                "cross-origin-resource-policy": "same-origin",
                "cache-control": "private, no-store",
            }
    assert [load(sent, variant, chat.buyer).status_code for variant in ("audio", "..", "Full", "x")] == [404] * 4
    created = [payload for user_id, payload in events if payload["type"] == "message.created" and user_id == chat.seller.id]
    assert created[0]["message"]["media"] == media
    with SessionLocal() as db:
        row = db.get(ChatMedia, sent["id"])
        files = db.scalars(select(ChatMediaFile).where(ChatMediaFile.message_id == sent["id"])).all()
        assert {file.variant for file in files} == {"full", "thumb"}
        assert row.size_bytes == sum(len(file.data) for file in files)


def test_voice_from_sending_to_listening(events) -> None:
    chat = Chat()
    sent = chat.sent(kind="voice")
    assert sent["body"] == "Голосове повідомлення 0:12\nОнови Sweezy, щоб його послухати."
    assert sent["media"] == {
        "kind": "voice", "caption": None, "width": None, "height": None, "tone": None,
        "duration_ms": 12288, "waveform": WAVE, "played_at": None, "removed": False,
    }
    response = load(sent, "audio", chat.seller)
    assert response.status_code == 200
    assert (response.headers["content-type"], response.content[4:8]) == ("audio/mp4", b"ftyp")
    assert response.headers["content-disposition"] == 'attachment; filename="voice.m4a"'
    assert load(sent, "full", chat.seller).status_code == 404

    played = f"{API}/messages/{sent['id']}/played"
    assert client.post(played, headers=chat.buyer.auth).status_code == 404  # the sender
    assert client.post(played, headers=Person().auth).status_code == 404
    assert client.post(played, headers=chat.seller.auth).status_code == 204
    first = chat.messages(chat.buyer)[-1]["media"]["played_at"]
    assert first
    assert client.post(played, headers=chat.seller.auth).status_code == 204
    assert chat.messages(chat.buyer)[-1]["media"]["played_at"] == first
    listened = [(user_id, payload) for user_id, payload in events if payload["type"] == "message.played"]
    assert sorted(user_id for user_id, _ in listened) == sorted((chat.buyer.id, chat.seller.id))
    assert set(listened[0][1]) == {"type", "conversation_id", "message_id", "played_at"}

    photo = chat.sent()
    assert client.post(f"{API}/messages/{photo['id']}/played", headers=chat.seller.auth).status_code == 404


def test_conversation_says_what_can_be_attached_and_what_came_last() -> None:
    chat = Chat()
    view = chat.view(chat.buyer)
    assert view["attachments"] == {"photo": True, "voice": True, "wait_for_reply": False}
    assert view["last_media"] is None
    sent = chat.sent(kind="voice")
    view = chat.view(chat.seller)
    assert view["last_media"] == {"kind": "voice", "duration_ms": 12288, "caption": None, "removed": False}
    assert view["last_message_preview"] == "Голосове повідомлення 0:12"
    assert view["unread_count"] >= 1
    change(ChatMessage, sent["id"], created_at=ago(minutes=2))
    chat.write(chat.seller, minutes_ago=1)
    assert chat.view(chat.buyer)["last_media"] is None


def test_name_and_type_of_the_client_are_ignored() -> None:
    chat = Chat()
    sent = chat.sent(name="../../etc/passwd\x00.html", content_type="text/html")
    response = load(sent, "full", chat.seller)
    assert response.headers["content-type"] == "image/jpeg"
    assert "passwd" not in json.dumps(sent) + response.headers["content-disposition"]
    # The other way round a nice name does not help a bad file.
    assert code(chat.send(data=b"<script>alert(1)</script>")) == (415, "chat_media_type")


# Who gets nothing


def test_strangers_and_guests_get_nothing(events) -> None:
    chat, stranger = Chat(), Person()
    photo, voice = chat.sent(), chat.sent(kind="voice")
    key = photo["client_message_id"]
    requests = [
        ("GET", f"{API}/messages/{photo['id']}/media/thumb"),
        ("GET", f"{API}/messages/{photo['id']}/media/full"),
        ("GET", f"{API}/messages/{voice['id']}/media/audio"),
        ("POST", f"{API}/messages/{voice['id']}/played"),
        ("DELETE", f"{API}/messages/{photo['id']}/media"),
        ("DELETE", f"{API}/conversations/{chat.id}/media?client_message_id={key}"),
    ]
    for method, path in requests:
        unknown = client.request(method, path.replace(photo["id"], str(uuid.uuid4())), headers=stranger.auth)
        known = client.request(method, path, headers=stranger.auth)
        assert known.status_code == 404, path
        assert known.json() == unknown.json() == {"detail": "Media not found"}
        assert client.request(method, path).status_code == 401, path
        assert client.request(method, path, headers={"Authorization": "Bearer x"}).status_code == 401, path
    assert chat.send(stranger).status_code == 404
    assert client.post(f"{API}/conversations/{chat.id}/media", files={"file": ("a", PHOTO)}).status_code == 401
    assert load(photo, "full", chat.seller).status_code == 200
    # An admin is a stranger on the normal way, and has the other one only after a report.
    admin = Person(admin=True)
    assert load(photo, "full", admin).status_code == 404
    # The receiver cannot take back what the other person sent.
    assert take_back(photo, chat.seller).status_code == 404
    assert load(photo, "full", chat.seller).status_code == 200


def test_nobody_can_read_the_files_on_the_public_media_address() -> None:
    chat = Chat()
    photo = chat.sent()
    for path in (f"/media/{photo['id']}", f"/media/{photo['id']}.jpg", f"/api/v1/media/{photo['id']}"):
        assert client.get(path).status_code == 404


def test_block_turns_off_reading_and_sending_for_both() -> None:
    chat = Chat()
    photo = chat.sent()
    assert client.post(f"{API}/conversations/{chat.id}/block", headers=chat.seller.auth).status_code == 200
    for person in (chat.buyer, chat.seller):
        response = load(photo, "full", person)
        assert (response.status_code, response.json()["detail"]) == (403, "Conversation unavailable")
        assert chat.send(person).status_code == 403
    assert take_back(photo, chat.buyer).status_code == 204


def test_closed_conversation_can_be_read_but_not_added_to() -> None:
    chat = Chat()
    photo = chat.sent()
    change(ChatConversation, chat.id, status="closed")
    assert code(chat.send()) == (409, "chat_media_closed")
    assert load(photo, "full", chat.seller).status_code == 200
    assert take_back(photo, chat.buyer).status_code == 204


def test_message_hidden_by_the_server_cannot_be_loaded() -> None:
    chat = Chat()
    photo = chat.sent()
    change(ChatMessage, photo["id"], deleted_at=ago(seconds=1))
    assert load(photo, "full", chat.seller).status_code == 404
    assert load(photo, "full", chat.buyer).status_code == 404


# The table of refusals


def test_unconfirmed_email() -> None:
    chat = Chat(buyer=Person(verified=False))
    assert code(chat.send()) == (403, "chat_media_verify_email")


def test_length_has_to_be_announced_and_is_limited_before_reading() -> None:
    chat = Chat()
    path = f"{API}/conversations/{chat.id}/media"

    def chunks():
        yield b"--x\r\n"

    chunked = client.post(path, headers={**chat.buyer.auth, "Content-Type": "multipart/form-data; boundary=x"}, content=chunks())
    assert code(chunked) == (411, "chat_media_length")
    both = client.post(path, headers={**chat.buyer.auth, "Transfer-Encoding": "chunked", "Content-Length": "5"}, content=b"--x--")
    assert code(both) == (411, "chat_media_length")
    too_large = client.post(path, headers=chat.buyer.auth, files={"file": ("a", b"0" * 2_200_001)})
    assert code(too_large) == (413, "chat_media_too_large")
    assert code(chat.send(data=PHOTO + b"0" * 2_000_001)) == (413, "chat_media_too_large")
    assert code(chat.send(kind="voice", data=b"0" * 1_600_001)) == (413, "chat_media_too_large")
    assert code(chat.send(data=b"")) == (413, "chat_media_too_large")


def test_lost_connection_in_the_middle_is_no_server_error() -> None:
    chat, before = Chat(), count(Incident)
    answers: list[dict] = []
    parts = [{"type": "http.request", "body": b"--x\r\n", "more_body": True}, {"type": "http.disconnect"}]

    async def receive() -> dict:
        return parts.pop(0) if len(parts) > 1 else parts[0]

    async def send(message: dict) -> None:
        answers.append(message)

    path = f"{API}/conversations/{chat.id}/media"
    headers = {**chat.buyer.auth, "Content-Type": "multipart/form-data; boundary=x", "Content-Length": "500000", "Host": "testserver"}
    scope = {
        "type": "http", "asgi": {"version": "3.0"}, "http_version": "1.1", "method": "POST", "scheme": "http", "path": path,
        "raw_path": path.encode(), "query_string": b"", "root_path": "", "client": ("testclient", 1), "server": ("testserver", 80),
        "headers": [(name.lower().encode(), value.encode()) for name, value in headers.items()],
    }
    asyncio.run(app(scope, receive, send))
    assert [message["status"] for message in answers if message["type"] == "http.response.start"] in ([], [400])
    assert count(Incident) == before


def test_form_is_checked() -> None:
    chat = Chat()
    bad = [
        {"key": "short"},
        {"key": "x" * 65},
        {"key": "with space and ; signs"},
        {"key": "abcdefgh\n"},
        {"kind": "video"},
        {"waveform": WAVE},  # a photo has none
        {"caption": "x" * 1001},
        {"caption": "http://a.ch http://b.ch www.c.ch"},
        {"unknown": "1"},
        {"kind": "voice", "waveform": "0" * 47},
        {"kind": "voice", "waveform": "g" * 48},
        {"kind": "voice", "waveform": WAVE + "\n"},
        {"kind": "voice", "caption": "no captions here"},
    ]
    for fields in bad:
        response = chat.send(**fields)
        assert response.status_code == 422, (fields, response.text)
        assert all(not {"ctx", "input"} & set(error) for error in response.json()["detail"])
    path, auth = f"{API}/conversations/{chat.id}/media", chat.buyer.auth
    form = {"client_message_id": str(uuid.uuid4()), "kind": "photo"}
    others = [
        client.post(path, headers=auth, data=form),
        client.post(path, headers=auth, json=form),
        client.post(path, headers=auth, data=form, files=[("file", ("a", PHOTO)), ("file", ("b", PHOTO))]),
        client.post(path, headers=auth, data=form, files={"picture": ("a", PHOTO)}),
        client.post(path, headers=auth, data={**form, "file": "words"}),
        client.post(path, headers=auth, data={**form, "kind": ["photo", "voice"]}, files={"file": ("a", PHOTO)}),
        client.post(path, headers={**auth, "Content-Type": "multipart/form-data; boundary=x"}, content=b"no form at all"),
        client.post(path, headers={**auth, "Content-Type": "multipart/form-data"}, content=b"no boundary"),
    ]
    assert {response.status_code for response in others} <= {400, 422}
    assert count(ChatMedia) == 0


def test_control_characters_in_a_caption_are_dropped_and_odd_ids_are_not_found() -> None:
    chat = Chat()
    sent = chat.sent(caption="a\x00b\x07 \u200d👨\u200d👩\u200d👧\n\nc")
    assert sent["media"]["caption"] == "ab \u200d👨\u200d👩\u200d👧\n\nc"
    assert chat.sent(caption=" \n ")["media"]["caption"] is None
    for odd in ("%00", "a%00b", "x" * 5000, "'%20OR%201=1--", "%2e%2e%2f%2e%2e"):
        assert client.get(f"{API}/messages/{odd}/media/full", headers=chat.buyer.auth).status_code == 404
        assert client.delete(f"{API}/messages/{odd}/media", headers=chat.buyer.auth).status_code == 404
        cancel = f"{API}/conversations/{odd}/media"
        assert client.delete(cancel, params={"client_message_id": "a" * 36}, headers=chat.buyer.auth).status_code == 404
        response = client.post(
            cancel, headers=chat.buyer.auth, data={"client_message_id": "a" * 36, "kind": "photo"}, files={"file": ("a", PHOTO)}
        )
        assert response.status_code == 404


def test_hostile_files_are_refused_over_http_and_leave_nothing() -> None:
    chat = Chat()
    before = count(Incident)
    samples = [("photo", data) for data in HOSTILE_PHOTOS.values()] + [("voice", data) for data in HOSTILE_VOICES.values()]
    samples += [("voice", PHOTO), ("photo", VOICE)]
    from backend.app.core.rate_limit import limiter

    for kind, data in samples:
        limiter._storage.reset()
        response = chat.send(kind=kind, data=data)
        status, reason = code(response)
        assert status in {413, 415, 422} and reason, response.text
        assert reason in {
            "chat_media_too_large", "chat_media_type", "chat_media_broken", "chat_media_dimensions", "chat_media_duration",
        }
    assert (count(ChatMedia), count(ChatMediaFile), count(Incident)) == (0, 0, before)
    assert len(chat.messages(chat.buyer)) == 2


def test_dimensions_duration_and_damage_have_their_own_codes() -> None:
    chat = Chat()
    assert code(chat.send(data=HOSTILE_PHOTOS["bomb 65535 x 65535"])) == (422, "chat_media_dimensions")
    assert code(chat.send(data=HOSTILE_PHOTOS["cut in half"])) == (422, "chat_media_broken")
    assert code(chat.send(data=HOSTILE_PHOTOS["png"])) == (415, "chat_media_type")
    assert code(chat.send(kind="voice", data=adts(23))) == (422, "chat_media_duration")
    assert code(chat.send(kind="voice", data=adts(7151, payload=20))) == (422, "chat_media_duration")


def test_busy_is_no_server_error(monkeypatch) -> None:
    chat, before = Chat(), count(Incident)
    monkeypatch.setattr(chat_media_photo, "WAIT_SECONDS", 0.05)
    with chat_media_photo._drawing:
        response = chat.send()
        assert code(response) == (429, "chat_media_busy")
        assert response.headers["retry-after"] == "5"
        assert chat.send(kind="voice").status_code == 201
    assert count(Incident) == before
    assert chat.send().status_code == 201


def stored(chat: Chat, person: Person, number: int, *, kind: str = "photo", size: int = 1000, minutes_ago: float = 60, **values) -> None:
    ids = [chat.write(person, minutes_ago=minutes_ago) for _ in range(number)]
    with SessionLocal() as db:
        db.add_all(
            ChatMedia(message_id=key, sender_id=person.id, kind=kind, size_bytes=size, created_at=ago(minutes=minutes_ago), **values)
            for key in ids
        )
        db.commit()


def test_thirty_messages_a_minute_with_words_counted_too() -> None:
    chat = Chat()
    for _ in range(30):
        chat.write(chat.buyer, minutes_ago=0.2)
    assert code(chat.send()) == (429, "chat_media_too_fast")
    assert chat.send(chat.seller).status_code == 201


def test_daily_limits_and_deleting_does_not_help() -> None:
    chat = Chat()
    stored(chat, chat.buyer, 59)
    photo = chat.sent()
    assert code(chat.send()) == (429, "chat_media_daily_limit")
    assert take_back(photo, chat.buyer).status_code == 204
    assert code(chat.send()) == (429, "chat_media_daily_limit")
    assert chat.send(kind="voice").status_code == 201  # counted on its own

    voice = Chat()
    stored(voice, voice.buyer, 80, kind="voice")
    assert code(voice.send(kind="voice")) == (429, "chat_media_daily_limit")

    weight = Chat()
    stored(weight, weight.buyer, 1, size=30_000_000 - 100)
    assert code(weight.send()) == (429, "chat_media_daily_limit")
    yesterday = Chat()
    stored(yesterday, yesterday.buyer, 1, size=30_000_000, minutes_ago=25 * 60)
    assert yesterday.send().status_code == 201


def test_storage_limit_per_sender_counts_until_the_bytes_are_gone() -> None:
    chat = Chat()
    stored(chat, chat.buyer, 2, size=20_000_000 - 50, minutes_ago=3 * 24 * 60)
    assert code(chat.send()) == (409, "chat_media_storage_limit")
    assert chat.send(chat.seller).status_code == 201
    with SessionLocal() as db:
        db.query(ChatMedia).filter(ChatMedia.sender_id == chat.buyer.id).update({"removed_at": ago(days=1)})
        db.commit()
    assert code(chat.send()) == (409, "chat_media_storage_limit")
    with SessionLocal() as db:
        db.query(ChatMedia).filter(ChatMedia.sender_id == chat.buyer.id).update({"purged_at": ago(minutes=1)})
        db.commit()
    assert chat.send().status_code == 201


def test_storage_of_everybody_is_capped(switches, monkeypatch) -> None:
    monkeypatch.setattr(switches, "CHAT_MEDIA_MAX_TOTAL_MB", 50)
    chat, before = Chat(), count(Incident)
    for _ in range(2):
        other = Chat()
        stored(other, other.buyer, 1, size=25_000_000 - 100, minutes_ago=48 * 60)
    assert code(chat.send()) == (409, "chat_media_full")
    assert count(Incident) == before


def test_same_message_twice_is_one_message_and_one_push() -> None:
    chat, key = Chat(), str(uuid.uuid4())
    first = chat.send(key=key)
    again = chat.send(key=key, data=b"the file does not matter any more")
    assert (first.status_code, again.status_code) == (201, 200)
    assert first.json() == again.json()
    assert count(ChatMessage, ChatMessage.client_message_id == key) == 1
    assert count(NotificationOutbox, NotificationOutbox.event_key == f"chat:{first.json()['id']}") == 1
    other = Chat(buyer=chat.buyer)
    assert other.send(key=key).status_code == 409


# First contact


@pytest.mark.parametrize("kind, allowed", [("friend", 0), ("network", 0), ("service", 3), ("job", 3)])
def test_first_contact(kind: str, allowed: int) -> None:
    chat = Chat(kind, answered=False)
    chat.write(chat.buyer)
    chat.write(chat.seller, kind="assistant")  # an automatic answer is no answer
    chat.write(chat.seller, kind="system")
    assert chat.view(chat.buyer)["attachments"]["wait_for_reply"] is (allowed == 0)
    for index in range(allowed):
        assert chat.send(kind="voice" if index % 2 else "photo").status_code == 201
    assert code(chat.send()) == (409, "chat_media_wait_reply")
    assert code(chat.send(kind="voice")) == (409, "chat_media_wait_reply")
    assert chat.view(chat.buyer)["attachments"]["wait_for_reply"] is True
    # The person who was written to may answer with a picture, and that is an answer.
    assert chat.view(chat.seller)["attachments"]["wait_for_reply"] is False
    assert chat.send(chat.seller).status_code == 201
    assert chat.view(chat.buyer)["attachments"]["wait_for_reply"] is False
    assert chat.send().status_code == 201


# Words and push


@pytest.mark.parametrize(
    "locale, photo, voice, gone",
    [
        ("uk", "Фото: x\nОнови Sweezy, щоб його побачити.", "Голосове повідомлення 0:12\nОнови Sweezy, щоб його послухати.", "Фото видалено"),
        ("en", "Photo: x\nUpdate Sweezy to see it.", "Voice message 0:12\nUpdate Sweezy to listen to it.", "Photo deleted"),
        ("de", "Foto: x\nAktualisiere Sweezy, um es zu sehen.", "Sprachnachricht 0:12\nAktualisiere Sweezy, um sie zu hören.", "Foto gelöscht"),
        ("fr", "Фото: x\nОнови Sweezy, щоб його побачити.", "Голосове повідомлення 0:12\nОнови Sweezy, щоб його послухати.", "Фото видалено"),
    ],
)
def test_words_are_in_the_language_of_the_receiver(locale: str, photo: str, voice: str, gone: str) -> None:
    chat = Chat(seller=Person(locale=locale), buyer=Person(locale="de"))
    sent = chat.sent(caption="x")
    assert sent["body"] == photo
    assert chat.view(chat.seller)["last_message_preview"] == photo.split("\n")[0]
    assert chat.sent(kind="voice")["body"] == voice
    take_back(sent, chat.buyer)
    assert next(row for row in chat.messages(chat.seller) if row["id"] == sent["id"])["body"] == gone


def test_length_is_rounded_to_the_nearest_second() -> None:
    label = [chat_media.chat_media_words("en", "voice", ms).label for ms in (1000, 12499, 12500, 59600, 305066)]
    assert label == ["Voice message 0:01", "Voice message 0:12", "Voice message 0:13", "Voice message 1:00", "Voice message 5:05"]
    assert len(chat_media.chat_media_words("uk", "photo", None, "я" * 1000).preview) == 240


def push_text(message: dict) -> str | None:
    with SessionLocal() as db:
        raw = db.scalar(select(NotificationOutbox.payload_json).where(NotificationOutbox.event_key == f"chat:{message['id']}"))
    return json.loads(raw)["aps"]["alert"]["body"] if raw else None


def test_caption_is_in_the_push_only_when_previews_are_on(switches, monkeypatch) -> None:
    assert push_text(Chat().sent(caption="Секрет")) == "Фото"
    assert push_text(Chat().sent(kind="voice")) == "Голосове повідомлення 0:12"
    monkeypatch.setattr(switches, "PUSH_SHOW_MESSAGE_PREVIEW", True)
    assert push_text(Chat().sent(caption="Секрет")) == "Фото: Секрет"


def test_ten_photos_are_one_push_and_muting_works() -> None:
    chat = Chat()
    texts = [push_text(chat.sent()) for _ in range(10)]
    assert texts == ["Фото"] + [None] * 9
    assert push_text(chat.sent(kind="voice")) == "Голосове повідомлення 0:12"
    assert push_text(chat.sent(chat.seller)) == "Фото"
    muted = Chat()
    client.patch(f"{API}/conversations/{muted.id}", headers=muted.seller.auth, json={"muted": True})
    assert push_text(muted.sent()) is None


# Taking back


def test_delete_for_both(events) -> None:
    chat = Chat(seller=Person(locale="de"))
    photo = chat.sent(caption="Секрет")
    assert take_back(photo, chat.buyer).status_code == 204
    for person in (chat.buyer, chat.seller):
        assert load(photo, "full", person).status_code == load(photo, "thumb", person).status_code == 404
        row = chat.messages(person)[-1]
        assert (row["id"], row["body"], row["media"]["removed"], row["media"]["caption"]) == (photo["id"], "Foto gelöscht", True, None)
        view = chat.view(person)
        assert view["last_message_preview"] == "Foto gelöscht"
        assert view["last_media"] == {"kind": "photo", "duration_ms": None, "caption": None, "removed": True}
    removed = [(user_id, payload) for user_id, payload in events if payload["type"] == "message.media_removed"]
    assert sorted(user_id for user_id, _ in removed) == sorted((chat.buyer.id, chat.seller.id))
    assert removed[0][1] == {
        "type": "message.media_removed", "conversation_id": chat.id, "message_id": photo["id"], "body": "Foto gelöscht",
    }
    assert take_back(photo, chat.buyer).status_code == 204
    assert len([1 for _, payload in events if payload["type"] == "message.media_removed"]) == 2
    text_id = chat.write(chat.buyer)
    assert client.delete(f"{API}/messages/{text_id}/media", headers=chat.buyer.auth).status_code == 404


def test_delete_leaves_the_preview_of_a_later_message_alone() -> None:
    chat = Chat()
    photo = chat.sent()
    change(ChatMessage, photo["id"], created_at=ago(minutes=3))
    chat.sent(kind="voice")
    take_back(photo, chat.buyer)
    assert chat.view(chat.seller)["last_message_preview"] == "Голосове повідомлення 0:12"


def test_cancel_after_the_upload_has_arrived(switches, monkeypatch) -> None:
    chat, key = Chat(), str(uuid.uuid4())
    path = f"{API}/conversations/{chat.id}/media"

    def cancel(person: Person, where: str = path, name: str = key):
        return client.delete(where, params={"client_message_id": name}, headers=person.auth).status_code

    assert cancel(chat.buyer) == 404  # not here yet, the app asks again
    photo = chat.sent(key=key)
    assert cancel(chat.seller) == 404
    assert cancel(chat.buyer, f"{API}/conversations/{Chat(buyer=chat.buyer).id}/media") == 404
    assert load(photo, "full", chat.seller).status_code == 200
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", False)  # taking back works even then
    assert cancel(chat.buyer) == 204
    assert cancel(chat.buyer) == 204
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", True)
    assert load(photo, "full", chat.seller).status_code == 404
    assert client.delete(path, headers=chat.buyer.auth).status_code == 422
    assert cancel(chat.buyer, name="' OR 1=1 --") == 422
    with SessionLocal() as db:
        text = db.scalar(select(ChatMessage).where(ChatMessage.conversation_id == chat.id, ChatMessage.body == "Hallo", ChatMessage.sender_id == chat.buyer.id))
    assert cancel(chat.buyer, name=text.client_message_id) == 404  # words are not deleted this way


def purge() -> int:
    with SessionLocal() as db:
        return chat_media.purge_due(db)


def files_of(message: dict) -> int:
    return count(ChatMediaFile, ChatMediaFile.message_id == message["id"])


def test_bytes_are_kept_for_seven_days_and_then_deleted() -> None:
    chat = Chat()
    photo, kept = chat.sent(caption="Секрет"), chat.sent()
    take_back(photo, chat.buyer)
    change(ChatMedia, photo["id"], removed_at=ago(days=6, hours=23))
    assert (purge(), files_of(photo)) == (0, 2)
    change(ChatMedia, photo["id"], removed_at=ago(days=7, minutes=1))
    assert (purge(), files_of(photo), files_of(kept)) == (1, 0, 2)
    with SessionLocal() as db:
        row = db.get(ChatMedia, photo["id"])
        assert row.purged_at and row.caption is None
    assert purge() == 0


def test_a_report_after_the_removal_still_has_something_to_look_at() -> None:
    chat, admin = Chat(), Person(admin=True)
    photo = chat.sent(caption="Секрет")
    take_back(photo, chat.buyer)
    assert evidence(photo, "full", admin).status_code == 404
    assert report(photo, chat.seller).status_code == 200
    assert evidence(photo, "full", admin).status_code == 200
    with SessionLocal() as db:
        context = db.scalar(select(ModerationCase).where(ModerationCase.source_id == photo["id"])).context_json
    assert context["message"] == "Фото видалено"
    assert context["media"] == {
        "kind": "photo", "duration_ms": None, "message_id": photo["id"], "caption": "Секрет", "removed": True,
    }
    assert load(photo, "full", chat.seller).status_code == 404


def test_evidence_is_kept_while_a_case_is_open_or_under_review() -> None:
    chat, admin = Chat(), Person(admin=True)
    photo = chat.sent()
    report(photo, chat.seller)
    take_back(photo, chat.buyer)
    change(ChatMedia, photo["id"], removed_at=ago(days=90))
    assert purge() == 0
    with SessionLocal() as db:
        case_id = db.scalar(select(ModerationCase.id).where(ModerationCase.source_id == photo["id"]))
    case = f"/api/v1/admin/reports-safety/{case_id}"
    assert client.patch(case, headers=admin.auth, json={"status": "reviewing"}).status_code == 200
    assert purge() == 0
    assert evidence(photo, "full", admin).status_code == 200
    assert client.post(f"{case}/decision", headers=admin.auth, json={"action": "warn", "comment": "Not here"}).status_code == 200
    assert purge() == 1
    assert evidence(photo, "full", admin).status_code == 404


# Moderation


def test_moderator_sees_reported_media_only_and_leaves_a_trace(switches, monkeypatch) -> None:
    chat, admin = Chat(), Person(admin=True)
    photo, voice, private = chat.sent(), chat.sent(kind="voice"), chat.sent()
    assert evidence(photo, "full", admin).status_code == 404
    assert count(AuditLog, AuditLog.entity_id == photo["id"]) == 0
    assert report(photo, chat.seller).status_code == report(voice, chat.seller, "unsafe").status_code == 200
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", False)  # the switch does not hide evidence
    response = evidence(photo, "full", admin)
    assert response.status_code == 200
    assert (response.headers["content-type"], response.headers["x-content-type-options"], response.headers["cache-control"]) == (
        "image/jpeg", "nosniff", "private, no-store",
    )
    assert evidence(voice, "audio", admin).headers["content-type"] == "audio/mp4"
    assert evidence(private, "full", admin).status_code == 404
    assert evidence(photo, "audio", admin).status_code == 404
    assert evidence(photo, "other", admin).status_code == 422
    assert evidence(photo, "full", chat.seller).status_code == 403
    with SessionLocal() as db:
        entry = db.scalar(select(AuditLog).where(AuditLog.entity_id == photo["id"]))
        assert (entry.action, entry.entity) == ("view_chat_media", "chat_message")
        assert entry.user_email == db.get(User, admin.id).email


def test_sexual_goes_to_the_front_and_counts_for_the_automatic_hold() -> None:
    sender = Person()
    for number in range(5):
        assert client.get(f"{API}/conversations", headers=sender.auth).status_code == 200
        chat = Chat(buyer=sender)
        photo = chat.sent()
        assert report(photo, chat.seller).status_code == 200
    with SessionLocal() as db:
        assert set(db.scalars(select(ModerationCase.priority).where(ModerationCase.subject_user_id == sender.id))) == {"high"}
    assert code(client.get(f"{API}/conversations", headers=sender.auth)) == (403, "account_suspended")


def test_hiding_a_message_removes_its_media(events) -> None:
    chat, admin = Chat(), Person(admin=True)
    photo = chat.sent(caption="Секрет")
    report(photo, chat.seller)
    with SessionLocal() as db:
        case_id = db.scalar(select(ModerationCase.id).where(ModerationCase.source_id == photo["id"]))
    decision = client.post(
        f"/api/v1/admin/reports-safety/{case_id}/decision", headers=admin.auth, json={"action": "hide", "comment": "Not allowed"}
    )
    assert decision.status_code == 200, decision.text
    assert load(photo, "full", chat.seller).status_code == load(photo, "full", chat.buyer).status_code == 404
    assert photo["id"] not in [row["id"] for row in chat.messages(chat.seller)]
    assert chat.view(chat.seller)["last_message_preview"] == "Фото видалено"
    removed = [user_id for user_id, payload in events if payload["type"] == "message.media_removed"]
    assert sorted(removed) == sorted((chat.buyer.id, chat.seller.id))
    assert files_of(photo) == 2
    change(ChatMedia, photo["id"], removed_at=ago(days=8))
    assert (purge(), files_of(photo)) == (1, 0)


# The switch


def test_switched_off(switches, monkeypatch) -> None:
    chat = Chat()
    photo, voice = chat.sent(), chat.sent(kind="voice")
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", False)
    before = count(Incident)
    assert code(chat.send()) == code(chat.send(kind="voice")) == (403, "chat_media_off")
    for _ in range(10):
        assert code(load(photo, "thumb", chat.seller)) == (404, "chat_media_off")
    assert code(client.post(f"{API}/messages/{voice['id']}/played", headers=chat.seller.auth)) == (403, "chat_media_off")
    assert count(Incident) == before
    view = chat.view(chat.seller)
    assert view["attachments"] == {"photo": False, "voice": False, "wait_for_reply": False}
    assert view["last_media"] is None
    bodies = {row["id"]: row["body"] for row in chat.messages(chat.seller)}
    assert bodies[voice["id"]].startswith("Голосове повідомлення") and bodies[photo["id"]].startswith("Фото")
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", True)
    monkeypatch.setattr(switches, "CHAT_ENABLED", False)
    assert code(chat.send()) == (403, "chat_media_off")
    assert code(load(photo, "thumb", chat.seller)) == (404, "chat_media_off")
    assert count(Incident) == before


def test_photos_stay_off_without_a_working_decoder_and_voice_goes_on(monkeypatch) -> None:
    chat = Chat()
    monkeypatch.setattr(chat_media_photo, "_ready", False)
    assert code(chat.send()) == (403, "chat_media_off")
    assert chat.send(kind="voice").status_code == 201
    assert chat.view(chat.buyer)["attachments"] == {"photo": False, "voice": True, "wait_for_reply": False}


def test_switch_is_off_by_default() -> None:
    from backend.app.core.config import Settings

    assert Settings.model_fields["CHAT_MEDIA_ENABLED"].default is False


# Costs


class Statements:
    def __enter__(self) -> list[str]:
        self.seen: list[str] = []
        self.listener = lambda _c, _cur, statement, *_: self.seen.append(statement)
        event.listen(engine, "before_cursor_execute", self.listener)
        return self.seen

    def __exit__(self, *_) -> None:
        event.remove(engine, "before_cursor_execute", self.listener)


def test_lists_never_load_the_bytes(switches, monkeypatch) -> None:
    chat = Chat()
    for _ in range(3):
        chat.sent()
    with Statements() as seen:
        chat.messages(chat.seller)
    assert not [statement for statement in seen if "chat_media_files" in statement]
    assert len([statement for statement in seen if "FROM chat_media" in statement]) == 1
    with Statements() as seen:
        client.get(f"{API}/conversations", headers=chat.seller.auth)
    assert not [statement for statement in seen if "chat_media_files" in statement]
    monkeypatch.setattr(switches, "CHAT_MEDIA_ENABLED", False)
    with Statements() as seen:
        client.get(f"{API}/conversations", headers=chat.seller.auth)
    assert not [statement for statement in seen if "chat_media" in statement]


def test_no_connection_is_held_while_a_photo_is_drawn(monkeypatch) -> None:
    chat, held = Chat(), []
    clean = media_router._clean

    def watched(*arguments):
        held.append(engine.pool.checkedout())
        return clean(*arguments)

    monkeypatch.setattr(media_router, "_clean", watched)
    assert chat.send().status_code == 201
    assert held == [0]


# The end of an account


def test_deleted_account_leaves_no_media_and_export_works() -> None:
    chat = Chat()
    chat.sent(caption="Meins")
    chat.sent(chat.seller, "voice")
    removed = chat.sent()
    take_back(removed, chat.buyer)
    with SessionLocal() as db:
        export = json.loads(json.dumps(UserService.export_data(db, user=db.get(User, chat.buyer.id))))
        rows = export["data"]["chat_media"]
        assert len(rows) == 2 and "Meins" in [row["caption"] for row in rows]
        assert "chat_media_files" not in export["data"]
        UserService.delete_account(db, user=db.get(User, chat.buyer.id))
    assert (count(ChatMedia), count(ChatMediaFile)) == (0, 0)
    assert count(ChatMessage, ChatMessage.conversation_id == chat.id) == 0


# Storage


def test_admin_hears_once_a_day_when_the_storage_fills_up(switches, monkeypatch) -> None:
    monkeypatch.setattr(switches, "CHAT_MEDIA_MAX_TOTAL_MB", 100)
    with SessionLocal() as db:
        db.query(Incident).filter(Incident.source == "chat_media").delete()
        db.commit()

    def check() -> list[Incident]:
        with SessionLocal() as db:
            chat_media.check_storage(db)
            return list(db.scalars(select(Incident).where(Incident.source == "chat_media").order_by(Incident.title)))

    people = []
    for megabytes in (9, 8, 8, 8, 8, 8):
        chat = Chat()
        people.append(chat.buyer.id)
        stored(chat, chat.buyer, 1, size=megabytes * 1_000_000)
    assert check() == []
    chat = Chat()
    stored(chat, chat.buyer, 1, size=2_000_000)
    (half,) = check()
    assert "50 %" in half.title
    largest = half.context["largest_senders"]
    assert len(largest) == 5 and largest[0] == {"user_id": people[0], "mb": "9.0"}
    assert check()[0].occurrence_count == 1
    stored(chat, chat.buyer, 1, size=30_000_000)
    assert [incident.title[-4:] for incident in check()] == ["50 %", "80 %"]
    change(Incident, half.id, last_seen_at=ago(days=2))
    with SessionLocal() as db:
        db.query(Incident).filter(Incident.title.endswith("80 %")).update({"last_seen_at": ago(days=2)}, synchronize_session=False)
        db.commit()
    assert [incident.occurrence_count for incident in check()] == [1, 2]


def test_cleaning_job_runs_from_start_to_end() -> None:
    chat = Chat()
    photo = chat.sent()
    take_back(photo, chat.buyer)
    change(ChatMedia, photo["id"], removed_at=ago(days=8))
    chat_media.clean_up()
    assert files_of(photo) == 0


# The AI receptionist


@pytest.mark.parametrize("kind, caption, answers", [("photo", None, False), ("voice", None, False), ("photo", "Kratzer am Auto", True)])
def test_receptionist_gets_no_media_and_stays_silent_without_words(kind, caption, answers, monkeypatch) -> None:
    seller = Person()
    with SessionLocal() as db:
        db.add(
            BusinessProfile(
                user_id=seller.id, display_name="Garage", category="car", canton="ZH", city="Zürich", description="Werkstatt für Autos",
                status="approved", ai_enabled=True, ai_auto_reply=True,
                plan="business", plan_expires_at=datetime.now(timezone.utc) + timedelta(days=30),
            )
        )
        listing = ServiceListing(
            listing_type="service", title="Garage", description="Werkstatt", category="car", canton="ZH", contact_type="email",
            contact_value="a@example.com", author_name="Garage", author_id=seller.id, status="approved",
        )
        db.add(listing)
        db.commit()
        listing_id = listing.id
    transcripts = []

    def draft(_db, _profile, messages, **_):
        transcripts.append(messages)
        return business_receptionist._fallback(_profile, "", "de")

    monkeypatch.setattr(business_receptionist, "generate_receptionist_draft", draft)
    chat = Chat(seller=seller, listing_id=listing_id)
    fields = {"caption": caption} if caption else {}
    sent = chat.sent(kind=kind, **fields)
    assert len(transcripts) == (1 if answers else 0)
    if answers:
        assert transcripts[0][-1] == {"role": "customer", "content": "[photo] Kratzer am Auto"}
        assert "Sweezy" not in json.dumps(transcripts)
    with SessionLocal() as db:
        assert chat_media.words_for_ai(db.get(ChatMessage, sent["id"])).startswith("[photo]" if kind == "photo" else "[voice message]")


# The app that is live today


def test_answers_can_be_read_by_version_2_4(events) -> None:
    """The fields and types that `Chat.swift` of commit d263e17 decodes. `None`: optional there."""
    message_fields = {
        "id": str, "conversation_id": str, "sender_id": str, "client_message_id": str, "kind": str, "body": str,
        "created_at": str, "delivered_at": None, "read_at": None, "edited_at": None, "deleted_at": None,
    }
    conversation_fields = {
        "id": str, "listing_id": None, "job_id": None, "network_profile_id": None, "social_profile_id": None,
        "listing_type": str, "listing_title": str, "listing_image_url": None, "listing_price": None, "listing_status": str,
        "other_user_id": str, "other_user_name": str, "is_seller": bool, "status": str, "last_message_preview": None,
        "last_message_sender_id": None, "last_message_at": None, "unread_count": int, "muted": bool, "archived": bool,
        "created_at": str,
    }

    def readable(answer: dict, fields: dict) -> None:
        for name, kind in fields.items():
            assert name in answer
            assert isinstance(answer[name], (str, type(None)) if kind is None else kind), name

    chat = Chat()
    sent = chat.sent(caption="x")
    voice = chat.sent(kind="voice")
    client.post(f"{API}/messages/{voice['id']}/played", headers=chat.seller.auth)
    take_back(sent, chat.buyer)
    for row in chat.messages(chat.seller):
        readable(row, message_fields)
        assert "delivery_state" not in row
        assert row["kind"] == "text" and row["body"]  # 2.4 shows every other kind as "deal closed"
    readable(chat.view(chat.seller), conversation_fields)
    known = {"message.created", "message.delivered", "message.read", "typing", "conversation.closed"}
    for _, payload in events:
        if payload["type"] in known:
            if payload["type"] == "message.created":
                readable(payload["message"], message_fields)
        else:
            assert payload["type"] in {"message.played", "message.media_removed"}
            assert "message" not in payload and isinstance(payload["conversation_id"], str)
            assert not {"reader_id", "is_typing", "delivered_at", "read_at"} & set(payload)


# At the same moment, on the database of production

postgres_only = pytest.mark.skipif(engine.dialect.name != "postgresql", reason="SQLite has no row locks")


def at_once(*actions) -> list:
    barrier, results = threading.Barrier(len(actions)), []

    def run(action) -> None:
        barrier.wait(10)
        results.append(action())

    threads = [threading.Thread(target=run, args=(action,)) for action in actions]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(60)
    assert len(results) == len(actions)
    return results


@postgres_only
def test_parallel_uploads_do_not_pass_the_daily_limit() -> None:
    chat = Chat()
    stored(chat, chat.buyer, 78, kind="voice")
    answers = at_once(*[lambda: chat.send(kind="voice")] * 8)
    assert sorted(answer.status_code for answer in answers) == [201] * 2 + [429] * 6
    assert count(ChatMedia, ChatMedia.sender_id == chat.buyer.id) == 80


@postgres_only
def test_parallel_repeats_give_one_message() -> None:
    chat, key = Chat(), str(uuid.uuid4())
    answers = at_once(*[lambda: chat.send(kind="voice", key=key)] * 6)
    assert sorted(answer.status_code for answer in answers) == [200] * 5 + [201]
    assert len({answer.json()["id"] for answer in answers}) == 1
    # The same for words, where the unique key alone decides.
    path, body = f"{API}/conversations/{chat.id}/messages", {"client_message_id": str(uuid.uuid4()), "body": "Hallo"}
    answers = at_once(*[lambda: client.post(path, headers=chat.buyer.auth, json=body)] * 6)
    assert {answer.status_code for answer in answers} == {201}
    assert len({answer.json()["id"] for answer in answers}) == 1


@postgres_only
def test_two_people_who_send_to_each_other_do_not_lock_each_other_out() -> None:
    chat = Chat()
    for _ in range(5):
        answers = at_once(*[lambda: chat.send(chat.buyer, "voice"), lambda: chat.send(chat.seller, "voice")] * 2)
        assert [answer.status_code for answer in answers] == [201] * 4


# The migration


def test_migration_up_down_up(tmp_path) -> None:
    """Only this step, from a database that has the tables before it: older steps know PostgreSQL only."""
    root = Path(__file__).resolve().parents[2]
    source = (root / "backend/alembic/versions/0054_chat_media.py").read_text()
    before = re.search(r'^down_revision = "(.+)"$', source, re.MULTILINE)[1]
    url = f"sqlite:///{tmp_path}/migration.db"
    database = create_engine(url)
    own = {ChatMedia.__table__, ChatMediaFile.__table__}
    Base.metadata.create_all(database, tables=[table for table in Base.metadata.sorted_tables if table not in own])

    def alembic(*command: str) -> None:
        done = subprocess.run(
            [sys.executable, "-m", "alembic", "-c", "backend/alembic.ini", *command],
            cwd=root, env={**os.environ, "DATABASE_URL": url, "PYTHONPATH": str(root)}, capture_output=True, text=True, timeout=180,
        )
        assert done.returncode == 0, done.stderr[-2000:]

    def tables() -> set[str]:
        return {name for name in inspect(database).get_table_names() if name.startswith("chat_media")}

    alembic("stamp", before)
    alembic("upgrade", "0054_chat_media")
    assert tables() == {"chat_media", "chat_media_files"}
    for table in own:
        columns = {column["name"]: column["nullable"] for column in inspect(database).get_columns(table.name)}
        assert columns == {column.name: column.nullable for column in table.columns}
    assert {index["name"] for index in inspect(database).get_indexes("chat_media")} == {
        index.name for index in ChatMedia.__table__.indexes
    }
    alembic("downgrade", before)
    assert tables() == set()
    alembic("upgrade", "0054_chat_media")
    assert tables() == {"chat_media", "chat_media_files"}
    database.dispose()
