"""Migration 0051 up and down, on SQLite and (in CI) on PostgreSQL."""
from __future__ import annotations

import importlib.util
from pathlib import Path

import pytest
import sqlalchemy as sa
from alembic.migration import MigrationContext
from alembic.operations import Operations

from backend.app.core.database import Base
from backend.app.core.database import engine as app_engine

SCHEMA = "job_search_migration"


@pytest.fixture
def connection():
    """An empty database of its own with the tables as the models describe them."""
    if app_engine.dialect.name == "sqlite":
        engine = sa.create_engine("sqlite://")
    else:
        with app_engine.begin() as setup:
            setup.execute(sa.text(f"DROP SCHEMA IF EXISTS {SCHEMA} CASCADE"))
            setup.execute(sa.text(f"CREATE SCHEMA {SCHEMA}"))
        engine = sa.create_engine(app_engine.url, connect_args={"options": f"-csearch_path={SCHEMA}"})
    with engine.begin() as connection:
        Base.metadata.create_all(connection)
        yield connection
    engine.dispose()
    if app_engine.dialect.name != "sqlite":
        with app_engine.begin() as setup:
            setup.execute(sa.text(f"DROP SCHEMA {SCHEMA} CASCADE"))


def _run(connection: sa.Connection, step: str) -> None:
    path = Path(__file__).resolve().parents[1] / "alembic" / "versions" / "0052_job_search.py"
    spec = importlib.util.spec_from_file_location("job_search_migration", path)
    migration = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(migration)
    with Operations.context(MigrationContext.configure(connection)):
        getattr(migration, step)()


def _shape(connection: sa.Connection) -> dict[str, tuple]:
    inspector = sa.inspect(connection)
    tables = [name for name in inspector.get_table_names() if name.startswith("job")]
    return {
        table: (
            {(column["name"], str(column["type"]), column["nullable"]) for column in inspector.get_columns(table)},
            {(index["name"], tuple(index["column_names"])) for index in inspector.get_indexes(table)},
        )
        for table in tables
    }


def _user(connection: sa.Connection, name: str) -> str:
    users = Base.metadata.tables["users"]
    user_id = f"{name:0<36}"
    connection.execute(sa.insert(users).values(id=user_id, email=f"{name}@example.org", hashed_password="x"))
    return user_id


def _job(connection: sa.Connection, job_id: str, **values) -> None:
    row = {
        "id": job_id, "source": "jooble", "source_job_id": job_id, "canonical_url": "https://x.ch", "title": "Koch",
        "apply_url": "https://x.ch", "country": "CH", "status": "active", "salary_currency": "CHF", "languages": "[]",
        "skills": "[]", "permit_requirements": "[]", "translations": "{}", "no_experience_required": False,
        "degree_required": False, "recognition_required": False, "is_verified": False, "is_promoted": False, **values,
    }  # fmt: skip
    names = ", ".join(row)
    connection.execute(sa.text(f"INSERT INTO jobs ({names}) VALUES ({', '.join(':' + name for name in row)})"), row)


def test_up_and_down_and_the_favourites_become_saved_vacancies(connection):
    as_models_say = _shape(connection)
    _run(connection, "downgrade")
    before = _shape(connection)
    assert "job_application_files" not in before and "job_source_budgets" not in before
    assert not {"occupation", "apply_kind"} & {name for name, _, _ in before["jobs"][0]}

    first, second = _user(connection, "a"), _user(connection, "b")
    _job(connection, "own", employer_id=first, source="sweezy", apply_url="sweezy://jobs/apply")
    _job(connection, "own-page", employer_id=first, source="sweezy")
    _job(connection, "outside", apply_url="sweezy://jobs/apply")
    favorite = sa.text(
        "INSERT INTO job_favorites (id, user_id, job_id, source, title, company, country, url)"
        " VALUES (:id, :user, :job, 'jooble', 'Koch', 'Firma', 'CH', 'https://x.ch')"
    )
    # More than one batch, and one vacancy the first person already follows.
    connection.execute(favorite, [{"id": f"f{n}", "user": first, "job": f"j{n}"} for n in range(1203)])
    connection.execute(favorite, {"id": "other", "user": second, "job": "j0"})
    connection.execute(
        sa.text(
            "INSERT INTO job_applications (id, user_id, job_id, job_title, source, job_url, status, cover_letter)"
            " VALUES ('kept', :user, 'j0', 'Koch', 'jooble', 'https://x.ch', 'interview', 'Mein Brief')"
        ),
        {"user": first},
    )

    _run(connection, "upgrade")
    assert _shape(connection) == as_models_say
    kinds = dict(connection.execute(sa.text("SELECT id, apply_kind FROM jobs")).all())
    assert kinds == {"own": "in_app", "own-page": "website", "outside": "website"}
    rows = connection.execute(
        sa.text("SELECT user_id, job_id, status, cover_letter, company FROM job_applications")
    ).all()
    assert len(rows) == 1204 and len({(row.user_id, row.job_id) for row in rows}) == 1204
    assert [row.status for row in rows if row.job_id == "j0"].count("interview") == 1
    assert (second, "j0", "saved", None, "Firma") in [tuple(row) for row in rows]
    assert connection.scalar(sa.text("SELECT COUNT(*) FROM job_favorites")) == 1204

    # A second run after a downgrade adds nothing twice.
    _run(connection, "downgrade")
    assert _shape(connection) == before
    _run(connection, "upgrade")
    assert connection.scalar(sa.text("SELECT COUNT(*) FROM job_applications")) == 1204
