from __future__ import annotations

import asyncio
import contextlib
import json
import math
from collections.abc import AsyncIterator
from datetime import datetime, timezone
from typing import Annotated
from urllib.parse import quote

from fastapi import APIRouter, BackgroundTasks, Depends, Header, HTTPException, Query, Request, Response, status
from fastapi.concurrency import run_in_threadpool
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from starlette.datastructures import UploadFile
from starlette.formparsers import MultiPartException, MultiPartParser

from ..core.countries import normalize_country_code, normalize_subdivision_code
from ..core.database import SessionLocal
from ..core.rate_limit import allow, client_address, limiter
from ..core.security import decode_token
from ..dependencies import CurrentAdmin, CurrentUser, DBSession, OptionalCurrentUser
from ..models.chat import NotificationOutbox
from ..models.job import (
    Job,
    JobAlert,
    JobApplication,
    JobEmployerProfile,
    JobFavorite,
    JobReport,
    JobSearchEvent,
)
from ..services.moderation import ensure_case
from ..schemas.job import (
    EmployerApplicationOut,
    EmployerApplicationStatusUpdate,
    EmployerJobCreate,
    EmployerNoticeOut,
    EmployerProfileOut,
    EmployerProfileUpsert,
    JobAlertCreate,
    JobAlertOut,
    JobApplicationOut,
    JobApplicationUpsert,
    JobCatalogOut,
    JobFavoriteIn,
    JobFavoriteOut,
    JobItem,
    JobMatchProfile,
    JobMatchResponse,
    JobReportCreate,
    JobReportOut,
    JobSearchEventOut,
    JobSearchResponse,
    JobTranslationOut,
    JobTranslationRequest,
    ProviderHealth,
)
from ..services import job_applications
from ..services.job_applications import TRANSITIONS, problem
from ..services.job_sources.base import job_fingerprint
from ..services.job_sources.text import derive
from ..services.job_sources.words import occupation_by_id
from ..services.jobs_aggregator import (
    provider_health,
    refresh_from_adzuna,
    sync_jobs,
    translate_job_description,
)
from ..services.jobs_catalog import (
    CLIENT_WITH_LABELS,
    CONSENT_VERSION,
    answer_language,
    catalog,
    has_vacancies,
    job_to_item,
    match_jobs,
    outside_links,
    search_catalog,
)
from ..services.users import UserService

router = APIRouter()
admin_router = APIRouter()
_optional_bearer = HTTPBearer(auto_error=False)
FREE_FAVORITES_LIMIT = 3
MAX_JOB_ALERTS_PER_USER = 10
# One vacancy form with a CV: the file, the text fields and the frame around them.
MAX_APPLY_BODY = job_applications.MAX_RESUME_BYTES + 128 * 1024


def _is_premium(user) -> bool:
    subscription = getattr(user, "subscription_status", "free") or "free"
    expire_at = getattr(user, "subscription_expire_at", None)
    if subscription not in {"trial", "premium"}:
        return False
    if expire_at is None:
        return True
    try:
        return expire_at > datetime.now(timezone.utc)
    except (TypeError, ValueError):
        return True


def _optional_user_id(
    db: DBSession,
    credentials: Annotated[
        HTTPAuthorizationCredentials | None, Depends(_optional_bearer)
    ],
) -> str | None:
    if credentials is None:
        return None
    try:
        payload = decode_token(credentials.credentials)
        user_id = payload.get("sub")
        user = UserService.get_by_id(db, user_id) if user_id else None
        return user.id if user and user.is_active else None
    except Exception:  # noqa: BLE001 - optional authentication must never break public catalog
        return None


@router.get("/search", response_model=JobSearchResponse)
@limiter.limit("60/minute")
def search(
    request: Request,
    db: DBSession,
    user: OptionalCurrentUser,
    q: str | None = Query(None, max_length=300),
    canton: str | None = Query(None, max_length=10),
    country: str = Query("CH", min_length=2, max_length=2),
    employment_type: str | None = Query(None, max_length=60),
    workplace_type: str | None = Query(None, pattern="^(remote|hybrid|on_site)$"),
    no_experience: bool | None = None,
    no_degree: bool | None = None,
    min_salary: int | None = Query(None, ge=0, le=1_000_000),
    place: str | None = Query(None, max_length=80),
    occupation: str | None = Query(None, max_length=24),
    german_max: str | None = Query(None, pattern="^(none|a1|a2|b1|b2|c1|c2)$"),
    workload: str | None = Query(None, pattern="^(full|part|mini)$"),
    apply_kind: str | None = Query(None, pattern="^(in_app|email|form|website)$"),
    posted_within: int | None = Query(None, ge=1, le=60),
    sort: str | None = Query(None, pattern="^(relevance|newest)$"),
    client: int = Query(1, ge=1, le=99, description="2 or more: the app shows source labels to everybody"),
    page: int = Query(1, ge=1, le=1_000),
    per_page: int = Query(20, ge=1, le=100),
) -> JobSearchResponse:
    """Open to guests: the terms of the sources ask for a list that everybody can see."""
    country = normalize_country_code(country)
    canton = normalize_subdivision_code(country, canton)
    if occupation is not None and occupation not in occupation_by_id():
        raise HTTPException(status_code=422, detail="Unknown occupation")
    if client >= CLIENT_WITH_LABELS and page == 1:
        guest = f"ip:{client_address(request)}"
        refresh_from_adzuna(
            db, country, q, occupation, place, lambda: user is not None or allow("20/hour", "jobs-live", guest)
        )
    items, total, sources, is_stale = search_catalog(
        db,
        q=q,
        country=country,
        canton=canton,
        employment_type=employment_type,
        workplace_type=workplace_type,
        no_experience=no_experience,
        no_degree=no_degree,
        min_salary=min_salary,
        place=place,
        occupation=occupation,
        german_max=german_max,
        workload=workload,
        apply_kind=apply_kind,
        posted_within=posted_within,
        sort=sort,
        client=client,
        page=page,
        per_page=per_page,
    )
    health = provider_health(db)
    catalog_status = "stale" if is_stale else "ready"
    if total == 0:
        # A search without hits is just empty. Only a country without any vacancy is a fault of ours.
        healthy = any(item.configured and item.status in {"healthy", "syncing"} for item in health)
        catalog_status = "empty" if healthy or has_vacancies(db, country) else "source_unavailable"
    if q and q.strip():
        try:
            db.add(JobSearchEvent(keyword=q.strip().lower(), canton=canton, country=country, result_count=total))
            db.commit()
        except SQLAlchemyError:
            db.rollback()
    return JobSearchResponse(
        items=items,
        total=total,
        page=page,
        per_page=per_page,
        pages=max(1, math.ceil(total / per_page)),
        sources=sources,
        catalog_status=catalog_status,
        is_stale=is_stale,
        providers=health,
        outside_links=outside_links(country, q, place, occupation),
    )


@router.get("/catalog", response_model=JobCatalogOut)
def job_catalog(response: Response) -> dict:
    """Professions with their words, so that the app understands a search like the server does."""
    response.headers["Cache-Control"] = "public, max-age=86400"
    return catalog()


@router.get("/sources", response_model=list[ProviderHealth])
def sources(db: DBSession) -> list[ProviderHealth]:
    return provider_health(db)


@router.post("/analytics/events", status_code=status.HTTP_204_NO_CONTENT)
def log_event(
    db: DBSession,
    keyword: str = Query(..., min_length=1, max_length=300),
    canton: str | None = None,
    country: str = Query("CH", min_length=2, max_length=2),
):
    try:
        country = normalize_country_code(country)
        canton = normalize_subdivision_code(country, canton)
        db.add(JobSearchEvent(keyword=keyword.strip().lower(), canton=canton, country=country))
        db.commit()
    except SQLAlchemyError:
        db.rollback()


@router.get("/analytics/top", response_model=list[JobSearchEventOut])
def top_keywords(db: DBSession, country: str = Query("CH", min_length=2, max_length=2), limit: int = Query(10, ge=1, le=100)):
    country = normalize_country_code(country)
    rows = (
        db.query(
            JobSearchEvent.keyword, JobSearchEvent.canton, JobSearchEvent.country, func.count().label("count")
        )
        .filter(JobSearchEvent.country == country)
        .group_by(JobSearchEvent.keyword, JobSearchEvent.canton, JobSearchEvent.country)
        .order_by(func.count().desc())
        .limit(limit)
        .all()
    )
    return [
        JobSearchEventOut(keyword=row[0], canton=row[1], country=row[2], count=row[3]) for row in rows
    ]


@router.get("/favorites", response_model=list[JobFavoriteOut])
def list_favorites(user: CurrentUser, db: DBSession, country: str = Query("CH", min_length=2, max_length=2)):
    country = normalize_country_code(country)
    return (
        db.execute(
            select(JobFavorite)
            .where(JobFavorite.user_id == user.id, JobFavorite.country == country)
            .order_by(JobFavorite.created_at.desc())
        )
        .scalars()
        .all()
    )


@router.post(
    "/favorites", response_model=JobFavoriteOut, status_code=status.HTTP_201_CREATED
)
def add_favorite(payload: JobFavoriteIn, user: CurrentUser, db: DBSession):
    existing = db.execute(
        select(JobFavorite).where(
            JobFavorite.user_id == user.id, JobFavorite.job_id == payload.job_id
        )
    ).scalar_one_or_none()
    if existing:
        return existing
    if not _is_premium(user):
        count = (
            db.scalar(
                select(func.count(JobFavorite.id)).where(JobFavorite.user_id == user.id)
            )
            or 0
        )
        if count >= FREE_FAVORITES_LIMIT:
            raise HTTPException(
                status_code=402, detail="Favorites limit reached for Free plan"
            )
    favorite = JobFavorite(user_id=user.id, **payload.model_dump())
    db.add(favorite)
    job_applications.save_favorite(db, favorite)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        existing = db.execute(
            select(JobFavorite).where(
                JobFavorite.user_id == user.id,
                JobFavorite.job_id == payload.job_id,
            )
        ).scalar_one_or_none()
        if existing:
            return existing
        raise
    db.refresh(favorite)
    return favorite


@router.delete("/favorites/by-job/{job_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_favorite_by_job(job_id: str, user: CurrentUser, db: DBSession):
    favorite = db.execute(
        select(JobFavorite).where(
            JobFavorite.user_id == user.id, JobFavorite.job_id == job_id
        )
    ).scalar_one_or_none()
    if favorite:
        job_applications.drop_favorite(db, favorite)
        db.delete(favorite)
        db.commit()


@router.delete("/favorites/{favorite_id}", status_code=status.HTTP_204_NO_CONTENT)
def remove_favorite(favorite_id: str, user: CurrentUser, db: DBSession):
    favorite = db.execute(
        select(JobFavorite).where(
            JobFavorite.id == favorite_id, JobFavorite.user_id == user.id
        )
    ).scalar_one_or_none()
    if not favorite:
        raise HTTPException(status_code=404, detail="Favorite not found")
    job_applications.drop_favorite(db, favorite)
    db.delete(favorite)
    db.commit()


@router.get("/applications", response_model=list[JobApplicationOut])
def list_applications(user: CurrentUser, db: DBSession):
    rows = db.execute(
        select(JobApplication).where(JobApplication.user_id == user.id).order_by(JobApplication.updated_at.desc())
    ).scalars()
    return job_applications.answers(db, user.id, list(rows))


@router.put("/applications/{job_id}", response_model=JobApplicationOut)
def upsert_application(job_id: str, payload: JobApplicationUpsert, user: CurrentUser, db: DBSession):
    """Only the fields that are in the body are written: a new status must not erase the letter."""
    if payload.job_id != job_id:
        raise HTTPException(status_code=400, detail="job_id does not match path")
    application = job_applications.find(db, user.id, job_id, lock=True)
    if (
        application
        and payload.status != application.status
        and payload.status not in TRANSITIONS[application.status]
    ):
        raise HTTPException(
            status_code=409,
            detail=f"Invalid transition: {application.status} -> {payload.status}",
        )
    job = db.get(Job, job_id)
    if application is None:
        if payload.status not in {"saved", "prepared"}:
            raise HTTPException(
                status_code=409,
                detail=f"Application must start as saved or prepared, not {payload.status}",
            )
        if not job or job.status not in {"active", "closed", "expired"}:
            raise HTTPException(status_code=404, detail="Job not found")
        application = job_applications.from_job(user.id, job)
        db.add(application)
    # A letter that was sent inside Sweezy is what the employer reads: it stays as it was sent.
    sent = application.channel == "in_app" and application.status not in {"saved", "prepared"}
    application.status = payload.status
    for name in payload.model_fields_set & {"notes", "cover_letter", "next_action_at", "channel"}:
        if not (sent and name in {"cover_letter", "channel"}):
            setattr(application, name, getattr(payload, name))
    if payload.status == "applied" and application.applied_at is None:
        application.applied_at = datetime.now(timezone.utc)
    if payload.status == "withdrawn" and (application.channel == "in_app" or (job and job.employer_id)):
        db.flush()
        job_applications.forget_candidate(db, application)
    db.commit()
    db.refresh(application)
    return job_applications.answers(db, user.id, [application])[0]


@router.delete("/applications/{job_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_application(job_id: str, user: CurrentUser, db: DBSession):
    application = job_applications.find(db, user.id, job_id)
    if application:
        job_applications.forget_candidate(db, application)
        db.delete(application)
        db.commit()


async def _limited(request: Request) -> AsyncIterator[bytes]:
    """The body, but never more than one application may have."""
    size = 0
    async for chunk in request.stream():
        size += len(chunk)
        if size > MAX_APPLY_BODY:
            raise problem(413, "resume_too_large")
        yield chunk


def _notify_employer(job_id: str) -> None:
    with SessionLocal() as db:
        job_applications.send_notices(db, job_id)


@router.post(
    "/{job_id}/apply",
    response_model=JobApplicationOut,
    status_code=status.HTTP_201_CREATED,
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "required": ["resume", "candidate_name", "contact_email", "consent"],
                        "properties": {
                            "resume": {"type": "string", "format": "binary"},
                            "candidate_name": {"type": "string", "minLength": 2, "maxLength": 150},
                            "contact_email": {"type": "string", "format": "email", "maxLength": 254},
                            "candidate_phone": {"type": "string", "maxLength": 40},
                            "cover_letter": {"type": "string", "maxLength": 6000},
                            "consent": {"type": "boolean"},
                            "consent_version": {"type": "string", "maxLength": 20},
                        },
                    }
                }
            },
        }
    },
)
# limit() counts every address of its own, so ten vacancies would be ten limits.
@limiter.shared_limit("5/minute", scope="job-apply")
async def apply_inside(
    request: Request, job_id: str, user: CurrentUser, db: DBSession, background: BackgroundTasks
) -> JobApplicationOut:
    """Send the CV to an employer in Sweezy. The body is read here and not by the framework, so that
    a huge upload is stopped at the limit and never kept."""
    try:
        if int(request.headers.get("content-length") or 0) > MAX_APPLY_BODY:
            raise problem(413, "resume_too_large")
        form = await MultiPartParser(
            request.headers, _limited(request), max_files=1, max_fields=10, max_part_size=64 * 1024
        ).parse()
    except (MultiPartException, ValueError, KeyError) as exc:
        raise problem(422, "invalid_form") from exc
    async with contextlib.AsyncExitStack() as stack:
        stack.push_async_callback(form.close)
        resume = form.get("resume")
        if not isinstance(resume, UploadFile):
            raise problem(415, "resume_not_pdf")
        if (resume.size or 0) > job_applications.MAX_RESUME_BYTES:
            raise problem(413, "resume_too_large")

        def text(name: str) -> str:
            value = form.get(name)
            return value if isinstance(value, str) else ""

        letter = job_applications.Letter(
            resume=await resume.read(),
            filename=resume.filename or "",
            name=text("candidate_name"),
            email=text("contact_email"),
            phone=text("candidate_phone"),
            text=text("cover_letter"),
            consent=text("consent"),
            consent_version=text("consent_version") or CONSENT_VERSION,
        )
    application = await run_in_threadpool(job_applications.send_inside, db, user, job_id, letter)
    background.add_task(_notify_employer, job_id)
    return (await run_in_threadpool(job_applications.answers, db, user.id, [application]))[0]


@router.get("/alerts", response_model=list[JobAlertOut])
def list_alerts(user: CurrentUser, db: DBSession):
    return (
        db.execute(
            select(JobAlert)
            .where(JobAlert.user_id == user.id)
            .order_by(JobAlert.created_at.desc())
        )
        .scalars()
        .all()
    )


@router.post("/alerts", response_model=JobAlertOut, status_code=status.HTTP_201_CREATED)
def create_alert(payload: JobAlertCreate, user: CurrentUser, db: DBSession):
    existing = db.execute(
        select(JobAlert).where(
            JobAlert.user_id == user.id,
            JobAlert.country == payload.country,
            func.lower(JobAlert.keywords) == payload.keywords.strip().lower(),
            JobAlert.canton == payload.canton,
            JobAlert.employment_type == payload.employment_type,
            JobAlert.workplace_type == payload.workplace_type,
        )
    ).scalar_one_or_none()
    if existing:
        return existing
    alert_count = (
        db.scalar(select(func.count(JobAlert.id)).where(JobAlert.user_id == user.id))
        or 0
    )
    if alert_count >= MAX_JOB_ALERTS_PER_USER:
        raise HTTPException(
            status_code=409,
            detail=f"Maximum {MAX_JOB_ALERTS_PER_USER} job alerts allowed",
        )
    alert = JobAlert(user_id=user.id, **payload.model_dump())
    db.add(alert)
    db.commit()
    db.refresh(alert)
    return alert


@router.put("/alerts/{alert_id}", response_model=JobAlertOut)
def update_alert(
    alert_id: str, payload: JobAlertCreate, user: CurrentUser, db: DBSession
):
    alert = db.execute(
        select(JobAlert).where(JobAlert.id == alert_id, JobAlert.user_id == user.id)
    ).scalar_one_or_none()
    if not alert:
        raise HTTPException(status_code=404, detail="Job alert not found")
    for key, value in payload.model_dump().items():
        setattr(alert, key, value)
    db.commit()
    db.refresh(alert)
    return alert


@router.delete("/alerts/{alert_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_alert(alert_id: str, user: CurrentUser, db: DBSession):
    alert = db.execute(
        select(JobAlert).where(JobAlert.id == alert_id, JobAlert.user_id == user.id)
    ).scalar_one_or_none()
    if not alert:
        raise HTTPException(status_code=404, detail="Job alert not found")
    db.delete(alert)
    db.commit()


@router.post("/match", response_model=JobMatchResponse)
@limiter.limit("20/hour")
def match(
    request: Request,
    payload: JobMatchProfile,
    user: CurrentUser,
    db: DBSession,
    accept_language: Annotated[str | None, Header()] = None,
):
    return match_jobs(db, payload, answer_language(accept_language))


@router.post("/{job_id}/report", status_code=status.HTTP_201_CREATED)
@limiter.limit("10/hour")
def report_job(
    request: Request,
    job_id: str,
    payload: JobReportCreate,
    user: CurrentUser,
    db: DBSession,
):
    if db.get(Job, job_id) is None:
        raise HTTPException(status_code=404, detail="Job not found")
    existing = db.execute(
        select(JobReport).where(
            JobReport.job_id == job_id, JobReport.reporter_id == user.id
        )
    ).scalar_one_or_none()
    if existing:
        return {"ok": True, "message": "Report already received"}
    report = JobReport(job_id=job_id, reporter_id=user.id, **payload.model_dump())
    db.add(report); db.flush()
    job = db.get(Job, job_id)
    ensure_case(db, source_type="job", source_id=job_id, subject_user_id=job.employer_id if job else None, reporter_id=user.id, reason=payload.reason, details=payload.details, context={"legacy_report_id": report.id, "title": job.title if job else None, "company": job.company if job else None})
    db.commit()
    return {"ok": True, "message": "Report received"}


@router.post("/{job_id}/translation", response_model=JobTranslationOut)
@limiter.limit("10/hour")
def translate_job(
    request: Request,
    job_id: str,
    payload: JobTranslationRequest,
    user: CurrentUser,
    db: DBSession,
) -> JobTranslationOut:
    job = db.get(Job, job_id)
    if not job or job.status != "active":
        raise HTTPException(status_code=404, detail="Job not found")
    try:
        text, cached = translate_job_description(db, job, payload.language)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc)) from exc
    return JobTranslationOut(
        job_id=job.id, language=payload.language, text=text, cached=cached
    )


@router.put("/employer/profile", response_model=EmployerProfileOut)
def upsert_employer_profile(
    payload: EmployerProfileUpsert, user: CurrentUser, db: DBSession
):
    profile = db.get(JobEmployerProfile, user.id)
    if profile is None:
        profile = JobEmployerProfile(user_id=user.id, **payload.model_dump(mode="json"))
        db.add(profile)
    else:
        for key, value in payload.model_dump(mode="json").items():
            setattr(profile, key, value)
    db.commit()
    db.refresh(profile)
    return profile


@router.get("/employer/profile", response_model=EmployerProfileOut)
def get_employer_profile(user: CurrentUser, db: DBSession):
    profile = db.get(JobEmployerProfile, user.id)
    if not profile:
        raise HTTPException(status_code=404, detail="Employer profile not found")
    return profile


@router.post(
    "/employer/jobs", response_model=JobItem, status_code=status.HTTP_201_CREATED
)
@limiter.limit("20/day")
def create_employer_job(
    request: Request, payload: EmployerJobCreate, user: CurrentUser, db: DBSession
):
    if not user.email_verified:
        raise HTTPException(status_code=403, detail="Verify your email before creating a job")
    profile = db.get(JobEmployerProfile, user.id)
    if not profile:
        raise HTTPException(status_code=409, detail="Create employer profile first")
    if payload.country != profile.country:
        raise HTTPException(status_code=422, detail="Job country must match employer profile country")
    now = datetime.now(timezone.utc)
    job = Job(
        source="sweezy",
        source_job_id=f"pending:{user.id}:{int(now.timestamp() * 1000)}",
        dedupe_key=job_fingerprint(
            payload.title, profile.company_name, payload.location
        ),
        canonical_url=str(
            payload.apply_url or f"sweezy://jobs/pending/{int(now.timestamp())}"
        ),
        apply_url=str(payload.apply_url or "sweezy://jobs/apply"),
        title=payload.title,
        company=profile.company_name,
        description=payload.description,
        snippet=payload.description[:1200],
        location=payload.location,
        canton=payload.canton.upper(),
        country=payload.country,
        salary_currency="CHF" if payload.country == "CH" else "EUR",
        employment_type=payload.employment_type,
        workplace_type=payload.workplace_type,
        workload_min=payload.workload_min,
        workload_max=payload.workload_max,
        salary_min=payload.salary_min,
        salary_max=payload.salary_max,
        salary_period=payload.salary_period,
        languages=payload.languages,
        skills=payload.skills,
        permit_requirements=payload.permit_requirements,
        experience_level=payload.experience_level,
        no_experience_required=payload.no_experience_required,
        degree_required=payload.degree_required,
        recognition_required=payload.recognition_required,
        employer_id=user.id,
        status="pending",
        is_verified=profile.is_verified,
        posted_at=now,
        last_seen_at=now,
        expires_at=payload.expires_at,
    )
    derive(job)
    db.add(job)
    db.commit()
    db.refresh(job)
    return job_to_item(job)


@router.get("/employer/jobs", response_model=list[JobItem])
def list_employer_jobs(user: CurrentUser, db: DBSession):
    rows = (
        db.execute(
            select(Job)
            .where(Job.employer_id == user.id)
            .order_by(Job.created_at.desc())
        )
        .scalars()
        .all()
    )
    return [job_to_item(row) for row in rows]


@router.get("/employer/applications", response_model=list[EmployerApplicationOut])
def list_employer_applications(user: CurrentUser, db: DBSession):
    return job_applications.for_employer(db, user.id)


@router.get("/employer/applications/{application_id}", response_model=EmployerApplicationOut)
def get_employer_application(application_id: str, user: CurrentUser, db: DBSession):
    """Opening one application. The candidate sees that it was opened, so the list does not count."""
    application, candidate = job_applications.one_for_employer(db, user.id, application_id)
    job_applications.mark_opened(db, application)
    return job_applications.employer_answers(db, [(application, candidate)])[0]


@router.get(
    "/employer/applications/{application_id}/resume",
    response_class=Response,
    responses={200: {"content": {"application/pdf": {}}}},
)
@limiter.shared_limit("30/minute", scope="job-resume")
def get_employer_application_resume(request: Request, application_id: str, user: CurrentUser, db: DBSession):
    file = job_applications.resume_for_employer(db, user.id, application_id)
    return Response(
        content=file.content,
        media_type="application/pdf",
        headers={
            "Content-Disposition": f"attachment; filename=\"Lebenslauf.pdf\"; filename*=UTF-8''{quote(file.filename)}",
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
        },
    )


@router.put("/employer/applications/{application_id}", response_model=EmployerApplicationOut)
def update_employer_application(
    application_id: str,
    payload: EmployerApplicationStatusUpdate,
    user: CurrentUser,
    db: DBSession,
):
    application, candidate = job_applications.one_for_employer(db, user.id, application_id)
    if payload.status != application.status and payload.status not in TRANSITIONS[application.status]:
        raise HTTPException(
            status_code=409,
            detail=f"Invalid transition: {application.status} -> {payload.status}",
        )
    application.status = payload.status
    application.employer_notes = payload.notes
    application.employer_opened_at = application.employer_opened_at or datetime.now(timezone.utc)
    event_key = f"job_application:{application.id}:{payload.status}"
    if not db.scalar(select(func.count(NotificationOutbox.id)).where(NotificationOutbox.event_key == event_key)):
        title, body = job_applications.status_push(db, application)
        db.add(
            NotificationOutbox(
                event_key=event_key,
                recipient_id=application.user_id,
                event_type="job_application_status",
                payload_json=json.dumps(
                    {
                        "aps": {"alert": {"title": title, "body": body[:180]}, "sound": "default"},
                        "type": "job_application_status",
                        "target_type": "job",
                        "target_id": application.job_id,
                        "job_id": application.job_id,
                        "application_id": application.id,
                        "status": payload.status,
                    },
                    ensure_ascii=False,
                ),
            )
        )
    db.commit()
    db.refresh(application)
    return job_applications.employer_answers(db, [(application, candidate)])[0]


@router.put("/employer/jobs/{job_id}", response_model=JobItem)
def update_employer_job(
    job_id: str, payload: EmployerJobCreate, user: CurrentUser, db: DBSession
):
    job = db.get(Job, job_id)
    if not job or job.employer_id != user.id:
        raise HTTPException(status_code=404, detail="Job not found")
    description_changed = job.description != payload.description
    for key, value in payload.model_dump(
        mode="json", exclude={"apply_url", "expires_at"}
    ).items():
        setattr(job, key, value)
    if description_changed:
        job.translations = {}
    job.dedupe_key = job_fingerprint(payload.title, job.company, payload.location)
    job.apply_url = str(payload.apply_url or job.apply_url)
    job.expires_at = payload.expires_at
    job.status = "pending"
    job.moderation_notes = None
    derive(job)
    db.commit()
    db.refresh(job)
    return job_to_item(job)


@router.delete("/employer/jobs/{job_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_employer_job(job_id: str, user: CurrentUser, db: DBSession):
    job = db.get(Job, job_id)
    if not job or job.employer_id != user.id:
        raise HTTPException(status_code=404, detail="Job not found")
    job.status = "closed"
    db.commit()


@router.get("/{job_id}", response_model=JobItem)
def get_job(
    job_id: str, db: DBSession, user_id: str | None = Depends(_optional_user_id)
):
    job = db.get(Job, job_id)
    if not job or (job.status != "active" and job.employer_id != user_id):
        raise HTTPException(status_code=404, detail="Job not found")
    return job_to_item(job)


@admin_router.post("/sync")
def sync_catalog(
    admin: CurrentAdmin,
    db: DBSession,
    provider: Annotated[list[str] | None, Query()] = None,
):
    """Not async on purpose: a sync takes minutes and must not stop the server loop."""
    return asyncio.run(sync_jobs(db, provider_names=provider, force=True))


@admin_router.get("/sources", response_model=list[ProviderHealth])
def admin_sources(admin: CurrentAdmin, db: DBSession):
    return provider_health(db, include_errors=True)


@admin_router.get("/notices", response_model=list[EmployerNoticeOut])
def open_employer_notices(admin: CurrentAdmin, db: DBSession):
    """Applications whose employer has not been reached by e-mail yet."""
    return job_applications.open_notices(db)


@admin_router.get("/reports", response_model=list[JobReportOut])
def job_reports(
    admin: CurrentAdmin,
    db: DBSession,
    report_status: str = Query("open", alias="status"),
):
    return (
        db.execute(
            select(JobReport)
            .where(JobReport.status == report_status)
            .order_by(JobReport.created_at.desc())
            .limit(500)
        )
        .scalars()
        .all()
    )


@admin_router.post("/reports/{report_id}/resolve", response_model=JobReportOut)
def resolve_job_report(report_id: str, admin: CurrentAdmin, db: DBSession):
    report = db.get(JobReport, report_id)
    if not report:
        raise HTTPException(status_code=404, detail="Report not found")
    report.status = "resolved"
    db.commit()
    db.refresh(report)
    return report


@admin_router.get("/employers", response_model=list[EmployerProfileOut])
def employers(admin: CurrentAdmin, db: DBSession, verified: bool | None = None):
    query = select(JobEmployerProfile).order_by(JobEmployerProfile.created_at.desc()).limit(500)
    if verified is not None:
        query = query.where(JobEmployerProfile.is_verified.is_(verified))
    return db.execute(query).scalars().all()


@admin_router.get("/pending", response_model=list[JobItem])
def pending_jobs(admin: CurrentAdmin, db: DBSession):
    rows = (
        db.execute(select(Job).where(Job.status == "pending").order_by(Job.created_at).limit(500))
        .scalars()
        .all()
    )
    return [job_to_item(row) for row in rows]


@admin_router.post("/{job_id}/approve", response_model=JobItem)
def approve_job(job_id: str, admin: CurrentAdmin, db: DBSession):
    job = db.get(Job, job_id)
    if not job:
        raise HTTPException(status_code=404, detail="Job not found")
    job.status = "active"
    job.is_verified = True
    job.last_seen_at = datetime.now(timezone.utc)
    derive(job)
    db.commit()
    db.refresh(job)
    return job_to_item(job)


@admin_router.post("/{job_id}/reject", response_model=JobItem)
def reject_job(
    job_id: str,
    admin: CurrentAdmin,
    db: DBSession,
    reason: str = Query(..., min_length=2, max_length=500),
):
    job = db.get(Job, job_id)
    if not job:
        raise HTTPException(status_code=404, detail="Job not found")
    job.status = "rejected"
    job.moderation_notes = reason
    db.commit()
    db.refresh(job)
    return job_to_item(job)


@admin_router.post("/employers/{user_id}/verify", response_model=EmployerProfileOut)
def verify_employer(user_id: str, admin: CurrentAdmin, db: DBSession):
    profile = db.get(JobEmployerProfile, user_id)
    if not profile:
        raise HTTPException(status_code=404, detail="Employer profile not found")
    profile.is_verified = True
    for job in (
        db.execute(select(Job).where(Job.employer_id == user_id)).scalars().all()
    ):
        job.is_verified = True
    db.commit()
    db.refresh(profile)
    return profile
