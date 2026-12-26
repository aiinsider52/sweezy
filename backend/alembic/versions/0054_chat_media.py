"""Photos and voice messages in the chat

Revision ID: 0054_chat_media
Revises: 0053_trainer_sessions
"""

import sqlalchemy as sa
from alembic import op

revision = "0054_chat_media"
down_revision = "0053_trainer_sessions"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "chat_media",
        sa.Column(
            "message_id", sa.String(36), sa.ForeignKey("chat_messages.id", ondelete="CASCADE"), primary_key=True
        ),
        sa.Column("sender_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("kind", sa.String(10), nullable=False),
        sa.Column("caption", sa.String(1000), nullable=True),
        sa.Column("size_bytes", sa.Integer(), nullable=False),
        sa.Column("width", sa.Integer(), nullable=True),
        sa.Column("height", sa.Integer(), nullable=True),
        sa.Column("tone", sa.String(6), nullable=True),
        sa.Column("duration_ms", sa.Integer(), nullable=True),
        sa.Column("waveform", sa.String(48), nullable=True),
        sa.Column("played_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("removed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("purged_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("kind IN ('photo', 'voice')", name="ck_chat_media_kind"),
    )
    op.create_index("ix_chat_media_sender_created", "chat_media", ["sender_id", "created_at"])
    op.create_index("ix_chat_media_removed", "chat_media", ["removed_at"])
    op.create_table(
        "chat_media_files",
        sa.Column(
            "message_id", sa.String(36), sa.ForeignKey("chat_media.message_id", ondelete="CASCADE"), primary_key=True
        ),
        sa.Column("variant", sa.String(8), primary_key=True),
        sa.Column("data", sa.LargeBinary(), nullable=False),
    )


def downgrade() -> None:
    op.drop_table("chat_media_files")
    op.drop_table("chat_media")
