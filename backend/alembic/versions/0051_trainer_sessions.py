"""Conversations with the speaking trainer: counters only, no text

Revision ID: 0051_trainer_sessions
Revises: 0050_seed_languages
"""

import sqlalchemy as sa
from alembic import op

revision = "0051_trainer_sessions"
down_revision = "0050_seed_languages"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "trainer_sessions",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("scene", sa.String(16), nullable=False),
        sa.Column("level", sa.String(2), nullable=False),
        sa.Column("country", sa.String(2), nullable=False),
        sa.Column("is_plus", sa.Boolean(), nullable=False),
        sa.Column("turns", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("calls", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("summaries", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("pending_until", sa.DateTime(timezone=True), nullable=True),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("finished_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.create_index("ix_trainer_sessions_user_started", "trainer_sessions", ["user_id", "started_at"])


def downgrade() -> None:
    op.drop_index("ix_trainer_sessions_user_started", table_name="trainer_sessions")
    op.drop_table("trainer_sessions")
