"""Business plans: launch price, free boost once per business, refunds, monthly AI answers

No data to fill in: no business product was ever sold.

Revision ID: 0051_business_launch
Revises: 0050_seed_languages
"""

import sqlalchemy as sa
from alembic import op

revision = "0051_business_launch"
down_revision = "0050_seed_languages"
branch_labels = None
depends_on = None

PROFILE_COLUMNS = (
    ("plan_product_id", sa.String(160)),
    ("plan_offer", sa.String(20)),
    ("plan_purchased_at", sa.DateTime(timezone=True)),
    ("free_boost_used_at", sa.DateTime(timezone=True)),
    ("trial_claim_id", sa.String(36)),
    ("approved_uid", sa.String(40)),
    ("approved_phone", sa.String(40)),
    ("approved_place", sa.Text()),
)


def upgrade() -> None:
    for name, column_type in PROFILE_COLUMNS:
        op.add_column("business_profiles", sa.Column(name, column_type, nullable=True))
    op.add_column("business_purchases", sa.Column("revoked_at", sa.DateTime(timezone=True), nullable=True))
    # No user id and no foreign key on purpose: the rows have to outlive the account.
    op.create_table(
        "business_free_claims",
        sa.Column("id", sa.String(36), primary_key=True),
        sa.Column("claim_id", sa.String(36), nullable=False),
        sa.Column("benefit", sa.String(20), nullable=False),
        sa.Column("key_kind", sa.String(10), nullable=False),
        sa.Column("key_hash", sa.String(64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.UniqueConstraint("benefit", "key_kind", "key_hash", name="uq_business_free_claim"),
    )
    op.create_index("ix_business_free_claims_claim_id", "business_free_claims", ["claim_id"])
    op.create_table(
        "business_ai_usage",
        sa.Column(
            "business_user_id",
            sa.String(36),
            sa.ForeignKey("business_profiles.user_id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("month", sa.String(7), primary_key=True),
        sa.Column("replies", sa.Integer(), nullable=False),
    )


def downgrade() -> None:
    op.drop_table("business_ai_usage")
    op.drop_index("ix_business_free_claims_claim_id", table_name="business_free_claims")
    op.drop_table("business_free_claims")
    op.drop_column("business_purchases", "revoked_at")
    for name, _column_type in reversed(PROFILE_COLUMNS):
        op.drop_column("business_profiles", name)
