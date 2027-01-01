from __future__ import annotations

import asyncio
import json
import secrets
import uuid

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient
from sqlalchemy import select

from backend.app.core.config import get_settings
from backend.app.core.database import SessionLocal
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.chat import NotificationOutbox, PushDevice
from backend.app.models.user import User
from backend.app.services import push_notifications
from backend.app.services.auth_email_codes import AuthEmailCodeService
from backend.app.services.push_notifications import enqueue_account_notification, fcm_client, process_notification_outbox
from backend.app.services.users import UserService

client = TestClient(app)


@pytest.fixture
def google(monkeypatch):
    """A Google that answers like the real one. `phones` says what it thinks of each token."""
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()
    settings = get_settings()
    account = {"type": "service_account", "project_id": "sweezy-test", "client_email": "push@example.test", "private_key": pem}
    monkeypatch.setattr(settings, "PUSH_NOTIFICATIONS_ENABLED", True)
    monkeypatch.setattr(settings, "FCM_SERVICE_ACCOUNT_JSON", json.dumps(account))
    with SessionLocal() as db:
        db.query(NotificationOutbox).delete()
        db.commit()

    class Google:
        sent: list[dict] = []
        sign_ins = 0
        phones: dict[str, tuple[int, str]] = {}

    state = Google()
    state.sent = []
    state.phones = {}

    def answer(request: httpx.Request) -> httpx.Response:
        if request.url.host == "oauth2.googleapis.com":
            state.sign_ins += 1
            assertion = httpx.QueryParams(request.content.decode())["assertion"]
            claims = jwt.decode(assertion, key.public_key(), algorithms=["RS256"], audience=push_notifications.GOOGLE_TOKEN_URL)
            assert claims["iss"] == "push@example.test"
            return httpx.Response(200, json={"access_token": f"access-{state.sign_ins}", "expires_in": 3600})
        assert request.url.path == "/v1/projects/sweezy-test/messages:send"
        assert request.headers["authorization"] == f"Bearer access-{state.sign_ins}"
        message = json.loads(request.content)["message"]
        state.sent.append(message)
        status, text = state.phones.get(message["fid"], (200, "{}"))
        return httpx.Response(status, text=text)

    monkeypatch.setattr(fcm_client, "_client", httpx.AsyncClient(transport=httpx.MockTransport(answer)))
    monkeypatch.setattr(fcm_client, "_access_token", None)
    yield state


def identity() -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(db, email=f"android_{uuid.uuid4().hex}@example.com", password="StrongPass1!", role="user", email_verified=True)
        return {"Authorization": f"Bearer {create_access_token(subject=user.id, is_admin=False, role=user.role)}"}, user.id


def phone_token() -> str:
    """A Firebase installation ID: 22 characters, upper and lower case."""
    return "cZ_-" + secrets.token_urlsafe(13)


def register(headers: dict[str, str], token: str, platform: str = "android") -> httpx.Response:
    return client.post("/api/v1/devices/push", headers=headers, json={"token": token, "platform": platform})


def notify(user_id: str) -> str:
    key = f"test:{uuid.uuid4().hex}"
    with SessionLocal() as db:
        enqueue_account_notification(
            db, event_key=key, recipient_id=user_id, event_type="business_booking_request",
            title="Новий запис", body="Манікюр, 14:00", data={"booking_id": "b1", "service_id": None},
        )
        db.commit()
    return key


def outbox(key: str) -> NotificationOutbox:
    with SessionLocal() as db:
        return db.execute(select(NotificationOutbox).where(NotificationOutbox.event_key == key)).scalar_one()


def device(token: str) -> PushDevice:
    with SessionLocal() as db:
        return db.execute(select(PushDevice).where(PushDevice.token == token)).scalar_one()


def test_android_phone_gets_flat_data(google) -> None:
    headers, user_id = identity()
    token = phone_token()
    assert register(headers, token).status_code == 200
    assert device(token).platform == "android"
    key = notify(user_id)
    assert asyncio.run(process_notification_outbox()) == 1
    assert google.sent == [{
        "fid": token,
        "data": {"type": "business_booking_request", "booking_id": "b1", "title": "Новий запис", "body": "Манікюр, 14:00", "key": key},
        "android": {"priority": "HIGH"},
    }]
    assert outbox(key).status == "processed"


def test_uninstalled_app_is_forgotten_but_a_wrong_key_is_not(google) -> None:
    headers, user_id = identity()
    gone, refused = phone_token(), phone_token()
    register(headers, gone)
    register(headers, refused)
    google.phones = {gone: (404, "UNREGISTERED"), refused: (403, "PERMISSION_DENIED")}
    key = notify(user_id)
    asyncio.run(process_notification_outbox())
    assert device(gone).enabled is False
    assert device(refused).enabled is True
    assert outbox(key).status == "pending"


def test_without_google_key_nothing_is_sent_or_lost(google, monkeypatch) -> None:
    headers, user_id = identity()
    token = phone_token()
    register(headers, token)
    monkeypatch.setattr(get_settings(), "FCM_SERVICE_ACCOUNT_JSON", None)
    key = notify(user_id)
    assert asyncio.run(process_notification_outbox()) == 0
    assert outbox(key).status == "pending"
    assert google.sent == []


def test_tokens_keep_their_letters_and_apple_ones_are_checked() -> None:
    headers, _ = identity()
    token = phone_token()
    assert register(headers, token, platform="ios").status_code == 422
    apple = uuid.uuid4().hex.upper() * 2
    assert client.post("/api/v1/devices/push", headers=headers, json={"token": apple}).status_code == 200
    assert device(apple.lower()).platform == "ios"
    assert register(headers, token).status_code == 200
    assert client.delete(f"/api/v1/devices/push/{token}", headers=headers).status_code == 204
    assert device(token).enabled is False
    assert client.delete(f"/api/v1/devices/push/{apple}", headers=headers).status_code == 204
    assert device(apple.lower()).enabled is False


def test_a_phone_changes_hands_only_after_signing_out() -> None:
    first, _ = identity()
    second, second_id = identity()
    token = phone_token()
    register(first, token)
    assert register(second, token).status_code == 409
    client.delete(f"/api/v1/devices/push/{token}", headers=first)
    assert register(second, token).status_code == 200
    assert (device(token).user_id, device(token).enabled) == (second_id, True)


def test_a_new_password_frees_the_phones_of_the_old_sessions() -> None:
    first, first_id = identity()
    second, second_id = identity()
    token = phone_token()
    register(first, token)
    with SessionLocal() as db:
        user = db.get(User, first_id)
        email = user.email
        code = AuthEmailCodeService.issue_code(db, user=user, purpose=AuthEmailCodeService.RESET_PASSWORD, ttl_minutes=15)
    answer = client.post("/api/v1/auth/password/reset", json={"email": email, "code": code, "password": "AnotherPass1!"})
    assert answer.status_code == 200
    assert device(token).enabled is False
    assert register(second, token).status_code == 200
    assert device(token).user_id == second_id


def test_broken_key_is_refused_without_showing_it() -> None:
    settings = get_settings().model_copy(update={"FCM_SERVICE_ACCOUNT_JSON": '{"private_key": "very-secret"}'})
    with pytest.raises(ValueError) as error:
        settings.parsed_fcm_service_account()
    assert "very-secret" not in str(error.value)
