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
from backend.app.dependencies import _free_week, refund_free_use
from backend.app.main import app
from backend.app.models import PremiumUsage
from backend.app.models.user import User
from backend.app.routers.ai import TRIP_FREE_USES_PER_WEEK
from backend.app.services.users import UserService


client = TestClient(app)


def _headers() -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(db, email=f"trip_{uuid.uuid4().hex}@example.com", password="StrongPass1!", email_verified=True)
        token = create_access_token(subject=user.id, is_admin=False, role=user.role)
        return {"Authorization": f"Bearer {token}"}, user.id


def _payload():
    return {
        "origin": "Zürich",
        "budget_chf": 80,
        "transport": "publicTransit",
        "weather": "rain",
        "family": True,
        "available_hours": 8,
        "language": "uk",
        "candidates": [
            {"id": "st-gallen", "title": "St. Gallen", "region": "SG", "route": "Train from Zürich", "tags": ["culture", "family"]},
            {"id": "aletsch", "title": "Aletsch", "region": "VS", "route": "Train and gondola", "tags": ["nature"]},
        ],
    }


def _post(headers: dict[str, str] | None):
    return client.post("/api/v1/ai/trip-plan", headers=headers, json=_payload())


def _make_plus(user_id: str) -> None:
    with SessionLocal() as db:
        db.get(User, user_id).subscription_status = "premium"
        db.commit()


def _set_used(user_id: str, free_uses: int, counted_at: datetime) -> None:
    with SessionLocal() as db:
        db.add(PremiumUsage(user_id=user_id, feature="trip_plan", free_uses=free_uses, updated_at=counted_at))
        db.commit()


def _used(user_id: str) -> int:
    with SessionLocal() as db:
        row = db.query(PremiumUsage).filter_by(user_id=user_id, feature="trip_plan").one_or_none()
        return row.free_uses if row else 0


@pytest.fixture
def ai(monkeypatch):
    """The AI answers with `reply`; change it to make the answer unusable."""
    reply = {"selected_place_id": "aletsch", "rationale": "Fits the budget.", "itinerary": ["Take the train"]}
    create = lambda **_kwargs: types.SimpleNamespace(output_text=json.dumps(reply))  # noqa: E731
    fake = types.SimpleNamespace(responses=types.SimpleNamespace(create=create))
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", "test-key")
    monkeypatch.setitem(sys.modules, "openai", types.SimpleNamespace(OpenAI=lambda **_kwargs: fake))
    return reply


def test_trip_plan_needs_an_account():
    assert _post(None).status_code in {401, 403}


def test_free_user_gets_ai_plans_within_the_weekly_limit(ai):
    headers, user_id = _headers()

    for used in range(1, TRIP_FREE_USES_PER_WEEK + 1):
        response = _post(headers)
        assert response.status_code == 200, response.text
        assert response.json()["generated_by_ai"] is True
        assert _used(user_id) == used


def test_free_user_over_the_weekly_limit_is_refused(ai):
    headers, user_id = _headers()
    _set_used(user_id, TRIP_FREE_USES_PER_WEEK, datetime.now(timezone.utc))

    response = _post(headers)

    assert response.status_code == 402
    detail = response.json()["detail"]
    resets_at = datetime.fromisoformat(detail.pop("resets_at"))
    assert detail == {"code": "plus_required", "feature": "trip_plan", "free_limit": TRIP_FREE_USES_PER_WEEK}
    assert timedelta(0) < resets_at - datetime.now(timezone.utc) <= timedelta(days=7, hours=1)
    assert _used(user_id) == TRIP_FREE_USES_PER_WEEK


@pytest.mark.parametrize("last_week", [1, TRIP_FREE_USES_PER_WEEK])
def test_a_new_week_starts_with_all_free_plans(ai, last_week):
    headers, user_id = _headers()
    _set_used(user_id, last_week, datetime.now(timezone.utc) - timedelta(days=8))

    statuses = [_post(headers).status_code for _ in range(TRIP_FREE_USES_PER_WEEK + 1)]

    assert statuses == [200] * TRIP_FREE_USES_PER_WEEK + [402]


def test_the_free_week_runs_from_monday_to_monday_in_zurich():
    # Sunday 22:30 UTC is already Monday in Zurich in summer, and still Sunday in winter.
    start, end = _free_week(datetime(2027, 7, 4, 22, 30, tzinfo=timezone.utc))
    assert (start.isoformat(), end.isoformat()) == ("2027-07-05T00:00:00+02:00", "2027-07-12T00:00:00+02:00")
    start, _ = _free_week(datetime(2027, 1, 3, 22, 30, tzinfo=timezone.utc))
    assert start.isoformat() == "2026-12-28T00:00:00+01:00"


def test_refund_does_not_move_last_weeks_uses_into_this_week():
    _, user_id = _headers()
    counted_at = datetime.now(timezone.utc) - timedelta(days=8)
    _set_used(user_id, 3, counted_at)

    with SessionLocal() as db:
        refund_free_use(db, user_id, "trip_plan")
        row = db.query(PremiumUsage).filter_by(user_id=user_id, feature="trip_plan").one()
        assert row.free_uses == 2
        assert row.updated_at.replace(tzinfo=timezone.utc) == counted_at


def test_plus_member_has_no_weekly_limit(ai):
    headers, user_id = _headers()
    _set_used(user_id, TRIP_FREE_USES_PER_WEEK, datetime.now(timezone.utc))
    _make_plus(user_id)

    for _ in range(TRIP_FREE_USES_PER_WEEK + 1):
        response = _post(headers)
        assert response.status_code == 200, response.text
        assert response.json()["generated_by_ai"] is True
    assert _used(user_id) == TRIP_FREE_USES_PER_WEEK


def test_plan_without_a_usable_ai_answer_costs_no_free_use(ai, monkeypatch):
    headers, user_id = _headers()

    ai["selected_place_id"] = "somewhere-else"
    response = _post(headers)
    assert (response.status_code, response.json()["generated_by_ai"]) == (200, False)
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", None)
    response = _post(headers)
    assert (response.status_code, response.json()["generated_by_ai"]) == (200, False)

    assert _used(user_id) == 0


def test_trip_plan_has_safe_catalog_fallback():
    headers, user_id = _headers()
    _make_plus(user_id)
    response = _post(headers)
    assert response.status_code == 200
    body = response.json()
    assert body["selected_place_id"] in {"st-gallen", "aletsch"}
    assert body["itinerary"]
    assert body["generated_by_ai"] is False
