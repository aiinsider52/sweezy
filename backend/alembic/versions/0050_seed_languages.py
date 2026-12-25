"""Give the English and German seed content its own language

The startup seed left out the language, so these rows got the default "uk" and were
listed for Ukrainian readers. A row that was retitled or relabelled since is left alone.

Revision ID: 0050_seed_languages
Revises: 0049_business_closed_days
"""

import sqlalchemy as sa
from alembic import op

revision = "0050_seed_languages"
down_revision = "0049_business_closed_days"
branch_labels = None
depends_on = None

GUIDES = {
    "en": {
        "doc-en-001": "Registration at Gemeinde: Complete Step-by-Step Guide",
        "doc-en-002": "Ausweis S: Everything About Protection Status",
        "doc-en-003": "Apostille and Document Legalization",
        "doc-en-004": "Swiss Driver's License",
        "doc-en-005": "Betreibungsregisterauszug: Debt Certificate",
        "doc-en-006": "AHV/AVS Number: Swiss Social Security Number",
        "housing-en-001": "Finding Housing in Switzerland: Complete Guide",
        "housing-en-002": "Mietkaution: Everything About Rental Deposit",
        "housing-en-003": "Tenant Rights in Switzerland",
        "work-en-001": "Job Search in Switzerland: Complete Guide",
        "finance-en-001": "Taxes in Switzerland: Complete Guide",
    },
    "de": {
        "doc-de-001": "Anmeldung bei der Gemeinde: Vollständige Anleitung",
        "doc-de-002": "Ausweis S: Alles über den Schutzstatus",
        "doc-de-003": "Apostille und Dokumentenlegalisierung",
        "doc-de-004": "Schweizer Führerschein",
        "doc-de-005": "Betreibungsregisterauszug: Schuldenbescheinigung",
        "doc-de-006": "AHV-Nummer: Schweizer Sozialversicherungsnummer",
        "housing-de-001": "Wohnungssuche in der Schweiz: Kompletter Guide",
        "housing-de-002": "Mietkaution: Alles über die Wohnungskaution",
        "housing-de-003": "Mieterrechte in der Schweiz",
        "work-de-001": "Jobsuche in der Schweiz: Kompletter Guide",
        "finance-de-001": "Steuern in der Schweiz: Kompletter Guide",
    },
}

CHECKLISTS = {
    "en": {
        "660e8400-e29b-41d4-a716-446655440001": "First 7 Days in Switzerland",
        "660e8400-e29b-41d4-a716-446655440002": "Health Insurance Setup",
        "660e8400-e29b-41d4-a716-446655440003": "Finding Permanent Housing",
        "660e8400-e29b-41d4-a716-446655440004": "Job Search and Employment",
        "660e8400-e29b-41d4-a716-446655440005": "School Enrollment for Children",
        "660e8400-e29b-41d4-a716-446655440006": "Family Reunification Process",
        "660e8400-e29b-41d4-a716-446655440007": "Mental Health Support Access",
        "660e8400-e29b-41d4-a716-446655440008": "Legal Rights and Protection",
        "660e8400-e29b-41d4-a716-446655440009": "Tax Return Preparation",
    },
}


def _relabel(table_name: str, titles_by_language: dict[str, dict[str, str]]) -> None:
    table = sa.table(
        table_name, sa.column("id", sa.String), sa.column("title", sa.String), sa.column("language", sa.String)
    )
    for language, titles in titles_by_language.items():
        for row_id, title in titles.items():
            op.execute(
                table.update()
                .where(table.c.id == row_id, table.c.title == title, table.c.language == "uk")
                .values(language=language)
            )


def upgrade() -> None:
    _relabel("guides", GUIDES)
    _relabel("checklists", CHECKLISTS)


def downgrade() -> None:
    # The old label was wrong and nothing depends on it.
    pass
