"""Idempotent bootstrap of guides/checklists/templates/news from iOS seed JSON.

Runs on startup when tables are empty so production Directory/News are not blank
after a fresh database. Existing rows are never overwritten, except for a guide that still
has, word for word, a seed text that has turned out to be outdated.
"""
from __future__ import annotations

import hashlib
import json
import re
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

from sqlalchemy.orm import Session

from ..models.checklist import Checklist
from ..models.guide import Guide
from ..models.news import News
from ..models.template import Template


REPO_ROOT = Path(__file__).resolve().parents[3]
SEED_DIRS = [
    REPO_ROOT / "sweezy" / "sweezy" / "Resources" / "AppContent" / "seeds",
    REPO_ROOT / "backend" / "seeds",
]

GUIDE_FILES = [
    "guides_uk.json",
    "guides_comprehensive_uk.json",
    "guides_documents_all.json",
    "guides_housing_all.json",
    "guides_health_insurance_all.json",
    "guides_work_finance_all.json",
    "guides_education_integration_all.json",
    "guides_legal_emergency_all.json",
    "guides_transport_banking_all.json",
    "guides_lifestyle_uk.json",
    "guides_extra.json",
]

# SHA-256 of the texts that were corrected, by guide id: status S on 31 December 2026,
# then helplines, insurance, licence, pension and pillar 3a facts on 2 January 2027.
# A guide that was corrected twice lists every old text.
OUTDATED_GUIDES: dict[str, str | tuple[str, ...]] = {
    "doc-uk-002": "1deba8eb45cdfb6a48aaf0988b3e5c9d111805203151112d362775f9be02c574",
    "doc-en-002": "a9fe6186587ad97d70619038e74a06f412598d48700fbc511840e3dc0b01d916",
    "doc-de-002": "46df921c05946524b3bbd52d30ed13baa7a0d5e082e6d5aad60e29abc614c32b",
    "work-uk-001": "1b6c6a2dff2c897da507f9cd99bf70ff9167a92c0bf81a85d764045a6f7d18d2",
    "work-uk-005": "ae097dae2e603c056d3673cafefdf37adc0f140718785b160512f00fbe2dfd2c",
    "finance-uk-001": (
        "729e0121754a7fd3ed82a06bafb8eb901748069dfaa38d6e0d1e882c33b64bd0",
        "e1c79ceddd573031718a4ed5f9c7103f60966c52b0dceae91fc0657dc48af7c2",
    ),
    "work-en-001": "9f9872d63f28a3a1f5cec681e204f6818667a7e9c75de99d368e1e3a7c668a9b",
    "work-de-001": "2f47d0165d7bd826499f68a0c41aed84850713874dca23aafcac7989746778d3",
    "finance-en-001": (
        "90b84c51709e4b73ec964a751b5eb3911c1713750b6292b37aa6fb35ff5fa22b",
        "98a77efcaddd242ca0030911eb7d3667ef59a0c6e7eb66f4246e20f55e5f508e",
    ),
    "finance-de-001": (
        "8bc6dad316aee440818d68eb4491eac852795aaea3f9f67224abaca02651d678",
        "c8c47d0d72d8a75b2bb2712c683e10db79b7edcc6999a35195627be6de15c796",
    ),
    "integration-uk-005": "fec4fc8e3b7f3595408e8d743a24011aca6b9a62326729b9f1ec85bd8bf91ad6",
    "legal-uk-001": "28206f8f32cfac22d1d23db6e7ef6cd51554db31a75bb8b99f7e34593f7d3bff",
    "transport-uk-004": "bcb802a18c1c343bae59b995d171d99ffab9126aad0f0be517cbc910cd1cf2fe",
    "ls006-life-ch-permit-c-citizenship": "da1511c4f79561953c3ea852c9bea869b157042dcb2ad27b11d90e16d299e39c",
    "emergency-uk-006": "eb89962278a7ab3b1c10090f5cf02a58f8384a156844bd76e1b1f54137a36855",
    "emergency-uk-004": "387a78a641aef70d509959cc56bdfca1ab059287bd11da7aee4f620014ba0e24",
    "healthcare-uk-003": "054a26ba9c080918f38abb860dd3ea880a68a7d3c4f4696ee603c0d619817d89",
    "healthcare-uk-005": "b562628dfbc5b75f98083b509d1315b2ecf1c430430937ac299d9005f9ac7a44",
    "healthcare-uk-006": "d16c7cd750d2513fdcd92f841aa3bd77f261cac1560c39ee54de2de4bc8a5fa8",
    "doc-uk-004": "fc1622f94d62c5055c5132fbb29740942bcca9c17bc4e8b58ae5ec56c1c31fe3",
    "insurance-uk-004": "3bd23e7cfc9ca7c2c13ae45535b5a6fecc37c399cb70a3feef2dda2efe534cb5",
    "finance-uk-005": "98076729efbc544e4af71a925e74d9a84bbe0733ce0a97657c9b28c222fb9903",
    "emergency-uk-001": "8d7b411f318f5968784473c5294a2a0eaf98fa2624e93dc10818c0189eba06c1",
    "comp-uk-emergency-001": "a8283fabf9d945969825ab74195780c74081f5d68b642f5ae280dc062d58e40c",
    "doc-en-004": "5c2058c88e76f346969f8c78414bf73104b451a11137cd945521c8337b2e9a15",
    "doc-de-004": "d2ed8705ba3603e9374726ee29dd8f8f43cae3030e14034080aa920336306f76",
    "aaaaaaaa-bbbb-cccc-dddd-000000000103": "1309fb9d76e63233f36e20b39294dfec1b1ba557fb81451ffe49538ab6628745",
}


def _seed_dir() -> Optional[Path]:
    for path in SEED_DIRS:
        if path.exists():
            return path
    return None


def _slugify(value: str) -> str:
    value = value.lower()
    value = re.sub(r"[^a-z0-9\s-]", "", value)
    value = re.sub(r"[\s-]+", "-", value).strip("-")
    return value[:80] or "guide"


def _load_json_lists(seed_dir: Path, names: list[str]) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for name in names:
        path = seed_dir / name
        if not path.exists():
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if isinstance(data, list):
            rows.extend([item for item in data if isinstance(item, dict)])
    return rows


def _seed_visibility(raw: dict[str, Any]) -> dict[str, Any]:
    """Seeds without a language are the original Ukrainian set. The app ships fuller copies of the
    others, so they start hidden, as migration 0050 leaves them in an older database."""
    language = str(raw.get("language") or "uk").strip().lower()
    served = language == "uk"
    return {"language": language, "is_published": served, "status": "published" if served else "draft"}


def _seed_guides(db: Session, seed_dir: Path) -> int:
    if db.query(Guide.id).first() is not None:
        return 0
    seen_slugs: set[str] = set()
    created = 0
    for raw in _load_json_lists(seed_dir, GUIDE_FILES):
        title = raw.get("title") or raw.get("name")
        if not title:
            continue
        slug = str(raw.get("slug") or _slugify(str(title)))
        base = slug
        n = 2
        while slug in seen_slugs:
            slug = f"{base}-{n}"
            n += 1
        seen_slugs.add(slug)
        category = raw.get("category") or "documents"
        if isinstance(category, dict):
            category = category.get("rawValue") or "documents"
        description = raw.get("subtitle") or raw.get("description")
        if isinstance(description, str):
            description = description[:500]
        content = raw.get("bodyMarkdown") or raw.get("content")
        if isinstance(content, str) and len(content) > 50000:
            content = content[:50000]
        source_url = None
        source_title = raw.get("sourceTitle")
        source = raw.get("source")
        if isinstance(source, dict):
            source_url = source.get("url")
            source_title = source.get("title") or source_title
        elif isinstance(source, str):
            source_title = source_title or source
        guide_id = str(raw.get("id") or uuid.uuid5(uuid.NAMESPACE_URL, f"guide:{slug}"))
        db.add(
            Guide(
                id=guide_id,
                title=str(title),
                slug=slug,
                description=description,
                content=content,
                category=str(category),
                image_url=raw.get("heroImage") or raw.get("image_url"),
                source_url=source_url,
                source_title=source_title,
                version=int(raw.get("version") or 1),
                **_seed_visibility(raw),
            )
        )
        created += 1
        if created >= 120:
            break
    if created:
        db.commit()
    return created


def _outdated_digests(guide_id: str) -> tuple[str, ...]:
    digests = OUTDATED_GUIDES[guide_id]
    return (digests,) if isinstance(digests, str) else digests


def _correct_outdated_guides(db: Session, seed_dir: Path) -> int:
    """The app shows the server's text in place of its own, so a correction in the seeds alone reaches nobody
    who is online. A guide edited here since is left alone, and so are its address and whether it is shown."""
    outdated = [
        guide
        for guide in db.query(Guide).filter(Guide.id.in_(OUTDATED_GUIDES))
        if hashlib.sha256((guide.content or "").encode()).hexdigest() in _outdated_digests(guide.id)
    ]
    if not outdated:
        return 0
    seeds = {str(raw.get("id")): raw for raw in _load_json_lists(seed_dir, GUIDE_FILES)}
    corrected = 0
    for guide in outdated:
        raw = seeds.get(guide.id)
        if not raw or not raw.get("bodyMarkdown") or raw["bodyMarkdown"] == guide.content:
            continue
        guide.title = str(raw.get("title") or guide.title)
        guide.description = (raw.get("subtitle") or guide.description or "")[:500] or None
        guide.content = raw["bodyMarkdown"]
        guide.source_url = raw.get("source") or guide.source_url
        guide.source_title = raw.get("sourceTitle") or guide.source_title
        guide.verified_at = _parse_datetime(raw.get("verifiedAt")) or guide.verified_at
        corrected += 1
    if corrected:
        db.commit()
    return corrected


def _seed_checklists(db: Session, seed_dir: Path) -> int:
    if db.query(Checklist.id).first() is not None:
        return 0
    created = 0
    for raw in _load_json_lists(seed_dir, ["checklists_uk.json", "checklists.json", "checklists_extra.json"]):
        title = raw.get("title") or raw.get("name")
        if not title:
            continue
        steps = raw.get("steps") or raw.get("items") or []
        items: list[Any] = []
        for step in steps:
            if isinstance(step, str):
                items.append(step)
            elif isinstance(step, dict):
                items.append(step.get("title") or step.get("text") or step.get("name") or step)
        checklist_id = str(raw.get("id") or uuid.uuid5(uuid.NAMESPACE_URL, f"checklist:{title}"))
        description = raw.get("description") or raw.get("subtitle")
        if isinstance(description, str):
            description = description[:500]
        db.add(
            Checklist(
                id=checklist_id,
                title=str(title),
                description=description,
                items=items,
                **_seed_visibility(raw),
            )
        )
        created += 1
    if created:
        db.commit()
    return created


def _seed_templates(db: Session, seed_dir: Path) -> int:
    if db.query(Template.id).first() is not None:
        return 0
    created = 0
    for raw in _load_json_lists(seed_dir, ["templates.json", "templates_uk.json"]):
        name = raw.get("name") or raw.get("title")
        if not name:
            continue
        content = raw.get("content") or raw.get("body") or raw.get("bodyMarkdown") or ""
        template_id = str(raw.get("id") or uuid.uuid5(uuid.NAMESPACE_URL, f"template:{name}"))
        db.add(
            Template(
                id=template_id,
                name=str(name),
                category=str(raw.get("category") or "general"),
                content=str(content),
                status="published",
            )
        )
        created += 1
    if created:
        db.commit()
    return created


def _seed_news(db: Session) -> int:
    if db.query(News.id).first() is not None:
        return 0
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    rows = [
        ("Вітаємо у Sweezy", "Короткий гайд зі старту в Швейцарії вже в додатку.", "uk"),
        ("Permit checklist", "What to prepare before your first Gemeinde appointment.", "en"),
        ("Krankenversicherung", "Fristen und Tipps zur Grundversicherung in der Schweiz.", "de"),
    ]
    for title, summary, language in rows:
        news_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"news:{title}"))
        db.add(
            News(
                id=news_id,
                title=title,
                summary=summary,
                content=summary,
                url="https://sweezy.app",
                source="Sweezy",
                language=language,
                status="published",
                import_source="seed",
                published_at=now,
                created_at=now,
                updated_at=now,
            )
        )
    db.commit()
    return len(rows)


def _parse_datetime(value: Any) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return None


def _seed_country_packs(db: Session) -> dict[str, int]:
    path = REPO_ROOT / "backend" / "seeds" / "country_packs.json"
    result = {"country_guides": 0, "country_checklists": 0, "country_templates": 0}
    if not path.exists():
        return result
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return result
    verified_at = _parse_datetime(payload.get("verifiedAt"))

    for raw in payload.get("guides", []):
        country = str(raw.get("countryCode") or "").upper()
        slug = str(raw.get("slug") or "").strip()
        if country not in {"DE", "AT"} or not slug:
            continue
        guide_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"country-guide:{country}:{slug}"))
        if db.get(Guide, guide_id) is not None:
            continue
        db.add(Guide(
            id=guide_id,
            title=str(raw.get("title") or slug),
            slug=slug,
            description=raw.get("description"),
            content=raw.get("content"),
            category=str(raw.get("category") or "general"),
            country_code=country,
            subdivision_codes=list(raw.get("subdivisionCodes") or []),
            language=str(raw.get("language") or "uk"),
            source_url=raw.get("sourceUrl"),
            source_title=raw.get("sourceTitle"),
            verified_at=verified_at,
            valid_until=_parse_datetime(raw.get("validUntil")),
            is_published=True,
            status="published",
            version=1,
        ))
        result["country_guides"] += 1

    for raw in payload.get("checklists", []):
        country = str(raw.get("countryCode") or "").upper()
        title = str(raw.get("title") or "").strip()
        if country not in {"DE", "AT"} or not title:
            continue
        checklist_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"country-checklist:{country}:{title}"))
        if db.get(Checklist, checklist_id) is not None:
            continue
        db.add(Checklist(
            id=checklist_id,
            title=title,
            description=raw.get("description"),
            items=list(raw.get("items") or []),
            country_code=country,
            subdivision_codes=list(raw.get("subdivisionCodes") or []),
            language=str(raw.get("language") or "uk"),
            source_url=raw.get("sourceUrl"),
            source_title=raw.get("sourceTitle"),
            verified_at=verified_at,
            is_published=True,
            status="published",
        ))
        result["country_checklists"] += 1

    for raw in payload.get("templates", []):
        country = str(raw.get("countryCode") or "").upper()
        name = str(raw.get("name") or "").strip()
        if country not in {"DE", "AT"} or not name:
            continue
        template_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"country-template:{country}:{name}"))
        if db.get(Template, template_id) is not None:
            continue
        db.add(Template(
            id=template_id,
            name=name,
            category=str(raw.get("category") or "general"),
            content=str(raw.get("content") or ""),
            status="published",
            country_code=country,
            subdivision_codes=list(raw.get("subdivisionCodes") or []),
            language=str(raw.get("language") or "de"),
        ))
        result["country_templates"] += 1

    if any(result.values()):
        db.commit()
    return result


def seed_core_content(db: Session) -> dict[str, int]:
    seed_dir = _seed_dir()
    result = {"guides": 0, "checklists": 0, "templates": 0, "news": 0}
    if seed_dir is not None:
        result["guides"] = _seed_guides(db, seed_dir)
        result["guides_corrected"] = _correct_outdated_guides(db, seed_dir)
        result["checklists"] = _seed_checklists(db, seed_dir)
        result["templates"] = _seed_templates(db, seed_dir)
    result["news"] = _seed_news(db)
    result.update(_seed_country_packs(db))
    return result
