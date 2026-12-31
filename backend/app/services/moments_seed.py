"""Idempotent seed for the canonical Swiss "moments" calendar.

Called from app startup so that production gets the default set of windows
(KK switching, tax season, school registration, end-of-year deductions, …)
without manual intervention. The dates only have to be right once: `services/moments.py`
works out the later years. Existing rows (matched by `key`) are not
overwritten — admins can safely tune them through the admin UI.
"""
from __future__ import annotations

from datetime import datetime, timezone
from typing import Iterable

from sqlalchemy.orm import Session

from ..models.swiss_moment import SwissMoment


def _utc(year: int, month: int, day: int) -> datetime:
    return datetime(year, month, day, tzinfo=timezone.utc)


def _default_moments(year: int) -> Iterable[dict]:
    """Yield seed dicts for the upcoming/current cycle."""
    return [
        {
            "key": "kk_switching",
            "title": "Krankenkasse switching window",
            "description_md": (
                "Each year you can switch your basic health insurance (Grundversicherung) "
                "until **30 November**. New premiums are announced end of September. "
                "Compare on Priminfo or Comparis and send a registered letter (Einschreiben)."
            ),
            "starts_at": _utc(year, 9, 25),
            "ends_at": _utc(year, 11, 30),
            "recurrence": "yearly",
            "audience_filters": {},
            "cta_kind": "calculator",
            "cta_payload": {"tool": "kk_switcher"},
            "priority": 90,
        },
        {
            "key": "tax_season_b",
            "title": "Tax return: check your deadline",
            "description_md": (
                "In many cantons the tax return is due by **15 or 31 March**. "
                "The binding date is printed on your form. If you need longer, ask "
                "the tax office before that date. Collect your Lohnausweis, bank "
                "statements and receipts in advance."
            ),
            "starts_at": _utc(year, 2, 1),
            "ends_at": _utc(year, 3, 31),
            "recurrence": "yearly",
            "audience_filters": {"min_tenure_months": 3},
            "cta_kind": "checklist",
            "cta_payload": {"tool": "tax_hub"},
            "priority": 80,
        },
        {
            "key": "quellensteuer_recalc",
            "title": "Voluntary tax return request",
            "description_md": (
                "If you are taxed at source and earn less than CHF 120,000 a year, you can request "
                "a **nachträgliche ordentliche Veranlagung** (voluntary tax return) until 31 March. "
                "Work it out first: the request cannot be withdrawn."
            ),
            "starts_at": _utc(year, 1, 15),
            "ends_at": _utc(year, 3, 31),
            "recurrence": "yearly",
            "audience_filters": {"permits": ["S", "B", "L"]},
            "cta_kind": "checklist",
            "cta_payload": {"tool": "tax_hub"},
            "priority": 60,
        },
        {
            "key": "school_registration",
            "title": "School registration window",
            "description_md": (
                "Most cantons collect school registrations in **March–April** for the August start. "
                "Contact your Schulamt / Service des écoles."
            ),
            "starts_at": _utc(year, 3, 1),
            "ends_at": _utc(year, 4, 30),
            "recurrence": "yearly",
            "audience_filters": {"has_children": True},
            "cta_kind": "checklist",
            "cta_payload": {"tool": "school_registration"},
            "priority": 70,
        },
        {
            "key": "end_of_year_deductions",
            "title": "End-of-year deductions checklist",
            "description_md": (
                "**Pillar 3a**, additional pension purchases (Einkauf), donations and "
                "training expenses must be paid before 31 December to count for this tax year."
            ),
            "starts_at": _utc(year, 11, 1),
            "ends_at": _utc(year, 12, 31),
            "recurrence": "yearly",
            "audience_filters": {"min_tenure_months": 6},
            "cta_kind": "checklist",
            "cta_payload": {"tool": "end_of_year"},
            "priority": 65,
        },
        {
            "key": "c_permit_eligibility",
            "title": "C permit eligibility window",
            "description_md": (
                "After **5–10 years** of B permit (depending on nationality and integration) "
                "you may be eligible to apply for a C permit (Niederlassungsbewilligung)."
            ),
            "starts_at": _utc(year, 1, 1),
            "ends_at": _utc(year, 12, 31),
            "recurrence": "yearly",
            "audience_filters": {"permits": ["B"], "min_tenure_months": 60},
            "cta_kind": "link",
            "cta_payload": {"url": "https://www.sem.admin.ch/sem/en/home.html"},
            "priority": 40,
        },
        {
            "key": "tax_return_de",
            "country_code": "DE",
            "title": "Tax return: is yours due?",
            "description_md": (
                "If you have to file, last year's return is due by **31 July**. When that is a weekend, the next "
                "working day counts. With a tax adviser you have more time. If you do not have to file, you can "
                "still do it for up to four years, and many people get money back."
            ),
            "starts_at": _utc(year, 5, 1),
            "ends_at": _utc(year, 7, 31),
            "cta_payload": {"url": "https://www.elster.de/eportal/start"},
            "priority": 80,
        },
        {
            "key": "school_registration_de",
            "country_code": "DE",
            "title": "Register your child for school",
            "description_md": (
                "Your child starts school next year? Registration takes place between **autumn and spring**. Every "
                "Land sets its own dates, some as early as October. Ask the primary school near you now."
            ),
            # Since last autumn, or a start in January would leave out the time that is open right now.
            "starts_at": _utc(year - 1, 10, 1),
            "ends_at": _utc(year, 3, 31),
            "audience_filters": {"has_children": True},
            "cta_payload": {"url": "https://www.bildungsserver.de/schule/kultusministerien-580-de.html"},
            "priority": 70,
        },
        {
            "key": "tax_return_at",
            "country_code": "AT",
            "title": "Employee tax assessment: money back?",
            "description_md": (
                "From March the tax office has your payslips from last year, so you can file the "
                "**Arbeitnehmerveranlagung** in FinanzOnline. If you have to file, it is due online by **30 June**. "
                "If it is voluntary, you have five years."
            ),
            "starts_at": _utc(year, 3, 1),
            "ends_at": _utc(year, 6, 30),
            "cta_payload": {
                "url": "https://www.bmf.gv.at/themen/steuern/arbeitnehmerveranlagung/"
                "verfahren-arbeitnehmerinnenveranlagung/arbeitnehmerinnenveranlagung.html"
            },
            "priority": 80,
        },
        {
            "key": "school_registration_at",
            "country_code": "AT",
            "title": "Register your child for school",
            "description_md": (
                "Your child turns six by the end of August? Registration (Schuleinschreibung) usually takes place "
                "between **November and February**. Every Land sets its own dates. Ask the primary school near you."
            ),
            "starts_at": _utc(year - 1, 11, 1),
            "ends_at": _utc(year, 2, 28),
            "audience_filters": {"has_children": True},
            "cta_payload": {
                "url": "https://www.oesterreich.gv.at/de/themen/bildung_und_ausbildung/schulen/4/Seite.110031"
            },
            "priority": 70,
        },
    ]


def seed_swiss_moments(db: Session) -> int:
    """Insert default moments for the current calendar year (idempotent).

    Returns the number of newly created rows. Updating existing rows is left
    to the admin to avoid clobbering manual tuning.
    """
    year = datetime.utcnow().year
    inserted = 0
    for spec in _default_moments(year):
        existing = db.query(SwissMoment).filter(SwissMoment.key == spec["key"]).first()
        if existing:
            continue
        moment = SwissMoment(
            key=spec["key"],
            country_code=spec.get("country_code", "CH"),
            title=spec["title"],
            description_md=spec.get("description_md", ""),
            starts_at=spec["starts_at"],
            ends_at=spec["ends_at"],
            recurrence=spec.get("recurrence", "yearly"),
            audience_filters=spec.get("audience_filters", {}),
            cta_kind=spec.get("cta_kind", "link"),
            cta_payload=spec.get("cta_payload", {}),
            priority=spec.get("priority", 0),
            is_active=True,
        )
        db.add(moment)
        inserted += 1
    if inserted:
        db.commit()
    return inserted
