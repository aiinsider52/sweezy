"""Guards shared by all AI endpoints: the schema OpenAI gets is valid in strict mode, the reply still has to
fit our own model, and a request that is refused before it reaches the AI does not cost a free use."""

import json
import sys
import types
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from backend.app.core.config import get_settings
from backend.app.core.database import SessionLocal
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models import PremiumUsage
from backend.app.services.users import UserService

client = TestClient(app)

CV = {
    "personal": {"fullName": "Olena K", "title": "Медсестра", "summary": "10 років у лікарні"},
    "education": [{"id": "edu-1", "school": "Медколедж", "degree": "Диплом", "period": "2010–2014"}],
    "experience": [{"id": None, "role": "Медсестра", "company": "Лікарня №1", "achievements": "Хірургія"}],
    "languages": [{"name": "Німецька", "level": "A2"}],
    "skills": ["Догляд"],
}
JOB = {"title": "Pflegefachfrau HF", "company": "Spital Zürich"}

REQUESTS = {
    "ask-sweezy": {
        "question": "How do I register in Zürich?",
        "documents": [{
            "id": "guide-1", "title": "Register in Zürich", "excerpt": "Register within 14 days.",
            "source_url": "https://www.zh.ch/de/migration-integration.html", "source_title": "Kanton Zürich",
            "verified_at": "2026-11-01T00:00:00Z",
        }],
    },
    "trip-plan": {
        "origin": "Zürich", "budget_chf": 80, "transport": "publicTransit", "weather": "any", "available_hours": 8,
        "candidates": [{"id": "aletsch", "title": "Aletsch", "region": "VS", "route": "Train and gondola"}],
    },
    "cv-improve": {**CV, "target": "summary"},
    "cv-translate": CV,
    "letter-explain": {"text": "Steueramt Zürich, Rechnung CHF 120, zahlbar innert 30 Tagen.", "today": "2026-11-23"},
    "application-kit": {"job": JOB, "cv": CV},
    "interview-turn": {"job": JOB},
}
REPLIES = {
    "ask-sweezy": {
        "answer": "Within 14 days [1].", "cited_source_ids": [1], "confidence": "medium",
        "follow_up_questions": [], "requires_professional": False,
    },
    "trip-plan": {"selected_place_id": "aletsch", "rationale": "Fits the budget.", "itinerary": ["Take the train"]},
    "cv-translate": {**CV, "hobbies": []},
    "letter-explain": {
        "sender": "Steueramt", "sender_address": "", "category": "tax", "title": "Рахунок", "summary": "Сплати податок",
        "what_they_want": "Сплатити", "urgency": "high", "deadline": "", "deadline_label": "", "amount": "120",
        "currency": "CHF", "steps": [], "reply_needed": False, "reply_language": "", "reply_letter": "",
        "specialist": "none", "warnings": [],
    },
    "application-kit": {
        "fit_score": 70, "verdict": "Добре", "strengths": [], "gaps": [{"title": "B2", "advice": "Курс"}],
        "cv_summary": "Pflegefachfrau", "cover_letter": "Guten Tag", "email_subject": "Bewerbung",
        "email_body": "Im Anhang", "interview_questions": [],
    },
    "interview-turn": {
        "feedback": "", "score": 0, "better_answer": "", "next_question": "Warum wir?", "final_summary": "",
        "overall_score": 0,
    },
}
# Path -> quota feature and number of free uses.
METERED = {
    "trip-plan": ("trip_plan", 3),
    "cv-improve": ("cv_tools", 3),
    "cv-translate": ("cv_tools", 3),
    "letter-explain": ("letter_explain", 3),
    "application-kit": ("career_kit", 3),
    "interview-turn": ("interview_turns", 14),
}


def _headers(*, plus: bool = False) -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(db, email=f"guard_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True)
        if plus:
            user.subscription_status = "premium"
            user.subscription_expire_at = datetime.now(timezone.utc) + timedelta(days=30)
            db.commit()
        return {"Authorization": f"Bearer {create_access_token(subject=user.id, is_admin=False, role=user.role)}"}, user.id


def _post(path: str, headers: dict[str, str], body: dict | None = None):
    return client.post(f"/api/v1/ai/{path}", headers=headers, json=REQUESTS[path] if body is None else body)


def _openai_answers(monkeypatch, answer: str) -> dict:
    """Fake the SDK; returns the arguments of the last responses.create call."""
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", "test-key")
    captured: dict = {}

    def create(**kwargs):
        captured.update(kwargs)
        return types.SimpleNamespace(output_text=answer)

    fake = types.SimpleNamespace(responses=types.SimpleNamespace(create=create))
    monkeypatch.setitem(sys.modules, "openai", types.SimpleNamespace(OpenAI=lambda **_kwargs: fake))
    return captured


def _used(user_id: str, feature: str) -> int:
    with SessionLocal() as db:
        row = db.query(PremiumUsage).filter_by(user_id=user_id, feature=feature).one_or_none()
        return row.free_uses if row else 0


def _set_used(user_id: str, feature: str, free_uses: int) -> None:
    with SessionLocal() as db:
        db.add(PremiumUsage(user_id=user_id, feature=feature, free_uses=free_uses))
        db.commit()


def _post_until_rate_limited(path: str, headers: dict[str, str]) -> None:
    for _ in range(50):
        if _post(path, headers).status_code == 429:
            return
    pytest.fail(f"{path} was never rate limited")


# --- Strict schemas ------------------------------------------------------------------------------

def _assert_strict(node: dict, root: dict, where: str) -> None:
    if "$ref" in node:
        assert set(node) == {"$ref"}, where
        assert node["$ref"].removeprefix("#/$defs/") in root["$defs"], where
        return
    allowed = {"type", "description", "enum", "const", "anyOf", "items", "properties", "required", "additionalProperties"}
    assert set(node) - ({"$defs"} if node is root else set()) <= allowed, where
    assert "type" in node or "anyOf" in node, where
    if node.get("type") == "object":
        assert node["additionalProperties"] is False, where
        assert node["properties"] and sorted(node["required"]) == sorted(node["properties"]), where
    if node.get("type") == "array":
        assert "items" in node, where
        _assert_strict(node["items"], root, f"{where}[]")
    for index, option in enumerate(node.get("anyOf", [])):
        _assert_strict(option, root, f"{where}|{index}")
    for name, prop in node.get("properties", {}).items():
        _assert_strict(prop, root, f"{where}.{name}")


@pytest.mark.parametrize("path", list(REPLIES))
def test_schema_sent_to_openai_is_valid_in_strict_mode(monkeypatch, path):
    captured = _openai_answers(monkeypatch, json.dumps(REPLIES[path]))
    headers, _ = _headers(plus=True)

    response = _post(path, headers)

    assert response.status_code == 200, response.text
    assert response.json().get("generated_by_ai", True) is True
    sent = captured["text"]["format"]
    assert sent["type"] == "json_schema" and sent["strict"] is True
    schema = sent["schema"]
    assert schema["type"] == "object"
    _assert_strict(schema, schema, path)
    for name, definition in schema.get("$defs", {}).items():
        _assert_strict(definition, schema, name)
    assert set(schema["properties"]) == set(REPLIES[path])


def test_cv_schema_keeps_fields_named_like_schema_keywords(monkeypatch):
    captured = _openai_answers(monkeypatch, json.dumps(REPLIES["cv-translate"]))
    headers, _ = _headers(plus=True)

    _post("cv-translate", headers)

    definitions = captured["text"]["format"]["schema"]["$defs"]
    assert definitions["CVPersonal"]["properties"]["title"] == {"type": "string"}
    assert definitions["CVEducation"]["properties"]["id"] == {"anyOf": [{"type": "string"}, {"type": "null"}]}


@pytest.mark.parametrize("path, broken", [
    ("ask-sweezy", {"confidence": "certain"}),
    ("ask-sweezy", {"follow_up_questions": ["?"] * 4}),
    ("trip-plan", {"itinerary": ["step"] * 7}),
    ("trip-plan", {"rationale": "x" * 501}),
    ("cv-translate", {"languages": [{"id": None, "name": "Deutsch", "level": "x" * 61}]}),
])
def test_reply_outside_our_own_limits_is_not_used(monkeypatch, path, broken):
    _openai_answers(monkeypatch, json.dumps({**REPLIES[path], **broken}))
    headers, _ = _headers(plus=True)

    response = _post(path, headers)

    assert response.status_code == 200
    assert response.json()["generated_by_ai"] is False


# --- Free uses -----------------------------------------------------------------------------------

@pytest.mark.parametrize("path", list(METERED))
def test_rate_limited_request_costs_no_free_use(monkeypatch, path):
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", None)
    feature, _ = METERED[path]
    headers, user_id = _headers()
    # One use really spent earlier: a refused request must not give that one back.
    _set_used(user_id, feature, 1)

    _post_until_rate_limited(path, headers)
    assert _used(user_id, feature) == 1

    for _ in range(3):
        _post(path, headers)
    assert _used(user_id, feature) == 1


@pytest.mark.parametrize("path", list(METERED))
def test_invalid_body_costs_no_free_use(path):
    feature, _ = METERED[path]
    headers, user_id = _headers()

    assert _post(path, headers, {}).status_code == 422

    assert _used(user_id, feature) == 0


@pytest.mark.parametrize("path", list(METERED))
def test_quota_still_ends_after_the_free_uses(monkeypatch, path):
    _openai_answers(monkeypatch, json.dumps(REPLIES.get(path, "Besserer Text")))
    feature, free_limit = METERED[path]
    headers, user_id = _headers()
    _set_used(user_id, feature, free_limit - 1)

    assert _post(path, headers).status_code == 200
    blocked = [_post(path, headers) for _ in range(12)]

    # Refused by the quota, and neither the quota nor an invalid body gives a use back.
    assert {response.status_code for response in blocked} == {402}
    detail = blocked[0].json()["detail"]
    assert ("resets_at" in detail) is (path == "trip-plan")  # the only weekly one
    detail.pop("resets_at", None)
    assert detail == {"code": "plus_required", "feature": feature, "free_limit": free_limit}
    assert _post(path, headers, {}).status_code == 402
    assert _used(user_id, feature) == free_limit


def test_rate_limited_plus_member_does_not_bank_free_uses(monkeypatch):
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", None)
    headers, user_id = _headers(plus=True)
    _set_used(user_id, "cv_tools", 2)

    _post_until_rate_limited("cv-translate", headers)

    assert _used(user_id, "cv_tools") == 2


def test_refund_keeps_uses_counted_by_a_parallel_request(monkeypatch):
    """A second request is counted while the first one waits for the AI, then the first one fails."""
    headers, user_id = _headers()
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", "test-key")

    def create(**_kwargs):
        with SessionLocal() as db:
            db.query(PremiumUsage).filter_by(user_id=user_id, feature="cv_tools").one().free_uses += 1
            db.commit()
        raise RuntimeError("upstream is down")

    fake = types.SimpleNamespace(responses=types.SimpleNamespace(create=create))
    monkeypatch.setitem(sys.modules, "openai", types.SimpleNamespace(OpenAI=lambda **_kwargs: fake))

    assert _post("cv-translate", headers).json()["generated_by_ai"] is False

    assert _used(user_id, "cv_tools") == 1
