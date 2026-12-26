"""Job search: what a vacancy asks for, applications with a file, request budgets

Revision ID: 0052_job_search
Revises: 0051_business_launch
"""

from uuid import uuid4

import sqlalchemy as sa
from alembic import op

revision = "0052_job_search"
down_revision = "0051_business_launch"
branch_labels = None
depends_on = None

BATCH = 500


def _timestamp(name: str) -> sa.Column:
    return sa.Column(name, sa.DateTime(timezone=True), nullable=True)


JOB_COLUMNS = (
    lambda: sa.Column("occupation", sa.String(24), nullable=True),
    lambda: sa.Column("german_level", sa.String(4), nullable=True),
    lambda: sa.Column("german_level_stated", sa.Boolean(), server_default=sa.false(), nullable=False),
    lambda: sa.Column("requirement_codes", sa.JSON(), nullable=True),
    lambda: sa.Column("apply_kind", sa.String(10), server_default="website", nullable=False),
    lambda: sa.Column("apply_email", sa.String(254), nullable=True),
    lambda: sa.Column("apply_documents", sa.JSON(), nullable=True),
    lambda: sa.Column("derived_version", sa.SmallInteger(), server_default="0", nullable=False),
)
APPLICATION_COLUMNS = (
    lambda: sa.Column("channel", sa.String(10), nullable=True),
    lambda: sa.Column("candidate_name", sa.String(150), nullable=True),
    lambda: sa.Column("candidate_phone", sa.String(40), nullable=True),
    lambda: sa.Column("contact_email", sa.String(254), nullable=True),
    lambda: _timestamp("consent_at"),
    lambda: sa.Column("consent_version", sa.String(20), nullable=True),
    lambda: _timestamp("employer_notified_at"),
    lambda: _timestamp("employer_opened_at"),
    lambda: sa.Column("notice_attempts", sa.SmallInteger(), server_default="0", nullable=False),
    lambda: _timestamp("notice_failed_at"),
    lambda: _timestamp("personal_data_deleted_at"),
)


def _favorites_become_saved_applications(connection: sa.Connection) -> None:
    """The new app knows one list only. The favourites stay where they are for version 2.4."""
    favorites = sa.table(
        "job_favorites",
        *(sa.column(name) for name in ("user_id", "job_id", "source", "title", "company", "location", "url")),
        sa.column("created_at", sa.DateTime(timezone=True)),
    )
    applications = sa.table(
        "job_applications",
        *(
            sa.column(name)
            for name in ("id", "user_id", "job_id", "job_title", "company", "location", "source", "job_url", "status")
        ),
        sa.column("created_at", sa.DateTime(timezone=True)),
        sa.column("updated_at", sa.DateTime(timezone=True)),
    )
    known = sa.exists().where(
        applications.c.user_id == favorites.c.user_id, applications.c.job_id == favorites.c.job_id
    )
    rows = connection.execute(sa.select(favorites).where(~known)).all()
    for start in range(0, len(rows), BATCH):
        connection.execute(
            sa.insert(applications),
            [
                {
                    "id": str(uuid4()),
                    "user_id": row.user_id,
                    "job_id": row.job_id,
                    "job_title": row.title,
                    "company": row.company,
                    "location": row.location,
                    "source": row.source,
                    "job_url": row.url,
                    "status": "saved",
                    "created_at": row.created_at,
                    "updated_at": row.created_at,
                }
                for row in rows[start : start + BATCH]
            ],
        )


def upgrade() -> None:
    for column in JOB_COLUMNS:
        op.add_column("jobs", column())
    op.create_index("ix_jobs_occupation", "jobs", ["occupation"])
    op.create_index("ix_jobs_country_status_posted", "jobs", ["country", "status", "posted_at"])
    for column in APPLICATION_COLUMNS:
        op.add_column("job_applications", column())

    op.create_table(
        "job_application_files",
        sa.Column(
            "application_id",
            sa.String(36),
            sa.ForeignKey("job_applications.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("filename", sa.String(120), nullable=False),
        sa.Column("size_bytes", sa.Integer(), nullable=False),
        sa.Column("sha256", sa.String(64), nullable=False),
        sa.Column("content", sa.LargeBinary(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_job_application_files_user_id", "job_application_files", ["user_id"])
    op.create_index("ix_job_application_files_created_at", "job_application_files", ["created_at"])
    op.create_table(
        "job_source_budgets",
        sa.Column("source", sa.String(20), primary_key=True),
        sa.Column("scope", sa.String(20), primary_key=True),
        sa.Column("day", sa.Date(), nullable=True),
        sa.Column("used", sa.Integer(), server_default="0", nullable=False),
        sa.Column("cursor", sa.Integer(), server_default="0", nullable=False),
        _timestamp("round_started_at"),
        _timestamp("covered_since"),
    )
    op.create_table(
        "job_live_searches",
        sa.Column("key", sa.String(64), primary_key=True),
        sa.Column("fetched_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index("ix_job_live_searches_fetched_at", "job_live_searches", ["fetched_at"])

    connection = op.get_bind()
    connection.execute(
        sa.text(
            "UPDATE jobs SET apply_kind = 'in_app' WHERE employer_id IS NOT NULL AND apply_url LIKE 'sweezy://%'"
        )
    )
    _favorites_become_saved_applications(connection)


def downgrade() -> None:
    """The saved rows made from favourites stay: nobody can tell them from the others any more."""
    op.drop_table("job_live_searches")
    op.drop_table("job_source_budgets")
    op.drop_table("job_application_files")
    for column in reversed(APPLICATION_COLUMNS):
        op.drop_column("job_applications", column().name)
    op.drop_index("ix_jobs_country_status_posted", table_name="jobs")
    op.drop_index("ix_jobs_occupation", table_name="jobs")
    for column in reversed(JOB_COLUMNS):
        op.drop_column("jobs", column().name)
