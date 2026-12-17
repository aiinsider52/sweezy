"""Paid event promotion: featured ("Рекомендуємо") slot in the events afisha

Revision ID: 0048_event_promotion
Revises: 0047_media_uploads
"""

import sqlalchemy as sa
from alembic import op

revision = "0048_event_promotion"
down_revision = "0047_media_uploads"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("event_listings", sa.Column("promoted_until", sa.DateTime(timezone=True), nullable=True))
    op.create_index("ix_event_listings_promoted_until", "event_listings", ["promoted_until"])


def downgrade() -> None:
    op.drop_index("ix_event_listings_promoted_until", table_name="event_listings")
    op.drop_column("event_listings", "promoted_until")
