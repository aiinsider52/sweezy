"""Single days a business is closed: holidays, vacations

Revision ID: 0049_business_closed_days
Revises: 0048_event_promotion
"""

import sqlalchemy as sa
from alembic import op

revision = "0049_business_closed_days"
down_revision = "0048_event_promotion"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "business_closed_days",
        sa.Column(
            "business_user_id",
            sa.String(36),
            sa.ForeignKey("business_profiles.user_id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("day", sa.Date(), primary_key=True),
    )


def downgrade() -> None:
    op.drop_table("business_closed_days")
