"""The stored vacancies: search, match and the answer format. Nothing here calls a provider."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any
from urllib.parse import quote, urlsplit

from sqlalchemy import ColumnElement, String, and_, case, func, or_, select
from sqlalchemy.orm import Session

from ..models.job import Job
from ..schemas.job import (
    JobAttribution,
    JobItem,
    JobMatchItem,
    JobMatchProfile,
    JobMatchResponse,
    JobOutsideLink,
    JobRequirement,
)
from .job_sources import base
from .job_sources.base import BOARD_PROVIDERS, SAMPLED_PROVIDERS, aware, in_app_countries
from .job_sources.text import GERMAN_LEVELS, find_place
from .job_sources.words import (
    OCCUPATION_SCORED,
    bare,
    find_occupation,
    fold,
    load,
    occupation_by_id,
    occupations,
    requirements,
)

# The app that shows source labels and an open list sends client=2. Adzuna's rules ask for both.
CLIENT_WITH_LABELS = 2
CONSENT_VERSION = "2026-12"
PINNED = 2

# ---------------------------------------------------------------- answer format


def _attribution(job: Job) -> JobAttribution | None:
    provider = job.source.partition(":")[0]
    land = job.country.lower()
    if provider == "adzuna":
        return JobAttribution(name="Adzuna", url=f"https://www.adzuna.{land}", style="badge")
    if provider == "jooble":
        host = urlsplit(job.apply_url).hostname or ""
        host = host if host.endswith(".jooble.org") else f"{land}.jooble.org"
        return JobAttribution(name="Jooble", url=f"https://{host}", style="text")
    if provider in BOARD_PROVIDERS and job.company:
        return JobAttribution(name=job.company, url=job.apply_url, style="text")
    return None


def _requirements(job: Job) -> list[JobRequirement]:
    known = requirements()
    return [
        JobRequirement(
            code=item.code,
            kind=item.kind,  # type: ignore[arg-type]
            **item.labels,
            words=item.words,
            wish=bool(row.get("wish")),
            group=row.get("group"),
        )
        for row in job.requirement_codes or []
        if (item := known.get(row.get("code", "")))
    ]


def job_to_item(job: Job, now: datetime | None = None) -> JobItem:
    now = now or base.utcnow()
    age = now - aware(job.last_seen_at)
    freshness = "fresh" if age <= timedelta(hours=24) else ("recent" if age <= timedelta(hours=72) else "stale")
    return JobItem(
        id=job.id,
        source=job.source,
        title=job.title,
        company=job.company,
        location=job.location,
        canton=job.canton,
        country=job.country,
        url=job.apply_url,
        posted_at=job.posted_at,
        employment_type=job.employment_type,
        workplace_type=job.workplace_type,
        workload_min=job.workload_min,
        workload_max=job.workload_max,
        salary=job.salary_text,
        salary_min=job.salary_min,
        salary_max=job.salary_max,
        salary_currency=job.salary_currency,
        salary_period=job.salary_period,
        snippet=job.snippet,
        description=job.description,
        languages=job.languages or [],
        skills=job.skills or [],
        permit_requirements=job.permit_requirements or [],
        experience_level=job.experience_level,
        no_experience_required=job.no_experience_required,
        degree_required=job.degree_required,
        recognition_required=job.recognition_required,
        latitude=job.latitude,
        longitude=job.longitude,
        is_verified=job.is_verified,
        is_promoted=job.is_promoted,
        can_message=job.employer_id is not None and job.status == "active",
        status=job.status,
        freshness=freshness,  # type: ignore[arg-type]
        expires_at=job.expires_at,
        occupation=job.occupation,
        german_level=job.german_level,  # type: ignore[arg-type]
        german_level_stated=job.german_level_stated,
        requirements=_requirements(job),
        apply_kind=job.apply_kind,  # type: ignore[arg-type]
        apply_open=job.country in in_app_countries() if job.apply_kind == "in_app" else None,
        apply_email=job.apply_email,
        apply_documents=job.apply_documents,
        attribution=_attribution(job),
        has_full_text=bool(job.description) and job.source.partition(":")[0] not in SAMPLED_PROVIDERS,
    )


def catalog() -> dict[str, Any]:
    data = load("job_occupations.json")
    return {
        "version": data["version"],
        "occupations": [
            {
                "id": item.id,
                "icon": item.icon,
                "group": item.group,
                **item.labels,
                "words": list(dict.fromkeys(word for words in item.words.values() for word in words)),
            }
            for item in occupations()
        ],
        "exceptions": [{"occupation": row["id"], "words": row["words"]} for row in data["exceptions"]],
        "occupation_scored": OCCUPATION_SCORED,
        "in_app_countries": in_app_countries(),
        "consent_version": CONSENT_VERSION,
    }


# ---------------------------------------------------------------- what somebody typed

_FILLERS = set(
    "робота роботу роботи вакансія вакансії вакансію шукаю праця у в на для з і та або"
    " job jobs work vacancy vacancies looking for a an the in at of and or"
    " stelle stellen arbeit suche als im bei der die das den ein eine mit und oder"
    " emploi travail poste de la le les des et ou".split()
)
_WORD_RE = re.compile(r"[^\s,;]+")


@dataclass(frozen=True)
class Place:
    names: tuple[str, ...]
    region: str | None = None


@dataclass(frozen=True)
class Wanted:
    """"водій Берн": the profession driver, the place Bern, and no other words."""

    occupations: tuple[str, ...] = ()
    places: tuple[Place, ...] = ()
    words: tuple[str, ...] = ()
    # The typed words without the place, for "is it in the title?".
    typed: tuple[str, ...] = ()


def place_from(country: str, text: str | None) -> Place | None:
    if not text or not text.strip():
        return None
    found = find_place(country, text)
    return Place(tuple(found[0]), found[1]) if found else Place((fold(" ".join(text.split())),))


def understand(country: str, text: str | None) -> Wanted:
    words = [word for word in _WORD_RE.findall((text or "").lower()) if any(char.isalnum() for char in word)]
    places: list[Place] = []
    rest: list[str] = []
    position = 0
    while position < len(words):
        for size in (4, 3, 2, 1):  # "St. Gallen", "Frankfurt am Main"
            window = " ".join(words[position : position + size])
            if len(words) - position < size or (size == 1 and find_occupation(fold(window))[0]):
                continue
            if found := find_place(country, window):
                places.append(Place(tuple(found[0]), found[1]))
                position += size
                break
        else:
            rest.append(words[position])
            position += 1
    typed = tuple(word for word in rest if word not in _FILLERS)
    ids: list[str] = []
    left = " ".join(fold(word) for word in typed)
    while left:
        occupation_id, pattern = find_occupation(left)
        if occupation_id is None or pattern is None:
            break
        ids.append(occupation_id)
        spans = [match.span() for match in pattern.finditer(left)]
        left = " ".join(
            match[0]
            for match in re.finditer(r"\S+", left)
            if not any(start < match.end() and match.start() < end for start, end in spans)
        )
    kept = set(left.split())
    return Wanted(
        occupations=tuple(dict.fromkeys(ids)),
        places=tuple(places),
        words=tuple(word for word in typed if fold(word) in kept),
        typed=typed,
    )


def _title_words(occupation_id: str) -> list[str]:
    """German and French words that are long enough to be looked for anywhere in a title."""
    item = occupation_by_id()[occupation_id]
    return [bare(word) for word in item.words["de"] + item.words["fr"] if len(bare(word)) >= 5 and word[-1] != "$"]


def matches_search(job: Job, keywords: str) -> bool:
    """The same rules for one vacancy, for the alerts. A comma means "or"."""
    title, place = fold(job.title), f" {_plain(fold(job.location or ''))} "
    text = " ".join(filter(None, (title, fold(job.company or ""), fold(job.description or ""), place)))
    for part in keywords.split(","):
        wanted = understand(job.country, part)
        if not (wanted.typed or wanted.places):
            continue
        if (
            all(fold(word) in text for word in wanted.words)
            and (
                not wanted.occupations
                or job.occupation in wanted.occupations
                or any(word in title for item in wanted.occupations for word in _title_words(item))
            )
            and (
                not wanted.places
                or any(
                    (spot.region and spot.region == job.canton) or any(f" {_plain(name)} " in place for name in spot.names)
                    for spot in wanted.places
                )
            )
        ):
            return True
    return False


# ---------------------------------------------------------------- search conditions

_SPACES = ",/()-"


def _plain(folded: str) -> str:
    for sign in _SPACES:
        folded = folded.replace(sign, " ")
    return " ".join(folded.split())


def _occupation_condition(ids: tuple[str, ...]) -> ColumnElement[bool]:
    return or_(
        Job.occupation.in_(ids),
        *(Job.title.icontains(word, autoescape=True) for item in ids for word in _title_words(item)),
    )


def _place_condition(places: tuple[Place, ...]) -> ColumnElement[bool]:
    """Whole words only: "Wil" is not "Wiler"."""
    location: Any = func.lower(func.coalesce(Job.location, ""))
    for sign in _SPACES:
        location = func.replace(location, sign, " ")
    location = " " + func.replace(location, "ß", "ss") + " "
    parts: list[ColumnElement[bool]] = []
    for place in places:
        parts += [location.contains(f" {_plain(name)} ", autoescape=True) for name in place.names]
        if place.region:
            parts.append(Job.canton == place.region)
    return or_(*parts)


def _word_condition(word: str) -> ColumnElement[bool]:
    return or_(
        *(
            column.icontains(word, autoescape=True)
            for column in (Job.title, Job.company, Job.description, Job.location, Job.skills.cast(String))
        )
    )


def _workload_condition(workload: str) -> ColumnElement[bool]:
    def says(*words: str) -> ColumnElement[bool]:
        return or_(*(Job.employment_type.icontains(word) for word in words))

    if workload == "part":
        return or_(says("part", "teilzeit"), Job.workload_max < 100)
    if workload == "full":
        no_part = or_(Job.employment_type.is_(None), ~says("part", "teilzeit"))
        return or_(
            says("full", "vollzeit"),
            and_(says("permanent"), no_part, or_(Job.workload_max.is_(None), Job.workload_max == 100)),
        )
    return or_(
        *(
            column.icontains(word)
            for column in (Job.title, Job.employment_type, Job.description)
            for word in ("minijob", "geringfügig", "aushilf", "stundenlohn")
        )
    )


def search_catalog(
    db: Session,
    *,
    q: str | None,
    country: str = "CH",
    canton: str | None = None,
    employment_type: str | None = None,
    workplace_type: str | None = None,
    no_experience: bool | None = None,
    no_degree: bool | None = None,
    min_salary: int | None = None,
    place: str | None = None,
    occupation: str | None = None,
    german_max: str | None = None,
    workload: str | None = None,
    apply_kind: str | None = None,
    posted_within: int | None = None,
    sort: str | None = None,
    client: int = 1,
    page: int = 1,
    per_page: int = 20,
) -> tuple[list[JobItem], int, dict[str, int], bool]:
    now = base.utcnow()
    wanted = understand(country, q)
    conditions: list[ColumnElement[bool]] = [
        Job.status == "active",
        Job.country == country,
        or_(Job.expires_at.is_(None), Job.expires_at > now),
    ]
    if client < CLIENT_WITH_LABELS:
        conditions.append(Job.source != "adzuna")
    if wanted.occupations:
        conditions.append(_occupation_condition(wanted.occupations))
    if wanted.places:
        conditions.append(_place_condition(wanted.places))
    conditions += [_word_condition(word) for word in wanted.words]
    if spot := place_from(country, place):
        conditions.append(_place_condition((spot,)))
    if occupation:
        conditions.append(_occupation_condition((occupation,)))
    if german_max:
        allowed = GERMAN_LEVELS[: GERMAN_LEVELS.index(german_max) + 1]
        conditions.append(or_(Job.german_level.is_(None), Job.german_level.in_(allowed)))
    if workload:
        conditions.append(_workload_condition(workload))
    if apply_kind == "email":
        conditions.append(or_(Job.apply_email.is_not(None), Job.apply_kind == "email"))
    elif apply_kind:
        conditions.append(Job.apply_kind == apply_kind)
    if posted_within:
        conditions.append(func.coalesce(Job.posted_at, Job.first_seen_at) >= now - timedelta(days=posted_within))
    if canton:
        conditions.append(Job.canton == canton.upper())
    if employment_type:
        conditions.append(Job.employment_type.icontains(employment_type, autoescape=True))
    if workplace_type:
        conditions.append(Job.workplace_type == workplace_type)
    if no_experience is not None:
        conditions.append(Job.no_experience_required.is_(no_experience))
    if no_degree:
        conditions.append(Job.degree_required.is_(False))
    if min_salary is not None:
        conditions.append(or_(Job.salary_max >= min_salary, Job.salary_min >= min_salary))

    counts = {
        str(source): int(number)
        for source, number in db.execute(select(Job.source, func.count()).where(*conditions).group_by(Job.source)).all()
    }
    newest = (Job.posted_at.desc().nullslast(), Job.last_seen_at.desc(), Job.id)
    # Paid places: the two newest on top of the first page, the others stand where they belong.
    pinned = list(
        db.execute(select(Job.id).where(*conditions, Job.is_promoted.is_(True)).order_by(*newest).limit(PINNED)).scalars()
    )
    order: list[Any] = [case((Job.id.in_(pinned), 0), else_=1)] if pinned else []
    if (sort or ("relevance" if wanted.typed else "newest")) == "relevance" and wanted.typed:
        groups: list[Any] = [(and_(*(Job.title.icontains(word, autoescape=True) for word in wanted.typed)), 0)]
        if wanted.occupations:
            groups.append((Job.occupation.in_(wanted.occupations), 1))
        order.append(case(*groups, else_=2))
    if german_max:
        order.append(case((Job.german_level.is_not(None), 0), else_=1))
    rows = (
        db.execute(
            select(Job).where(*conditions).order_by(*order, *newest).offset((page - 1) * per_page).limit(per_page)
        )
        .scalars()
        .all()
    )
    items = [job_to_item(row, now) for row in rows]
    return items, sum(counts.values()), counts, bool(items) and all(item.freshness == "stale" for item in items)


def has_vacancies(db: Session, country: str) -> bool:
    return db.scalar(select(Job.id).where(Job.status == "active", Job.country == country).limit(1)) is not None


def outside_links(country: str, q: str | None, place: str | None, occupation: str | None) -> list[JobOutsideLink]:
    """The official portals with the search filled in. We do not copy their vacancies."""
    wanted = understand(country, q)
    ids = ([occupation] if occupation else []) + list(wanted.occupations)
    known = occupation_by_id()
    what = quote(known[ids[0]].query if ids else " ".join(wanted.typed), safe="")
    spot = place_from(country, place) or next(iter(wanted.places), None)
    where = quote(spot.names[0].title() if spot else "", safe="")
    eures = ("EURES", "https://europa.eu/eures/portal/jv-se/search?lang=de")
    links = {
        "CH": [
            ("Job-Room", "https://www.job-room.ch/job-search"),
            ("jobs.ch", f"https://www.jobs.ch/de/stellenangebote/?term={what}&location={where}"),
            eures,
        ],
        "DE": [
            ("Bundesagentur für Arbeit", f"https://www.arbeitsagentur.de/jobsuche/suche?was={what}&wo={where}"),
            eures,
        ],
        "AT": [
            ("AMS alle jobs", f"https://jobs.ams.at/public/emps/?query={what}&location={where}"),
            (
                "karriere.at",
                "/".join(["https://www.karriere.at/jobs", *(part for part in (what, where) if part)]),
            ),
            eures,
        ],
    }
    return [JobOutsideLink(title=title, url=url) for title, url in links.get(country, [eures])]


# ---------------------------------------------------------------- match

_TEXTS = {
    "uk": {
        "title": "Посада: {}", "german": "Німецька підходить", "permit": "Дозвіл підходить", "canton": "Регіон: {}",
        "experience": "Досвід підходить", "no_experience": "Можна без досвіду", "employment_type": "Тип зайнятості",
        "remote": "Можна віддалено", "general": "Загальна відповідність профілю", "need_german": "Німецька {}",
        "need_permit": "Дозвіл {}",
    },
    "en": {
        "title": "Job title: {}", "german": "German fits", "permit": "Permit fits", "canton": "Region: {}",
        "experience": "Experience fits", "no_experience": "No experience needed", "employment_type": "Working hours fit",
        "remote": "Remote possible", "general": "Fits your profile in general", "need_german": "German {}",
        "need_permit": "Permit {}",
    },
    "de": {
        "title": "Stelle: {}", "german": "Deutsch passt", "permit": "Bewilligung passt", "canton": "Region: {}",
        "experience": "Erfahrung passt", "no_experience": "Ohne Erfahrung möglich", "employment_type": "Pensum passt",
        "remote": "Homeoffice möglich", "general": "Passt allgemein zu deinem Profil", "need_german": "Deutsch {}",
        "need_permit": "Bewilligung {}",
    },
}  # fmt: skip
_GERMAN_IN_PROFILE_RE = re.compile(r"^\s*(?:de|deutsch|german|німецька)\W*(a1|a2|b1|b2|c1|c2)\b")
_LANGUAGE_CODES = {"english": ("en", "engl", "англ"), "french": ("fr", "фран"), "italian": ("it", "італ")}
# A list of skills says nothing about diplomas.
_NOT_JUDGED = {"degree", "vocational", "recognition"}


def answer_language(header: str | None) -> str:
    for part in (header or "").lower().split(","):
        if (code := part.strip()[:2]) in _TEXTS:
            return code
    return "uk"


@dataclass
class _Score:
    earned: float = 0
    possible: float = 0
    limit: int = 100

    def add(self, points: float, share: float) -> None:
        self.possible += points
        self.earned += points * share

    def result(self) -> int:
        """Of 100. Where little is known, the unknown part counts half."""
        unknown = max(0.0, 40 - self.possible)
        return min(self.limit, round((self.earned + unknown / 2) / (self.possible + unknown) * 100))


def _score(profile: JobMatchProfile, job: Job, wanted: Wanted, language: str) -> tuple[int, dict[str, list[str]]]:
    texts = _TEXTS[language]
    score = _Score()
    yes: list[tuple[str, str]] = []
    no: list[tuple[str, str]] = []
    title = fold(job.title)

    hits = [word for word in wanted.typed if len(word) > 2 and fold(word) in title]
    if hits:
        score.add(35, 1)
        yes.append(("title", texts["title"].format(", ".join(hits[:3]))))
    elif wanted.occupations and OCCUPATION_SCORED:
        score.add(35, float(job.occupation in wanted.occupations))
    elif wanted.typed and not wanted.occupations:
        score.add(35, 0)

    skills = fold(" | ".join(profile.skills))
    spoken = [fold(value) for value in profile.languages]
    known = requirements()
    asked: list[tuple[str, int | None, bool]] = []
    for row in job.requirement_codes or []:
        item = known.get(row.get("code", ""))
        if item is None or row.get("wish") or item.kind not in {"skill", "document"} or item.code in _NOT_JUDGED:
            continue
        if item.code in _LANGUAGE_CODES:
            if not spoken:
                continue
            has = any(value.startswith(_LANGUAGE_CODES[item.code]) for value in spoken)
        else:
            has = bool(item.pattern.search(skills))
        asked.append((item.code, row.get("group"), has))
    if asked and (profile.skills or spoken):
        met_groups = {group for _, group, has in asked if has and group is not None}
        met = [has or group in met_groups for _, group, has in asked]
        score.add(25, sum(met) / len(met))
        yes += [(code, known[code].labels[language]) for code, _, has in asked if has]
        no += [(code, known[code].labels[language]) for (code, _, has), ok in zip(asked, met, strict=True) if not ok]

    mine = next((match[1] for value in spoken if (match := _GERMAN_IN_PROFILE_RE.match(value))), None)
    if job.german_level == "none" or (mine and job.german_level):
        short = GERMAN_LEVELS.index(job.german_level or "none") - GERMAN_LEVELS.index(mine or "none")
        # A level that was only guessed counts half.
        score.add(20 if job.german_level_stated else 10, 1 if short <= 0 else 0.5 if short == 1 else 0)
        if short <= 0:
            yes.append(("german", texts["german"]))
        else:
            no.append(("german", texts["need_german"].format((job.german_level or "").upper())))
        if short >= 2:
            score.limit = min(score.limit, 49)

    if job.no_experience_required:
        score.add(10, 1)
        yes.append(("no_experience", texts["no_experience"]))
    elif profile.experience_level and any(row.get("code") == "experience" for row in job.requirement_codes or []):
        beginner = profile.experience_level.lower() in {"junior", "entry", "none", "beginner", "no_experience"}
        score.add(10, 0.5 if beginner else 1)
        if not beginner:
            yes.append(("experience", texts["experience"]))

    if profile.permit and job.permit_requirements:
        fits = profile.permit.upper() in {code.upper() for code in job.permit_requirements}
        score.add(10, float(fits))
        if fits:
            yes.append(("permit", texts["permit"]))
        else:
            no.append(("permit", texts["need_permit"].format("/".join(job.permit_requirements))))
            score.limit = min(score.limit, 49)

    if profile.employment_type and job.employment_type:
        fits = profile.employment_type.lower() in job.employment_type.lower()
        score.add(5, float(fits))
        if fits:
            yes.append(("employment_type", texts["employment_type"]))
    if profile.remote and job.workplace_type in {"remote", "hybrid"}:
        score.add(5, 1)
        yes.append(("remote", texts["remote"]))
    if profile.canton and profile.canton == job.canton:
        yes.append(("canton", texts["canton"].format(profile.canton.partition("-")[2] or profile.canton)))
    return score.result(), {
        "reasons": [text for _, text in yes][:6] or [texts["general"]],
        "reason_codes": [code for code, _ in yes][:6],
        "missing": [text for _, text in no][:6],
        "missing_codes": [code for code, _ in no][:6],
    }


def match_jobs(db: Session, profile: JobMatchProfile, language: str = "uk") -> JobMatchResponse:
    """The stored vacancies of the wanted profession, best ones first. Explained, and without any AI."""
    now = base.utcnow()
    wanted = understand(profile.country, profile.desired_position)
    conditions: list[ColumnElement[bool]] = [
        Job.status == "active",
        Job.country == profile.country,
        or_(Job.expires_at.is_(None), Job.expires_at > now),
    ]
    if profile.client < CLIENT_WITH_LABELS:
        conditions.append(Job.source != "adzuna")
    if profile.canton:
        conditions.append(or_(Job.canton == profile.canton, Job.workplace_type == "remote"))
    if wanted.occupations:
        conditions.append(_occupation_condition(wanted.occupations))
    rows = (
        db.execute(select(Job).where(*conditions).order_by(Job.posted_at.desc().nullslast(), Job.id).limit(300))
        .scalars()
        .all()
    )
    scored = [(job, *_score(profile, job, wanted, language)) for job in rows]
    # sorted() keeps the order of equal scores: the newest first.
    best = sorted(scored, key=lambda row: row[1], reverse=True)[: profile.limit]
    filled = (
        profile.desired_position,
        profile.skills,
        profile.canton,
        profile.employment_type,
        profile.experience_level,
        profile.languages,
    )
    return JobMatchResponse(
        items=[
            JobMatchItem(job=job_to_item(job, now), score=score, method="explainable", **details)
            for job, score, details in best
        ],
        method="explainable",
        profile_quality=round(sum(bool(value) for value in filled) / len(filled) * 100),
    )
