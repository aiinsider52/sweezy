"""The stored vacancies: search, match and the answer format."""
from __future__ import annotations

import math
import os
import re
from datetime import datetime, timedelta, timezone

from sqlalchemy import String, and_, func, or_, select
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.logging import get_logger
from ..models.job import Job
from ..schemas.job import JobItem, JobMatchItem, JobMatchProfile, JobMatchResponse

log = get_logger(module="jobs")
settings = get_settings()


def job_to_item(job: Job, now: datetime | None = None) -> JobItem:
    now = now or datetime.now(timezone.utc)
    last_seen = job.last_seen_at
    if last_seen.tzinfo is None:
        last_seen = last_seen.replace(tzinfo=timezone.utc)
    age = now - last_seen
    freshness = (
        "fresh"
        if age <= timedelta(hours=24)
        else ("recent" if age <= timedelta(hours=72) else "stale")
    )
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
        can_message=bool(job.employer_id),
        status=job.status,
        freshness=freshness,
        expires_at=job.expires_at,
    )


def search_catalog(
    db: Session,
    *,
    q: str | None,
    country: str = "CH",
    canton: str | None,
    employment_type: str | None,
    workplace_type: str | None,
    no_experience: bool | None,
    no_degree: bool | None,
    min_salary: int | None,
    page: int,
    per_page: int,
) -> tuple[list[JobItem], int, dict[str, int], bool]:
    now = datetime.now(timezone.utc)
    conditions = [
        Job.status == "active",
        Job.country == country,
        or_(Job.expires_at.is_(None), Job.expires_at > now),
    ]
    if q and q.strip():
        terms = [term for term in re.split(r"\s+", q.strip()) if term]
        for term in terms:
            like = f"%{term}%"
            conditions.append(
                or_(
                    Job.title.ilike(like),
                    Job.company.ilike(like),
                    Job.description.ilike(like),
                    Job.skills.cast(String).ilike(like),
                )
            )
    if canton:
        conditions.append(Job.canton == canton.upper())
    if employment_type:
        conditions.append(Job.employment_type.ilike(f"%{employment_type}%"))
    if workplace_type:
        conditions.append(Job.workplace_type == workplace_type)
    if no_experience is not None:
        conditions.append(Job.no_experience_required.is_(no_experience))
    if no_degree:
        conditions.append(Job.degree_required.is_(False))
    if min_salary is not None:
        conditions.append(
            or_(Job.salary_max >= min_salary, Job.salary_min >= min_salary)
        )
    stmt = select(Job).where(and_(*conditions))
    total = (
        db.scalar(select(func.count()).select_from(Job).where(and_(*conditions))) or 0
    )
    rows = (
        db.execute(
            stmt.order_by(
                Job.is_promoted.desc(),
                Job.is_verified.desc(),
                Job.posted_at.desc().nullslast(),
                Job.last_seen_at.desc(),
            )
            .offset((page - 1) * per_page)
            .limit(per_page)
        )
        .scalars()
        .all()
    )
    sources = dict(
        db.execute(
            select(Job.source, func.count())
            .where(and_(*conditions))
            .group_by(Job.source)
        ).all()
    )
    stale = bool(rows) and all(
        job_to_item(row, now).freshness == "stale" for row in rows
    )
    return (
        [job_to_item(row, now) for row in rows],
        int(total),
        {str(k): int(v) for k, v in sources.items()},
        stale,
    )


def _tokens(value: str) -> set[str]:
    stop = {
        "and",
        "the",
        "for",
        "mit",
        "und",
        "der",
        "die",
        "das",
        "ein",
        "eine",
        "in",
        "im",
        "von",
    }
    return {
        word for word in re.findall(r"[\w+#.-]{2,}", value.lower()) if word not in stop
    }


def _explainable_score(
    profile: JobMatchProfile, job: Job
) -> tuple[int, list[str], list[str]]:
    desired = _tokens(profile.desired_position)
    skills = {skill.strip().lower() for skill in profile.skills if skill.strip()}
    job_text = _tokens(
        f"{job.title} {job.description or ''} {' '.join(job.skills or [])}"
    )
    reasons: list[str] = []
    missing: list[str] = []
    score = 20
    title_matches = desired & _tokens(job.title)
    if title_matches:
        score += min(30, len(title_matches) * 15)
        reasons.append(f"Посада: {', '.join(sorted(title_matches)[:3])}")
    skill_matches = {
        skill
        for skill in skills
        if skill in (job.description or "").lower() or skill in job_text
    }
    if skill_matches:
        score += min(30, len(skill_matches) * 8)
        reasons.append(f"Навички: {', '.join(sorted(skill_matches)[:4])}")
    missing.extend(sorted(skills - skill_matches)[:4])
    if profile.canton and profile.canton == job.canton:
        score += 10
        reasons.append(f"Кантон {profile.canton}")
    if (
        profile.employment_type
        and profile.employment_type.lower() in (job.employment_type or "").lower()
    ):
        score += 5
        reasons.append("Тип зайнятості")
    if profile.remote and job.workplace_type in {"remote", "hybrid"}:
        score += 5
        reasons.append("Remote / hybrid")
    if profile.permit and (
        not job.permit_requirements
        or profile.permit.upper() in {p.upper() for p in job.permit_requirements}
    ):
        score += 5
        reasons.append("Permit сумісний")
    return min(score, 100), reasons or ["Загальна відповідність профілю"], missing


async def match_jobs(db: Session, profile: JobMatchProfile) -> JobMatchResponse:
    conditions = [Job.status == "active", Job.country == profile.country]
    if profile.canton:
        conditions.append(
            or_(Job.canton == profile.canton, Job.workplace_type == "remote")
        )
    rows = (
        db.execute(
            select(Job)
            .where(and_(*conditions))
            .order_by(Job.posted_at.desc().nullslast())
            .limit(100)
        )
        .scalars()
        .all()
    )
    scores = [_explainable_score(profile, job) for job in rows]
    method = "explainable"
    if (
        settings.OPENAI_API_KEY
        and rows
        and (profile.desired_position or profile.skills)
    ):
        try:
            from openai import AsyncOpenAI

            client = AsyncOpenAI(api_key=settings.OPENAI_API_KEY)
            query = f"{profile.desired_position}. Skills: {', '.join(profile.skills)}. Experience: {profile.experience_level or ''}"
            texts = [query] + [
                f"{job.title}. {job.company or ''}. {job.snippet or job.description or ''}"[
                    :6000
                ]
                for job in rows
            ]
            response = await client.embeddings.create(
                model=os.getenv("OPENAI_EMBEDDING_MODEL", "text-embedding-3-small"),
                input=texts,
            )
            vectors = [item.embedding for item in response.data]
            query_vector = vectors[0]
            for index, vector in enumerate(vectors[1:]):
                dot = sum(a * b for a, b in zip(query_vector, vector))
                norm = (
                    math.sqrt(
                        sum(a * a for a in query_vector) * sum(b * b for b in vector)
                    )
                    or 1
                )
                semantic = max(0.0, min(1.0, dot / norm))
                base, reasons, missing = scores[index]
                scores[index] = (
                    min(100, round(base * 0.45 + semantic * 100 * 0.55)),
                    reasons,
                    missing,
                )
            method = "semantic"
        except Exception as exc:  # noqa: BLE001 - semantic service failure must fall back locally
            log.warning("job_semantic_match_fallback", error=str(exc))
    ranked = sorted(zip(rows, scores), key=lambda pair: pair[1][0], reverse=True)[
        : profile.limit
    ]
    quality_fields = [
        profile.desired_position,
        profile.skills,
        profile.canton,
        profile.employment_type,
        profile.experience_level,
        profile.languages,
    ]
    quality = round(
        sum(bool(value) for value in quality_fields) / len(quality_fields) * 100
    )
    return JobMatchResponse(
        items=[
            JobMatchItem(
                job=job_to_item(job),
                score=score,
                reasons=reasons,
                missing=missing,
                method=method,
            )
            for job, (score, reasons, missing) in ranked
        ],
        method=method,
        profile_quality=quality,
    )
