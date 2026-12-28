import base64
import re
import uuid
from datetime import date
from types import SimpleNamespace

import httpx
import pytest

from backend.app.services import email as email_service
from backend.app.services import email_design


class FakeClient:
    def __init__(self, responses):
        self.responses = iter(responses)
        self.calls = 0

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return None

    def post(self, url, *, headers, json):
        self.calls += 1
        self.payload = json
        response = next(self.responses)
        if isinstance(response, Exception):
            raise response
        return response


def _response(status_code: int, payload: dict | None = None) -> httpx.Response:
    request = httpx.Request("POST", email_service.RESEND_API_URL)
    return httpx.Response(status_code, request=request, json=payload or {})


@pytest.fixture
def configured_email(monkeypatch):
    monkeypatch.setattr(
        email_service,
        "get_settings",
        lambda: SimpleNamespace(
            APP_ENV="production",
            RESEND_API_KEY="test-key",
            RESEND_FROM_EMAIL="no-reply@sweezy.app",
            RESEND_FROM_NAME="Sweezy",
            SMTP_FROM=None,
            SMTP_USERNAME=None,
        ),
    )
    monkeypatch.setattr(email_service.time, "sleep", lambda _: None)


def test_email_delivery_retries_transient_provider_failures(monkeypatch, configured_email):
    fake_client = FakeClient([_response(503), _response(429), _response(200, {"id": "email_123"})])
    monkeypatch.setattr(email_service.httpx, "Client", lambda **_: fake_client)

    email_service._send_email(
        "person@example.com",
        subject="Subject",
        text_body="Body",
        email_type="verification",
    )

    assert fake_client.calls == 3


def test_email_delivery_does_not_retry_permanent_rejection(monkeypatch, configured_email):
    fake_client = FakeClient([_response(422)])
    monkeypatch.setattr(email_service.httpx, "Client", lambda **_: fake_client)
    captured = []
    monkeypatch.setattr(email_service.sentry_sdk, "capture_exception", captured.append)

    with pytest.raises(email_service.EmailDeliveryError):
        email_service._send_email(
            "person@example.com",
            subject="Subject",
            text_body="Body",
            email_type="password_reset",
        )

    assert fake_client.calls == 1
    assert len(captured) == 1


def test_email_delivery_retries_network_timeout(monkeypatch, configured_email):
    request = httpx.Request("POST", email_service.RESEND_API_URL)
    fake_client = FakeClient(
        [
            httpx.ReadTimeout("provider timeout", request=request),
            _response(200, {"id": "email_456"}),
        ]
    )
    monkeypatch.setattr(email_service.httpx, "Client", lambda **_: fake_client)

    email_service._send_email(
        "person@example.com",
        subject="Subject",
        text_body="Body",
        email_type="verification",
    )

    assert fake_client.calls == 2


def test_code_emails_carry_the_code_in_the_subject(monkeypatch):
    """Each code email gets its own subject so Gmail does not fold a resent code into the old thread."""
    sent: list[dict] = []
    monkeypatch.setattr(email_service, "_send_email", lambda to, **kw: sent.append(kw))
    email_service.send_verification_code_email("user@example.com", "482913", 15)
    email_service.send_password_reset_code_email("user@example.com", "105377", 15)
    assert sent[0]["subject"].startswith("482913")
    assert sent[1]["subject"].startswith("105377")
    assert sent[0]["subject"] != sent[1]["subject"]


def _every_mail(lang: str, day: date) -> list[email_design.Mail]:
    return [
        email_design.verification("482913", 15, lang, day),
        email_design.password_reset("482913", 15, lang, day),
        email_design.new_application("Koch", lang, day),
    ]


@pytest.mark.parametrize("lang", email_design.LANGUAGES)
@pytest.mark.parametrize("day", [date(2026, 12, 28), date(2027, 6, 1)])
def test_every_picture_in_the_html_travels_with_the_mail(lang, day):
    for mail in _every_mail(lang, day):
        assert set(re.findall(r"cid:([\w.-]+)", mail.html)) == set(mail.images)
        for item in email_design.attachments(mail.images):
            assert item["content_id"] == item["filename"]
            assert base64.b64decode(item["content"]).startswith(b"\xff\xd8")
        # Nothing to load from a website, and short enough that Gmail does not cut it off.
        assert "http" not in mail.html
        assert len(mail.html.encode()) < 100_000


def test_code_is_one_piece_of_text_so_it_copies_and_autofills():
    mail = email_design.verification("482913", 15, "uk")
    assert ">482913<" in mail.html
    assert "482913" in mail.text and "15" in mail.text


def test_mail_speaks_the_language_of_the_app_and_falls_back_to_ukrainian():
    assert [email_design.language(v) for v in ("de", "de-CH", "EN_us", "fr", "", None)] == ["de", "de", "en", "uk", "uk", "uk"]
    subjects = {email_design.verification("482913", 15, lang).subject for lang in email_design.LANGUAGES}
    assert len(subjects) == 3


def test_winter_pictures_follow_the_season_of_the_app():
    festive = [date(2026, 12, 1), date(2026, 12, 31), date(2027, 1, 7)]
    ordinary = [date(2026, 11, 30), date(2027, 1, 8), date(2027, 6, 1)]
    assert all(email_design.is_festive(day) for day in festive)
    assert not any(email_design.is_festive(day) for day in ordinary)


def test_job_title_cannot_inject_markup_or_header_lines():
    mail = email_design.new_application("<img src=x>\r\nBcc: a@example.com", "uk")
    assert "<img src=x>" not in mail.html
    assert "\n" not in mail.subject and "\r" not in mail.subject


def test_delivery_sends_the_inline_pictures(monkeypatch, configured_email):
    fake_client = FakeClient([_response(200, {"id": "email_789"})])
    monkeypatch.setattr(email_service.httpx, "Client", lambda **_: fake_client)
    email_service.send_verification_code_email("person@example.com", "482913", 15, "de")
    assert fake_client.payload["subject"].startswith("482913")
    assert 'lang="de"' in fake_client.payload["html"]
    assert {item["content_id"] for item in fake_client.payload["attachments"]} >= {"icon.jpg"}


@pytest.mark.parametrize(("header", "expected"), [({"X-App-Language": "de"}, "de"), ({}, "uk")])
def test_registration_passes_the_app_language_to_the_mail(monkeypatch, header, expected):
    from fastapi.testclient import TestClient

    from backend.app.main import app
    from backend.app.routers import auth

    seen = []
    monkeypatch.setattr(auth, "send_verification_code_email", lambda *args: seen.append(args[-1]))
    response = TestClient(app).post(
        "/api/v1/auth/register",
        json={"email": f"mail-{uuid.uuid4().hex}@example.com", "password": "Str0ng-Passw0rd!"},
        headers=header,
    )
    assert response.status_code == 201, response.text
    assert seen == [expected]


def test_every_letter_has_a_picture_of_its_own():
    summer = date(2027, 6, 1)
    letters = [
        email_design.verification("123456", 15, "uk", summer),
        email_design.password_reset("123456", 15, "uk", summer),
        email_design.new_application("Koch", "uk", summer),
    ]
    heroes = [name for mail in letters for name in mail.images if name != "icon.jpg"]
    assert len(set(heroes)) == len(letters)
    # The picture of an application is not one the app shows on every second page.
    assert "application.jpg" in heroes
    assert all((email_design.ASSETS / name).is_file() for name in heroes)
