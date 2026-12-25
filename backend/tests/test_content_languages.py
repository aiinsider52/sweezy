from __future__ import annotations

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


def _languages(db: Session, model) -> dict[str, str]:
    db.expire_all()
    return {row.id: row.language for row in db.query(model)}


def _run_migration(db: Session) -> None:
    path = Path(__file__).resolve().parents[1] / "alembic" / "versions" / "0050_seed_languages.py"
    spec = importlib.util.spec_from_file_location("seed_languages", path)
    migration = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(migration)
    with Operations.context(MigrationContext.configure(db.connection())):
        migration.upgrade()


def test_seed_keeps_the_language_of_each_item(seeded):
    assert Counter(_languages(seeded, Checklist).values()) == {"uk": 12, "en": 9}
    assert Counter(_languages(seeded, Guide).values()) == {"uk": 95, "en": 11, "de": 11}


def test_migration_corrects_what_the_old_seed_wrote(seeded):
    expected = {model: _languages(seeded, model) for model in (Guide, Checklist)}
    for model in expected:
        seeded.execute(update(model).values(language="uk"))

    _run_migration(seeded)
    assert {model: _languages(seeded, model) for model in expected} == expected
    _run_migration(seeded)
    assert {model: _languages(seeded, model) for model in expected} == expected


def test_migration_leaves_edited_rows_alone(seeded):
    translated, relabelled = "660e8400-e29b-41d4-a716-446655440001", "660e8400-e29b-41d4-a716-446655440002"
    seeded.execute(update(Checklist).values(language="uk"))
    seeded.execute(update(Checklist).where(Checklist.id == translated).values(title="Перші 7 днів у Швейцарії"))
    seeded.execute(update(Checklist).where(Checklist.id == relabelled).values(language="ru"))

    _run_migration(seeded)
    languages = _languages(seeded, Checklist)
    assert (languages[translated], languages[relabelled]) == ("uk", "ru")
    assert Counter(languages.values()) == {"uk": 13, "en": 7, "ru": 1}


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
