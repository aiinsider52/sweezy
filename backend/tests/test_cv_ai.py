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
from backend.app.routers.ai import (
    CVEducation,
    CVExperience,
    CVImproveRequest,
    CVLanguage,
    CVPersonal,
    CVResumePayload,
    _fallback_improve,
    _fallback_translation,
)
from backend.app.services.users import UserService


client = TestClient(app)


def _resume() -> CVResumePayload:
    return CVResumePayload(
        personal=CVPersonal(
            fullName="Olena Kovalenko",
            title="Менеджер проєктів",
            email="olena@example.com",
            phone="+41 79 123 45 67",
            location="Zürich",
            summary="Керувала 4 проєктами з бюджетом 50 000 CHF.",
        ),
        experience=[
            CVExperience(
                id="experience-1",
                role="Менеджер",
                company="Example AG",
                period="2022–2025",
                location="Zürich",
                achievements="Керувала 4 проєктами\nСкоротила витрати на 12%",
            )
        ],
        education=[
            CVEducation(
                id="education-1",
                school="Київський університет",
                degree="Магістр економіки",
                period="2016–2021",
                details="Диплом з відзнакою",
            )
        ],
        languages=[CVLanguage(id="language-1", name="Українська", level="Рідна")],
        skills=["Управління проєктами", "Excel"],
        hobbies=["Біг"],
    )


def test_improve_fallback_preserves_source_facts_without_boilerplate():
    resume = _resume()
    request = CVImproveRequest(**resume.model_dump(), target="experience:experience-1")

    result = _fallback_improve(request)

    assert result == "• Керувала 4 проєктами\n• Скоротила витрати на 12%"
    assert "стейкхолдерами" not in result


def test_translation_fallback_preserves_complete_structured_cv():
    resume = _resume()

    result = _fallback_translation(resume)

    assert result.generated_by_ai is False
    assert result.personal == resume.personal
    assert result.experience == resume.experience
    assert result.education == resume.education
    assert result.languages == resume.languages
    assert result.skills == resume.skills
    assert result.hobbies == resume.hobbies


def _headers(*, plus: bool = False) -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(db, email=f"cv_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True)
        if plus:
            user.subscription_status = "premium"
            user.subscription_expire_at = datetime.now(timezone.utc) + timedelta(days=30)
            db.commit()
        return {"Authorization": f"Bearer {create_access_token(subject=user.id, is_admin=False, role=user.role)}"}, user.id


def _used(user_id: str) -> int:
    with SessionLocal() as db:
        row = db.query(PremiumUsage).filter_by(user_id=user_id, feature="cv_tools").one_or_none()
        return row.free_uses if row else 0


def _openai_answers(monkeypatch, answer):
    """`answer` is the text the model returns, or an exception it raises."""
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", "test-key")

    def create(**_kwargs):
        if isinstance(answer, Exception):
            raise answer
        return types.SimpleNamespace(output_text=answer)

    fake = types.SimpleNamespace(responses=types.SimpleNamespace(create=create))
    monkeypatch.setitem(sys.modules, "openai", types.SimpleNamespace(OpenAI=lambda **_kwargs: fake))


def _request(path: str) -> dict:
    body = _resume().model_dump()
    return {**body, "target": "experience:experience-1"} if path == "cv-improve" else body


@pytest.mark.parametrize("path", ["cv-improve", "cv-translate"])
@pytest.mark.parametrize("answer", [None, "", RuntimeError("upstream is down")])
def test_cv_tools_give_the_free_use_back_without_an_ai_answer(monkeypatch, path, answer):
    if answer is None:
        monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", None)
    else:
        _openai_answers(monkeypatch, answer)
    headers, user_id = _headers()

    response = client.post(f"/api/v1/ai/{path}", headers=headers, json=_request(path))

    assert response.status_code == 200
    assert response.json()["generated_by_ai"] is False
    assert _used(user_id) == 0


@pytest.mark.parametrize("path", ["cv-improve", "cv-translate"])
def test_cv_tools_spend_one_free_use_on_an_ai_answer(monkeypatch, path):
    _openai_answers(monkeypatch, "Team geführt" if path == "cv-improve" else json.dumps(_resume().model_dump()))
    headers, user_id = _headers()

    response = client.post(f"/api/v1/ai/{path}", headers=headers, json=_request(path))

    assert response.json()["generated_by_ai"] is True
    assert _used(user_id) == 1


def test_a_failed_answer_does_not_bank_free_uses_for_plus_members(monkeypatch):
    _openai_answers(monkeypatch, RuntimeError("upstream is down"))
    headers, user_id = _headers(plus=True)
    with SessionLocal() as db:
        db.add(PremiumUsage(user_id=user_id, feature="cv_tools", free_uses=2))
        db.commit()

    client.post("/api/v1/ai/cv-improve", headers=headers, json=_request("cv-improve"))

    assert _used(user_id) == 2
