from __future__ import annotations

import hashlib
import importlib.util
from collections import Counter
from pathlib import Path
from uuid import uuid4

import pytest
from alembic.migration import MigrationContext
from alembic.operations import Operations
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, update
from sqlalchemy.orm import Session

from backend.app.core.database import Base, SessionLocal
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.checklist import Checklist
from backend.app.models.guide import Guide
from backend.app.models.user import User
from backend.app.services import ChecklistService, GuideService
from backend.app.services import content_seed
from backend.app.services.content_seed import _seed_checklists, _seed_dir, _seed_guides

client = TestClient(app)


@pytest.fixture
def seeded():
    """A database of its own: the seed only fills empty tables."""
    engine = create_engine("sqlite://")
    Base.metadata.create_all(engine)
    with Session(engine) as db:
        _seed_guides(db, _seed_dir())
        _seed_checklists(db, _seed_dir())
        yield db
    engine.dispose()


def _state(db: Session, model) -> dict[str, tuple[str, str, bool]]:
    db.expire_all()
    return {row.id: (row.language, row.status, row.is_published) for row in db.query(model)}


def _as_the_old_seed_left_it(db: Session) -> None:
    for model in (Guide, Checklist):
        db.execute(update(model).values(language="uk", status="published", is_published=True))


def _run_migration(db: Session) -> None:
    path = Path(__file__).resolve().parents[1] / "alembic" / "versions" / "0050_seed_languages.py"
    spec = importlib.util.spec_from_file_location("seed_languages", path)
    migration = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(migration)
    with Operations.context(MigrationContext.configure(db.connection())):
        migration.upgrade()


def test_seed_keeps_the_language_of_each_item(seeded):
    for model, expected in ((Checklist, {"uk": 12, "en": 9}), (Guide, {"uk": 95, "en": 11, "de": 11})):
        assert Counter(language for language, _, _ in _state(seeded, model).values()) == expected


def test_migration_hides_the_english_and_german_rows(seeded):
    _as_the_old_seed_left_it(seeded)

    _run_migration(seeded)
    guides, checklists = _state(seeded, Guide), _state(seeded, Checklist)
    assert Counter(guides.values()) == {
        ("uk", "published", True): 95, ("en", "draft", False): 11, ("de", "draft", False): 11
    }
    assert Counter(checklists.values()) == {("uk", "published", True): 12, ("en", "draft", False): 9}
    _run_migration(seeded)
    assert (_state(seeded, Guide), _state(seeded, Checklist)) == (guides, checklists)


@pytest.mark.parametrize("service, model, ukrainian", [(GuideService, Guide, 95), (ChecklistService, Checklist, 12)])
def test_app_gets_an_empty_list_for_english_and_german(seeded, service, model, ukrainian):
    """Version 2.4 shows its own full set for a language only while the server has nothing in it."""
    _as_the_old_seed_left_it(seeded)
    _run_migration(seeded)
    served = {language: service.list(seeded, limit=1000, language=language) for language in ("uk", "en", "de", None)}
    assert {language: len(rows) for language, rows in served.items()} == {
        "uk": ukrainian, "en": 0, "de": 0, None: ukrainian
    }


def test_new_database_ends_in_the_same_state(seeded):
    """There the migration finds empty tables, and the seed runs after it."""
    fresh = _state(seeded, Guide), _state(seeded, Checklist)
    _as_the_old_seed_left_it(seeded)
    _run_migration(seeded)
    assert (_state(seeded, Guide), _state(seeded, Checklist)) == fresh


def test_hidden_rows_are_not_seeded_again(seeded):
    _as_the_old_seed_left_it(seeded)
    _run_migration(seeded)
    assert (_seed_guides(seeded, _seed_dir()), _seed_checklists(seeded, _seed_dir())) == (0, 0)


def test_migration_leaves_edited_rows_alone(seeded):
    translated, relabelled, archived = (f"660e8400-e29b-41d4-a716-44665544000{number}" for number in (1, 2, 3))
    _as_the_old_seed_left_it(seeded)
    seeded.execute(update(Checklist).where(Checklist.id == translated).values(title="Перші 7 днів у Швейцарії"))
    seeded.execute(update(Checklist).where(Checklist.id == relabelled).values(language="ru"))
    seeded.execute(update(Checklist).where(Checklist.id == archived).values(status="archived"))

    _run_migration(seeded)
    checklists = _state(seeded, Checklist)
    assert checklists[translated] == ("uk", "published", True)
    assert checklists[relabelled] == ("ru", "published", True)
    assert checklists[archived] == ("uk", "archived", True)
    assert Counter(status for _, status, _ in checklists.values()) == {"published": 14, "draft": 6, "archived": 1}


def test_outdated_texts_are_corrected_and_edited_ones_are_not(seeded, monkeypatch):
    new = seeded.get(Guide, "transport-uk-004")
    title, content = new.title, new.content
    old = "Подорожі — потрібен дозвіл"
    monkeypatch.setitem(content_seed.OUTDATED_GUIDES, "transport-uk-004", hashlib.sha256(old.encode()).hexdigest())
    seeded.execute(update(Guide).where(Guide.id == "transport-uk-004").values(
        title="Подорожі з статусом S", content=old, slug="trips", is_published=False, status="draft"))
    seeded.execute(update(Guide).where(Guide.id == "doc-uk-002").values(content="Змінено в адмінці"))
    seeded.commit()

    assert content_seed._correct_outdated_guides(seeded, _seed_dir()) == 1
    seeded.expire_all()
    guide = seeded.get(Guide, "transport-uk-004")
    assert (guide.title, guide.content) == (title, content)
    assert guide.source_url.startswith("https://www.sem.admin.ch") and guide.verified_at
    assert (guide.slug, guide.status, guide.is_published) == ("trips", "draft", False)
    assert seeded.get(Guide, "doc-uk-002").content == "Змінено в адмінці"
    assert content_seed._correct_outdated_guides(seeded, _seed_dir()) == 0


def test_every_outdated_text_has_a_new_one_in_the_seeds(seeded):
    for guide_id in content_seed.OUTDATED_GUIDES:
        digest = hashlib.sha256(seeded.get(Guide, guide_id).content.encode()).hexdigest()
        assert digest not in content_seed._outdated_digests(guide_id), guide_id


def test_a_guide_corrected_twice_is_replaced_from_either_text(seeded, monkeypatch):
    new = seeded.get(Guide, "finance-uk-001").content
    assert "7258 CHF" in new and "7056" not in new
    texts = ("Перший старий текст", "Другий старий текст")
    monkeypatch.setitem(content_seed.OUTDATED_GUIDES, "finance-uk-001",
                        tuple(hashlib.sha256(text.encode()).hexdigest() for text in texts))
    for text in texts:
        seeded.execute(update(Guide).where(Guide.id == "finance-uk-001").values(content=text))
        seeded.commit()
        assert content_seed._correct_outdated_guides(seeded, _seed_dir()) == 1
        seeded.expire_all()
        assert seeded.get(Guide, "finance-uk-001").content == new


@pytest.fixture
def admin_headers():
    email = f"languages-{uuid4().hex}@example.com"
    with SessionLocal() as db:
        user = User(email=email, hashed_password="x", is_superuser=True, role="admin")
        db.add(user)
        db.commit()
        token = create_access_token(subject=user.id, is_admin=True, role="admin")
    yield {"Authorization": f"Bearer {token}"}


@pytest.mark.parametrize(
    "kind, model, app_shape",
    [("checklists", Checklist, {"steps": [{"title": "Step"}], "items": None}), ("guides", Guide, {"slug": None})],
)
def test_import_keeps_the_language(admin_headers, kind, model, app_shape):
    mark = uuid4().hex
    items = [
        {"title": f"{mark} server en", "slug": f"{mark}-1", "language": "en"},
        {"title": f"{mark} server none", "slug": f"{mark}-2"},
        {"title": f"{mark} app de", "language": "de", **app_shape},
        {"title": f"{mark} app none", "language": None, **app_shape},
    ]
    response = client.post(f"/api/v1/admin/import/{kind}", json={"items": items}, headers=admin_headers)
    assert response.json() == {"created": 4}

    with SessionLocal() as db:
        rows = db.query(model).filter(model.title.startswith(mark)).all()
        languages = {row.title.removeprefix(f"{mark} "): row.language for row in rows}
        for row in rows:
            db.delete(row)
        db.commit()
    assert languages == {"server en": "en", "server none": "uk", "app de": "de", "app none": "uk"}
