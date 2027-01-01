"""The rules that read a vacancy text, checked on real titles and on real-style sentences."""
from __future__ import annotations

import json
import time
from datetime import datetime, timezone
from pathlib import Path

import pytest

from backend.app.models.job import Job
from backend.app.services.job_sources import text
from backend.app.services.job_sources.words import (
    OCCUPATION_SCORED,
    TITLES_FOR_SCORE,
    load,
    occupation,
    occupations,
    requirements,
)

NOW = datetime(2026, 12, 26, 12, tzinfo=timezone.utc)
TITLES = json.loads((Path(__file__).parent / "data" / "job_titles.json").read_text(encoding="utf-8"))["titles"]


# ------------------------------------------------------------ professions


def _measure() -> tuple[int, float, float]:
    assigned = right = fitting = found = total = 0
    for row in TITLES:
        got, expected, count = occupation(row["title"]), row["expected"], row["count"]
        total += count
        assigned += count * (got is not None)
        right += count * bool(expected and got in expected)
        fitting += count * bool(expected)
        found += count * bool(expected and got in expected)
    return total, right / assigned, found / fitting


def test_professions_of_real_titles_are_right_and_found():
    total, right, found = _measure()
    print(f"titles {total}, right {right:.1%}, found {found:.1%}")
    assert right >= 0.95
    assert found >= 0.80


def test_profession_counts_in_the_score_only_after_the_gate_of_300_titles():
    total, right, found = _measure()
    assert TITLES_FOR_SCORE == 300
    if OCCUPATION_SCORED:
        assert total >= TITLES_FOR_SCORE and right >= 0.95 and found >= 0.80


@pytest.mark.parametrize(
    "title, expected",
    [
        ("Gebäudereiniger:in", "cleaning"),
        ("Unterhaltsreinigung 40%", "cleaning"),
        ("Berufskraftfahrer CE", "driver"),
        ("Busfahrer (m/w/d)", "driver"),
        ("Chauffeur Kat. C", "driver"),
        ("LKW-Fahrer", "driver"),
        ("Zimmermann EFZ", "carpenter"),
        ("Zimmermädchen", "housekeeping"),
        ("Mitarbeiterin Zimmerreinigung", "housekeeping"),
        ("Hilfskoch", "cook"),
        ("Jungköche gesucht", "cook"),
        ("Küchenchef", "cook"),
        ("Koch / Küchenhilfe", "kitchen_help"),
        ("Chef de Rang", "waiter"),
        ("Chef de service (m/w)", "waiter"),
        ("Account Manager", None),
        ("Assistant Manager Fitness Club", None),
        ("Customer Care Agent", "support"),
        ("Chief Operating Officer", None),
        ("GABELSTAPLERFAHRER", "forklift"),
        ("HANDSCHWEISSER MAG", "mechanic"),
        ("Handschweißer", "mechanic"),
        ("Verkäuferin Bäckerei", "bakery"),
        ("Detailhandelsfachfrau EFZ", "sales"),
        ("Fachverkäufer", "sales"),
        ("Pflegefachfrau HF", "nurse"),
        ("Altenpfleger", "care"),
        ("Pflegehelfer SRK", "care"),
        ("Tierpfleger", None),
        ("Datenpflege im Innendienst", "office"),
        ("IT Support", "support"),
        ("Italienischer Feinkostladen", None),
        ("Career Consultant", None),
        ("Arbeiter", None),
        ("Arztsekretärin", "office"),
        ("Sozialpädagoge", "childcare"),
        ("Restaurantleiter", "restaurant_lead"),
        ("Прибиральниця", "cleaning"),
        ("кур'єр", "courier"),
        ("курʼєр", "courier"),
        ("Водій категорії C", "driver"),
        ("Дитячий вихователь", "childcare"),
        ("", None),
    ],
)
def test_profession(title, expected):
    assert occupation(title) == expected


def test_word_files_are_complete():
    for item in occupations():
        assert len(item.id) <= 24 and item.query and item.icon
        assert all(item.labels.values()) and item.words["uk"] and item.words["de"]
        assert item.pattern.search(item.query.casefold()), item.id
    for item in requirements().values():
        assert item.kind in {"document", "skill", "experience", "prepare"}
        assert all(item.labels.values()) and item.words
    # A paper to get ready is no part of a CV, so it must not count as "missing".
    assert requirements()["criminal_record"].kind == requirements()["hygiene"].kind == "prepare"
    assert len(load("job_occupations.json")["exceptions"]) >= 4


# ------------------------------------------------------------ text and dates


def test_html_becomes_paragraphs_and_lists():
    value = (
        "<h2>Aufgaben</h2><ul><li><p>Reinigung &amp; Pflege</p></li><li>Ordnung</li><li></li></ul>"
        "<p>Bei <b>uns</b>&nbsp;bist\ndu richtig.</p><script>alert('x')</script><p></p><p></p><p>Bis bald</p>"
    )
    assert text.html_to_text(value) == (
        "Aufgaben\n\n• Reinigung & Pflege\n• Ordnung\n\nBei uns bist du richtig.\n\nBis bald"
    )


def test_plain_text_escaped_html_and_limits():
    assert text.html_to_text("Zeile 1\nZeile 2\n\n\n\nZeile 3") == "Zeile 1\nZeile 2\n\nZeile 3"
    assert text.html_to_text("&lt;p&gt;Hallo&lt;/p&gt;&lt;p&gt;Du&lt;/p&gt;") == "Hallo\n\nDu"
    assert text.html_to_text("Lohn < 5000 und a\x00b") == "Lohn < 5000 und ab"
    assert text.html_to_text(None) is None and text.html_to_text("<p> </p>") is None
    assert len(text.html_to_text("x" * 50_000)) == 30_000
    assert text.one_line("<b>Koch</b>\n (m/w/d)", 300) == "Koch (m/w/d)"


def test_hostile_text_stays_fast():
    start = time.monotonic()
    for value in ("<" * 200_000, "<script" * 40_000, "a@" * 100_000, "deutsch " * 40_000, "gute " * 50_000):
        text.html_to_text(value)
        text.german_level(value[:30_000])
        text.requirement_codes(value[:30_000])
        text.apply_email(value[:30_000])
    assert time.monotonic() - start < 5


@pytest.mark.parametrize(
    "value, expected",
    [
        ("2026-12-14 10:03:02 UTC", "2026-12-14T10:03:02+00:00"),
        ("2026-12-14T10:03:02+01:00", "2026-12-14T09:03:02+00:00"),
        ("2026-12-14T00:00:00.0000000", "2026-12-14T00:00:00+00:00"),
        ("2026-12-14T10:00:00Z", "2026-12-14T10:00:00+00:00"),
        ("2026-12-14", "2026-12-14T00:00:00+00:00"),
        ("14.12.2026", "2026-12-14T00:00:00+00:00"),
        (1_765_706_582_000, "2025-12-14T10:03:02+00:00"),
        ("1765706582", "2025-12-14T10:03:02+00:00"),
        ("Mon, 14 Dec 2026 10:03:02 GMT", "2026-12-14T10:03:02+00:00"),
        ("bald", None),
        ("0001-01-01T00:00:00", None),
        ("2099-01-01", None),
        ("", None),
        (None, None),
    ],
)
def test_dates(value, expected):
    parsed = text.parse_date(value, NOW)
    assert (parsed.isoformat() if parsed else None) == expected


# ------------------------------------------------------------ places


@pytest.mark.parametrize(
    "country, location, expected",
    [
        ("DE", "Baden-Baden", "DE-BW"),
        ("CH", "Baden", "AG"),
        ("AT", "Baden bei Wien", "AT-3"),
        ("CH", "Freiburg", "FR"),
        ("DE", "79098 Freiburg im Breisgau", "DE-BW"),
        ("DE", "Giessen", "DE-HE"),
        ("DE", "Gießen", "DE-HE"),
        ("AT", "1040 Wien", "AT-9"),
        ("AT", "Wiener Neustadt", "AT-3"),
        ("CH", "BAZ Basel", "BS"),
        ("CH", "Muttenz, Basel-Landschaft", "BL"),
        ("CH", "Buchs ZH", "ZH"),
        ("CH", "Buchs, Aargau", "AG"),
        ("CH", "Aesch (BL)", "BL"),
        ("CH", "Zürich-Flughafen", "ZH"),
        ("DE", "Frankfurt (Oder)", "DE-BB"),
        ("DE", "Frankfurt am Main", "DE-HE"),
        ("DE", "Bad Homburg", "DE-HE"),
        ("DE", "Essenbach", None),
        ("CH", "Wiler bei Utzenstorf", None),
        ("CH", "Remote", None),
        ("CH", None, None),
    ],
)
def test_region(country, location, expected):
    assert text.region_code(country, location) == expected


@pytest.mark.parametrize(
    "location, expected",
    [
        ("Bern, Schweiz", "CH"),
        ("Berlin", "DE"),
        ("1010 Wien", "AT"),
        ("Baden", None),
        ("Freiburg", None),
        ("München, DE", "DE"),
        ("Kreuzlingen, Germany", "DE"),
        ("Paris", None),
        (None, None),
    ],
)
def test_country(location, expected):
    assert text.country_of(location) == expected


@pytest.mark.parametrize(
    "country, typed, name, region",
    [
        ("CH", "Берн", "bern", "BE"),
        ("CH", "у Берні", "bern", "BE"),
        ("CH", "Цюриху", "zürich", "ZH"),
        ("AT", "Відні", "wien", "AT-9"),
        ("AT", "Відень", "wien", "AT-9"),
        ("DE", "в Мюнхені", "münchen", None),
        ("CH", "Winterthur", "winterthur", None),
        ("CH", "Wallis", "valais", "VS"),
    ],
)
def test_place_somebody_typed(country, typed, name, region):
    names, code = text.find_place(country, typed)
    assert name in names and code == region


def test_unknown_place():
    assert text.find_place("CH", "Hinterpfupfikon") is None
    assert text.find_place("CH", "водій") is None


# ------------------------------------------------------------ German level


@pytest.mark.parametrize(
    "sentence, level, stated",
    [
        ("Deutsch B1/B2", "b1", True),
        ("Du sprichst Deutsch auf Niveau B2.", "b2", True),
        ("mind. B2 in Deutsch", "b2", True),
        ("Deutschkenntnisse (mind. C1)", "c1", True),
        ("Englisch C1, Deutsch von Vorteil", None, False),
        ("Englisch C1 und mindestens B2 in Deutsch", "b2", True),
        ("Deutsch B2, Englisch B1", "b2", True),
        ("Deutsch B2, C1 von Vorteil", "b2", True),
        ("Deutsch B1 wünschenswert", None, False),
        ("Deutsch und Englisch mind. B2", "b2", True),
        ("Deutsch oder Englisch B2", None, False),
        ("Keine Deutschkenntnisse nötig", "none", True),
        ("Deutsch ist nicht zwingend erforderlich", "none", True),
        ("German is not required for this role", "none", True),
        ("Keine perfekten Deutschkenntnisse nötig", None, False),
        ("Sehr gute Deutschkenntnisse in Wort und Schrift", "c1", False),
        ("Gute Deutschkenntnisse", "b1", False),
        ("Gute bis sehr gute Deutschkenntnisse", "b1", False),
        ("Sehr gute Englischkenntnisse, gute Deutschkenntnisse", "b1", False),
        ("Fließend Deutsch und Englisch", "c1", False),
        ("Fließend Englisch, Deutsch von Vorteil", None, False),
        ("Deutsch: Muttersprache", "c2", False),
        ("Grundkenntnisse in Deutsch", "a2", False),
        ("Grundkenntnisse in der Dienstplanung und gutes Deutsch", "b1", False),
        ("Grundkenntnisse in Netzwerktechnik. Du sprichst Deutsch.", None, False),
        ("Führerschein der Klasse C1 und Deutsch", None, False),
        ("Deutsch, Führerschein Klasse B oder C1", None, False),
        ("Schweizerdeutsch von Vorteil, Deutsch C1", "c1", True),
        ("Wir suchen in ganz Deutschland. Stufe B2", None, False),
        ("Німецька від B1", "b1", True),
        ("Allemand B2, français C1", "b2", True),
        ("Gutes Team, faire Löhne, Deutschkurse", None, False),
        ("", None, False),
    ],
)
def test_german_level(sentence, level, stated):
    assert text.german_level(sentence) == (level, stated)


def test_a_stated_level_wins_over_a_guess():
    assert text.german_level("Gute Deutschkenntnisse.\nDas heisst: Deutsch A2.") == ("a2", True)


# ------------------------------------------------------------ requirements


def _codes(value: str) -> dict[str, tuple[bool, bool]]:
    return {row["code"]: (row["wish"], row["group"] is not None) for row in text.requirement_codes(value)}


@pytest.mark.parametrize(
    "sentence, present, absent",
    [
        ("Excellent communication skills", [], ["excel"]),
        ("Gute Kenntnisse in Excel", ["excel"], []),
        ("Unser Lager in Kassel", [], ["cash"]),
        ("Arbeit an der Kasse", ["cash"], []),
        ("Scrum Master gesucht", [], ["degree"]),
        ("Masterabschluss in Informatik", ["degree"], []),
        ("Führerschein Kat. B zwingend", ["driving_b"], []),
        ("Staplerführerschein", ["forklift"], ["driving_b"]),
        ("Führerschein Klasse C1", ["driving_b", "driving_c"], []),
        ("Kein Führerschein nötig", [], ["driving_b"]),
        ("Berufserfahrung ist nicht erforderlich", [], ["experience"]),
        ("Ohne Berufserfahrung möglich", [], ["experience"]),
        ("Freie Wochenenden", [], ["weekend"]),
        ("Bereitschaft zu Wochenendarbeit", ["weekend"], []),
        ("Keine Schichtarbeit", [], ["shifts"]),
        ("Vielen Dank und Anerkennung für dein Engagement", [], ["recognition"]),
        ("Diplom mit SRK-Anerkennung", ["recognition"], []),
        ("Eintrag ins Strafregister: Auszug nötig", ["criminal_record"], []),
        ("Du hast eine abgeschlossene kaufmännische Ausbildung", ["vocational"], []),
        ("Права категорії C", ["driving_c"], []),
    ],
)
def test_requirement_words(sentence, present, absent):
    codes = _codes(sentence)
    assert set(present) <= set(codes)
    assert not set(absent) & set(codes)


def test_one_of_two_is_enough_and_a_wish_is_a_wish():
    either = text.requirement_codes("Abgeschlossene Ausbildung oder Studium")
    assert {row["code"] for row in either} == {"vocational", "degree"}
    assert len({row["group"] for row in either}) == 1 and either[0]["group"] is not None
    assert _codes("Führerschein von Vorteil") == {"driving_b": (True, False)}
    assert _codes("Führerschein Kat. B von Vorteil.") == {"driving_b": (True, False)}
    # The strictest mention counts.
    assert _codes("Führerschein von Vorteil.\nFührerschein B zwingend.") == {"driving_b": (False, False)}
    assert _codes("Excel und SAP") == {"excel": (False, False), "sap": (False, False)}


def test_what_the_company_offers_is_no_requirement():
    value = "Dein Profil\n• Teamfähig\nWir bieten\n• Englischkurse und Führerschein-Zuschuss\nAnforderungen\n• SAP"
    assert set(_codes(value)) == {"teamwork", "sap"}


# ------------------------------------------------------------ application address


@pytest.mark.parametrize(
    "value, expected",
    [
        ("Bewerbung bitte an Jobs@Firma.ch.", "jobs@firma.ch"),
        ("Sende deinen Lebenslauf an: hr@firma-gruppe.co.at", "hr@firma-gruppe.co.at"),
        ("Fragen zum Datenschutz: datenschutz@firma.ch, Bewerbung online", None),
        ("Bewerbung nur online. noreply@firma.ch", None),
        ("Mehr über uns: info@firma.ch", None),
        ("Bewerbung über das Formular.\n\nImpressum: info@firma.ch", None),
        ("Bewerbung an jobs@firma", None),
        (None, None),
    ],
)
def test_apply_email(value, expected):
    assert text.apply_email(value) == expected


# ------------------------------------------------------------ permits and derive()


def test_permits():
    assert text.permits("Arbeitsbewilligung B oder C") == ["B", "C"]
    assert text.permits("Ausweis B, C oder S") == ["B", "C", "S"]
    # "Permis B" and "Führerausweis B" are driving licences.
    assert text.permits("Permis B, Führerausweis B") == []
    assert text.permits("Aufenthaltsbewilligung erforderlich") == []


def _job(**values) -> Job:
    return Job(**{"source": "personio:x", "source_job_id": "1", "title": "Koch", "apply_url": "https://x.ch", "country": "CH", **values})


def test_derive_fills_every_column():
    job = _job(
        title="Reinigungskraft 40-60% (m/w/d)",
        location="Winterthur",
        description="Deutsch A2. Führerschein B. Ohne Erfahrung möglich.\nBewerbung an jobs@firma.ch",
    )
    text.derive(job)
    assert (job.occupation, job.german_level, job.german_level_stated) == ("cleaning", "a2", True)
    assert [row["code"] for row in job.requirement_codes] == ["driving_b"]
    assert (job.apply_kind, job.apply_email, job.canton) == ("form", "jobs@firma.ch", "ZH")
    assert (job.workload_min, job.workload_max) == (40, 60)
    assert job.no_experience_required and not job.degree_required
    assert job.languages == ["de"] and job.derived_version == text.DERIVED_VERSION


def test_a_degree_with_an_alternative_is_not_required():
    job = _job(description="Abgeschlossene Ausbildung oder Studium")
    text.derive(job)
    assert not job.degree_required
    job.description = "Abgeschlossenes Studium"
    text.derive(job)
    assert job.degree_required


def test_derive_keeps_what_an_employer_filled_in():
    job = _job(source="sweezy", employer_id="u1", apply_url="sweezy://jobs/apply", canton="ZH", location="Bern",
               no_experience_required=True, degree_required=True, permit_requirements=["S"], languages=["uk"],
               description="Bewerbung an chef@firma.ch")
    text.derive(job)
    assert (job.apply_kind, job.apply_email) == ("in_app", None)
    assert job.canton == "ZH" and job.no_experience_required and job.degree_required
    assert job.permit_requirements == ["S"] and job.languages == ["uk"]
    job.apply_url = "https://firma.ch/jobs"
    text.derive(job)
    assert job.apply_kind == "website"


def test_an_old_jooble_row_gets_the_country_of_its_place():
    job = _job(source="jooble", country="CH", canton="AG", location="Berlin", snippet="…")
    text.derive(job)
    assert (job.country, job.canton, job.apply_kind) == ("DE", "DE-BE", "website")
