"""Applications: the person's own list, sending one inside Sweezy, and what the employer gets.

A CV goes to one employer, on request and with a recorded consent. It is deleted with the letter,
the name and the contacts as soon as the person withdraws, and after six months at the latest.
Nothing of it is written to logs, pushes or e-mails.
"""
from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass
from datetime import datetime, timedelta

from fastapi import HTTPException
from sqlalchemy import and_, exists, func, or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..core.logging import get_logger
from ..core.rate_limit import allow
from ..models.job import Job, JobApplication, JobApplicationFile, JobFavorite, JobReport
from ..models.notification import NotificationPreference
from ..models.user import User
from ..schemas.job import EmployerApplicationOut, EmployerNoticeOut, JobApplicationOut
from .email import EmailDeliveryError, send_new_application_email
from .job_sources import base
from .job_sources.base import aware, in_app_countries
from .job_sources.text import valid_email
from .push_notifications import enqueue_account_notification

log = get_logger(module="jobs")

MAX_RESUME_BYTES = 3 * 1024 * 1024
MAX_LETTER = 6_000
APPLICATIONS_PER_DAY = "10/day"
KEEP_REJECTED = timedelta(days=30)
# SECO: data of candidates at most six months.
KEEP_APPLICATION = timedelta(days=180)
NOTICE_ATTEMPTS = 8
NOTICE_PAUSE = timedelta(hours=1)
SENT = ("applied", "interview", "offer")
EMPLOYER_SEES = (*SENT, "rejected", "withdrawn")

TRANSITIONS = {
    "saved": {"prepared", "applied", "withdrawn"},
    "prepared": {"saved", "applied", "withdrawn"},
    "applied": {"interview", "rejected", "withdrawn"},
    "interview": {"offer", "rejected", "withdrawn"},
    "offer": {"withdrawn"},
    "rejected": {"saved"},
    "withdrawn": {"saved"},
}
_PHONE_RE = re.compile(r"[\d\s+()\-/.]{5,40}")
# What the AI leaves open: "[Telefonnummer]".
_GAP_RE = re.compile(r"\[[^\[\]\n]{2,80}\]")


def problem(status: int, code: str) -> HTTPException:
    return HTTPException(status_code=status, detail={"code": code})


def _locale(db: Session, user_id: str) -> str:
    prefs = db.get(NotificationPreference, user_id)
    return prefs.locale if prefs and prefs.locale in {"uk", "en", "de"} else "uk"


def find(db: Session, user_id: str, job_id: str, *, lock: bool = False) -> JobApplication | None:
    query = select(JobApplication).where(JobApplication.user_id == user_id, JobApplication.job_id == job_id)
    return db.execute(query.with_for_update() if lock else query).scalar_one_or_none()


def from_job(user_id: str, job: Job) -> JobApplication:
    return JobApplication(
        user_id=user_id,
        job_id=job.id,
        job_title=job.title,
        company=job.company,
        location=job.location,
        source=job.source,
        job_url=job.apply_url,
        status="saved",
        notice_attempts=0,
    )


# ---------------------------------------------------------------- the person's own list


def _job_status(job: Job | None, told_closed: bool, now: datetime) -> str | None:
    if told_closed:
        return "closed"
    if job is None:
        return None
    if job.status == "active":
        return "expired" if job.expires_at and aware(job.expires_at) < now else "active"
    return "closed" if job.status == "closed" else "expired"


def answers(db: Session, user_id: str, rows: list[JobApplication]) -> list[JobApplicationOut]:
    job_ids = [row.job_id for row in rows]
    jobs = {job.id: job for job in db.execute(select(Job).where(Job.id.in_(job_ids))).scalars()}
    told_closed = set(
        db.execute(
            select(JobReport.job_id).where(
                JobReport.reporter_id == user_id, JobReport.reason == "closed", JobReport.job_id.in_(job_ids)
            )
        ).scalars()
    )
    files = _with_file(db, rows)
    now = base.utcnow()
    output = []
    for row in rows:
        item = JobApplicationOut.model_validate(row)
        job = jobs.get(row.job_id)
        item.has_resume = row.id in files
        item.job_status = _job_status(job, row.job_id in told_closed, now)  # type: ignore[assignment]
        item.apply_kind = job.apply_kind if job else None  # type: ignore[assignment]
        output.append(item)
    return output


def _with_file(db: Session, rows: list[JobApplication]) -> set[str]:
    return set(
        db.execute(
            select(JobApplicationFile.application_id).where(
                JobApplicationFile.application_id.in_([row.id for row in rows])
            )
        ).scalars()
    )


def forget_candidate(db: Session, application: JobApplication) -> None:
    """File, letter, name, phone and contact address together."""
    db.query(JobApplicationFile).filter(JobApplicationFile.application_id == application.id).delete(
        synchronize_session=False
    )
    application.cover_letter = None
    application.candidate_name = None
    application.candidate_phone = None
    application.contact_email = None
    application.personal_data_deleted_at = base.utcnow()


def save_favorite(db: Session, favorite: JobFavorite) -> None:
    """The new app has one list only, so a favourite of version 2.4 is a saved vacancy there."""
    if find(db, favorite.user_id, favorite.job_id) is None:
        db.add(
            JobApplication(
                user_id=favorite.user_id,
                job_id=favorite.job_id,
                job_title=favorite.title,
                company=favorite.company,
                location=favorite.location,
                source=favorite.source,
                job_url=favorite.url,
                status="saved",
                notice_attempts=0,
            )
        )


def drop_favorite(db: Session, favorite: JobFavorite) -> None:
    """Only while nothing was done with it."""
    application = find(db, favorite.user_id, favorite.job_id)
    if application and application.status == "saved" and not (
        application.notes or application.cover_letter or application.next_action_at
    ):
        db.delete(application)


# ---------------------------------------------------------------- sending one inside Sweezy


@dataclass(frozen=True)
class Letter:
    """What the person sends, still unchecked."""

    resume: bytes
    filename: str
    name: str
    email: str
    phone: str
    text: str
    consent: str
    consent_version: str


def _file_name(value: str) -> str:
    name = re.sub(r"[\x00-\x1f\x7f\"\\]", "", value.replace("\\", "/").rpartition("/")[2]).strip()
    return name if name.lower().endswith(".pdf") and 4 < len(name) <= 120 else "Lebenslauf.pdf"


def send_inside(db: Session, user: User, job_id: str, letter: Letter) -> JobApplication:
    if not user.email_verified:
        raise problem(403, "EMAIL_NOT_VERIFIED")
    now = base.utcnow()
    job = db.get(Job, job_id)
    if job is None or job.status in {"pending", "rejected", "hidden"}:
        raise problem(404, "job_not_found")
    if job.status != "active" or (job.expires_at and aware(job.expires_at) < now):
        raise problem(409, "job_closed")
    if job.apply_kind != "in_app" or not job.employer_id:
        raise problem(409, "apply_outside")
    if job.country not in in_app_countries():
        raise problem(409, "apply_not_available")
    if job.employer_id == user.id:
        raise problem(409, "own_job")
    application = find(db, user.id, job_id, lock=True)
    if application and application.status in SENT:
        raise problem(409, "already_applied")
    if letter.consent.strip().lower() not in {"true", "1"}:
        raise problem(422, "consent_required")
    if len(letter.resume) > MAX_RESUME_BYTES:
        raise problem(413, "resume_too_large")
    if not letter.resume.startswith(b"%PDF-"):
        raise problem(415, "resume_not_pdf")
    name = " ".join(letter.name.split())
    phone = letter.phone.strip()
    email = valid_email(letter.email)
    digits = sum(char.isdigit() for char in phone)
    if not 2 <= len(name) <= 150 or email is None or (phone and (digits < 5 or not _PHONE_RE.fullmatch(phone))):
        raise problem(422, "invalid_contact")
    text = letter.text.replace("\x00", "").strip()
    if len(text) > MAX_LETTER:
        raise problem(422, "letter_too_long")
    if _GAP_RE.search(text):
        raise problem(422, "letter_has_gaps")
    if not allow(APPLICATIONS_PER_DAY, "job-apply", user.id):
        raise HTTPException(status_code=429, detail={"code": "apply_limit"})

    if application is None:
        application = from_job(user.id, job)
        db.add(application)
    application.status = "applied"
    application.channel = "in_app"
    application.applied_at = now
    application.cover_letter = text or None
    application.candidate_name, application.candidate_phone, application.contact_email = name, phone or None, email
    application.consent_at, application.consent_version = now, letter.consent_version.strip()[:20] or None
    application.employer_notes = None
    application.employer_notified_at = application.employer_opened_at = None
    application.notice_attempts, application.notice_failed_at = 0, None
    application.personal_data_deleted_at = None
    try:
        db.flush()
        db.query(JobApplicationFile).filter(JobApplicationFile.application_id == application.id).delete(
            synchronize_session=False
        )
        db.add(
            JobApplicationFile(
                application_id=application.id,
                user_id=user.id,
                filename=_file_name(letter.filename),
                size_bytes=len(letter.resume),
                sha256=hashlib.sha256(letter.resume).hexdigest(),
                content=letter.resume,
            )
        )
        locale = _locale(db, job.employer_id)
        title, body = {
            "uk": ("Нова заявка", "На вакансію «{}»"),
            "en": ("New application", 'For "{}"'),
            "de": ("Neue Bewerbung", "Für «{}»"),
        }[locale]
        enqueue_account_notification(
            db,
            event_key=f"job_application_new:{application.id}:{now.timestamp()}",
            recipient_id=job.employer_id,
            event_type="job_application_new",
            title=title,
            body=body.format(job.title),
            data={
                "target_type": "job_employer",
                "target_id": application.id,
                "job_id": job.id,
                "application_id": application.id,
            },
        )
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        application = find(db, user.id, job_id)
        if application and application.status in SENT:  # a second tap arrived at the same moment
            raise problem(409, "already_applied") from exc
        raise
    db.refresh(application)
    return application


# ---------------------------------------------------------------- the employer's side


def _employer_rows(user_id: str):
    return (
        select(JobApplication, User)
        .join(Job, Job.id == JobApplication.job_id)
        .join(User, User.id == JobApplication.user_id)
        .where(Job.employer_id == user_id, JobApplication.status.in_(EMPLOYER_SEES))
    )


def employer_answers(db: Session, rows: list[tuple[JobApplication, User]]) -> list[EmployerApplicationOut]:
    files = _with_file(db, [application for application, _ in rows])
    output = []
    for application, candidate in rows:
        # After a withdrawal the employer sees the status and nothing else.
        gone = application.status == "withdrawn"
        item = EmployerApplicationOut.model_validate(
            {
                **{key: value for key, value in application.__dict__.items() if not key.startswith("_")},
                "candidate_id": "" if gone else candidate.id,
                "candidate_email": ""
                if gone
                else (application.contact_email or "")
                if application.channel == "in_app"
                else candidate.email,
                "has_resume": application.id in files and not gone,
            }
        )
        if gone:
            item.cover_letter = item.candidate_name = item.candidate_phone = item.contact_email = None
        output.append(item)
    return output


def for_employer(db: Session, user_id: str) -> list[EmployerApplicationOut]:
    rows = db.execute(_employer_rows(user_id).order_by(JobApplication.updated_at.desc())).all()
    return employer_answers(db, [(application, candidate) for application, candidate in rows])


def one_for_employer(db: Session, user_id: str, application_id: str) -> tuple[JobApplication, User]:
    """Locked, so that an answer of the company cannot overwrite a withdrawal of the same moment."""
    query = _employer_rows(user_id).where(JobApplication.id == application_id)
    row = db.execute(query.with_for_update(of=JobApplication)).one_or_none()
    if row is None:
        raise HTTPException(status_code=404, detail="Application not found")
    return row[0], row[1]


def mark_opened(db: Session, application: JobApplication) -> None:
    if application.employer_opened_at is None and application.status != "withdrawn":
        # updated_at stays: opening is no change of the application.
        db.execute(
            update(JobApplication)
            .where(JobApplication.id == application.id)
            .values(employer_opened_at=base.utcnow(), updated_at=JobApplication.updated_at),
            execution_options={"synchronize_session": False},
        )
        db.commit()
        db.refresh(application)


def resume_for_employer(db: Session, user_id: str, application_id: str) -> JobApplicationFile:
    """404 whether there is no file, the person withdrew, or it is another company's application."""
    row = db.execute(
        select(JobApplicationFile, JobApplication)
        .join(JobApplication, JobApplication.id == JobApplicationFile.application_id)
        .join(Job, Job.id == JobApplication.job_id)
        .where(
            JobApplication.id == application_id,
            Job.employer_id == user_id,
            JobApplication.status.in_((*SENT, "rejected")),
        )
    ).one_or_none()
    if row is None:
        raise problem(404, "resume_not_found")
    mark_opened(db, row[1])
    return row[0]


STATUS_PUSH = {
    "uk": {
        "interview": ("Запрошення на співбесіду", "{} запрошує тебе на співбесіду."),
        "offer": ("Пропозиція роботи", "{} пропонує тобі роботу."),
        "rejected": ("Відповідь на заявку", "{} завершує розгляд твоєї заявки."),
        "company": ("Роботодавець", ""),
    },
    "en": {
        "interview": ("Invitation to an interview", "{} invites you to an interview."),
        "offer": ("Job offer", "{} offers you the job."),
        "rejected": ("Reply to your application", "{} has closed your application."),
        "company": ("The employer", ""),
    },
    "de": {
        "interview": ("Einladung zum Gespräch", "{} lädt dich zum Gespräch ein."),
        "offer": ("Jobangebot", "{} bietet dir die Stelle an."),
        "rejected": ("Antwort auf deine Bewerbung", "{} hat deine Bewerbung abgeschlossen."),
        "company": ("Die Firma", ""),
    },
}


def status_push(db: Session, application: JobApplication) -> tuple[str, str]:
    texts = STATUS_PUSH[_locale(db, application.user_id)]
    title, body = texts[application.status]
    return title, body.format(application.company or texts["company"][0])


# ---------------------------------------------------------------- telling the employer


def _notice_due(application: JobApplication, now: datetime) -> bool:
    if application.notice_failed_at is None:
        return True
    pause = min(timedelta(minutes=5) * 2 ** max(0, application.notice_attempts - 1), timedelta(hours=12))
    return aware(application.notice_failed_at) + pause <= now


def send_notices(db: Session, job_id: str | None = None) -> int:
    """One e-mail per vacancy and hour, to the verified address of the employer's account. The free
    contact address of the company profile is not used: nobody has confirmed it."""
    now = base.utcnow()
    conditions = [
        JobApplication.channel == "in_app",
        JobApplication.status == "applied",
        JobApplication.employer_notified_at.is_(None),
        JobApplication.notice_attempts < NOTICE_ATTEMPTS,
    ]
    if job_id:
        conditions.append(JobApplication.job_id == job_id)
    waiting: dict[str, list[JobApplication]] = {}
    for application in db.execute(select(JobApplication).where(*conditions).limit(500)).scalars():
        if _notice_due(application, now):
            waiting.setdefault(application.job_id, []).append(application)
    sent = 0
    for wanted, applications in waiting.items():
        last = db.scalar(
            select(func.max(JobApplication.employer_notified_at)).where(JobApplication.job_id == wanted)
        )
        if last and aware(last) > now - NOTICE_PAUSE:
            continue
        job = db.get(Job, wanted)
        employer = db.get(User, job.employer_id) if job and job.employer_id else None
        # Counted before the request: a crash or a second process cannot send it again and again.
        claimed = [
            application.id
            for application in applications
            if db.execute(
                update(JobApplication)
                .where(
                    JobApplication.id == application.id,
                    JobApplication.notice_attempts == application.notice_attempts,
                    JobApplication.employer_notified_at.is_(None),
                )
                .values(
                    notice_attempts=JobApplication.notice_attempts + 1,
                    notice_failed_at=now,
                    updated_at=JobApplication.updated_at,
                ),
                execution_options={"synchronize_session": False},
            ).rowcount
        ]
        db.commit()
        if not claimed or job is None or employer is None or not employer.is_active or not employer.email_verified:
            continue
        try:
            accepted = send_new_application_email(employer.email, job.title, _locale(db, employer.id))
        except EmailDeliveryError:
            accepted = False
        if accepted:
            db.execute(
                update(JobApplication)
                .where(JobApplication.id.in_(claimed))
                .values(employer_notified_at=now, notice_failed_at=None, updated_at=JobApplication.updated_at),
                execution_options={"synchronize_session": False},
            )
            db.commit()
            sent += 1
    db.expire_all()
    return sent


def open_notices(db: Session) -> list[EmployerNoticeOut]:
    """For the admin: applications whose employer could not be told by e-mail so far."""
    rows = db.execute(
        select(JobApplication)
        .where(
            JobApplication.channel == "in_app",
            JobApplication.status == "applied",
            JobApplication.employer_notified_at.is_(None),
            JobApplication.employer_opened_at.is_(None),
            JobApplication.notice_attempts > 0,
        )
        .order_by(JobApplication.applied_at)
        .limit(200)
    ).scalars()
    return [
        EmployerNoticeOut(
            application_id=row.id,
            job_id=row.job_id,
            job_title=row.job_title,
            company=row.company,
            applied_at=row.applied_at,
            attempts=row.notice_attempts,
            last_attempt_at=row.notice_failed_at,
        )
        for row in rows
    ]


# ---------------------------------------------------------------- clean-up


def clean_up(db: Session) -> int:
    """Delete what is no longer needed, even if the sync of vacancies is switched off."""
    now = base.utcnow()
    employer = exists().where(Job.id == JobApplication.job_id, Job.employer_id.is_not(None))
    rows = (
        db.execute(
            select(JobApplication).where(
                JobApplication.channel == "in_app",
                JobApplication.personal_data_deleted_at.is_(None),
                or_(
                    JobApplication.status == "withdrawn",
                    and_(JobApplication.status == "rejected", JobApplication.updated_at < now - KEEP_REJECTED),
                    JobApplication.applied_at < now - KEEP_APPLICATION,
                    ~employer,
                ),
            )
        )
        .scalars()
        .all()
    )
    for application in rows:
        forget_candidate(db, application)
    db.commit()
    if rows:
        log.info("job_application_data_deleted", count=len(rows))
    return len(rows)


def tick(db: Session) -> None:
    clean_up(db)
    send_notices(db)
