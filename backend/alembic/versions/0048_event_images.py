"""Cover photo and credit line for events

Revision ID: 0048_event_images
Revises: 0047_media_uploads
"""

import sqlalchemy as sa
from alembic import op

revision = "0048_event_images"
down_revision = "0047_media_uploads"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("event_listings", sa.Column("image_url", sa.String(500), nullable=True))
    op.add_column("event_listings", sa.Column("image_credit", sa.String(200), nullable=True))


def downgrade() -> None:
    op.drop_column("event_listings", "image_credit")
    op.drop_column("event_listings", "image_url")
