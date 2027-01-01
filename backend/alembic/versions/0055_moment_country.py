"""A country for every important date, and news pictures that could never be opened

Revision ID: 0055_moment_country
Revises: 0054_chat_media
"""

import sqlalchemy as sa
from alembic import op

revision = "0055_moment_country"
down_revision = "0054_chat_media"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # A constant default: PostgreSQL rewrites nothing, and the old server can still insert rows.
    op.add_column("swiss_moments", sa.Column("country_code", sa.String(2), server_default="CH", nullable=False))
    # The importer saved copies under names with hyphens, which /media refuses. Without an address the next
    # import takes the picture again.
    op.execute("UPDATE news SET image_url = NULL WHERE image_url LIKE '/media/%-%-%-%-%.jpg'")


def downgrade() -> None:
    op.drop_column("swiss_moments", "country_code")
