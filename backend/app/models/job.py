from __future__ import annotations

from datetime import date, datetime
from typing import Any
from uuid import uuid4

from sqlalchemy import (
    JSON,
    Boolean,
    Date,
    DateTime,
    Float,
    ForeignKey,
    Index,
    Integer,
    LargeBinary,
    SmallInteger,
    String,
    Text,
    UniqueConstraint,
    false,
    func,
)
from sqlalchemy.orm import Mapped, mapped_column

from ..core.database import Base


class Job(Base):
    __tablename__ = "jobs"
    __table_args__ = (
        UniqueConstraint("source", "source_job_id", name="uq_jobs_source_external"),
        Index("ix_jobs_search", "status", "canton", "employment_type", "posted_at"),
        Index("ix_jobs_freshness", "status", "last_seen_at"),
        Index("ix_jobs_country_status_posted", "country", "status", "posted_at"),
    )

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    source: Mapped[str] = mapped_column(String(40), nullable=False, index=True)
    source_job_id: Mapped[str] = mapped_column(String(255), nullable=False)
    dedupe_key: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    canonical_url: Mapped[str] = mapped_column(String(1200), nullable=False)
    apply_url: Mapped[str] = mapped_column(String(1200), nullable=False)
    title: Mapped[str] = mapped_column(String(300), nullable=False, index=True)
    company: Mapped[str | None] = mapped_column(String(250), nullable=True, index=True)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    snippet: Mapped[str | None] = mapped_column(String(1200), nullable=True)
    location: Mapped[str | None] = mapped_column(String(300), nullable=True)
    canton: Mapped[str | None] = mapped_column(String(10), nullable=True, index=True)
    country: Mapped[str] = mapped_column(String(2), default="CH", nullable=False)
    latitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    longitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    employment_type: Mapped[str | None] = mapped_column(String(60), nullable=True, index=True)
    workplace_type: Mapped[str | None] = mapped_column(String(30), nullable=True, index=True)
    workload_min: Mapped[int | None] = mapped_column(Integer, nullable=True)
    workload_max: Mapped[int | None] = mapped_column(Integer, nullable=True)
    salary_text: Mapped[str | None] = mapped_column(String(180), nullable=True)
    salary_min: Mapped[int | None] = mapped_column(Integer, nullable=True)
    salary_max: Mapped[int | None] = mapped_column(Integer, nullable=True)
    salary_currency: Mapped[str] = mapped_column(String(3), default="CHF", nullable=False)
    salary_period: Mapped[str | None] = mapped_column(String(20), nullable=True)
    languages: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    skills: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    permit_requirements: Mapped[list[str]] = mapped_column(JSON, default=list, nullable=False)
    translations: Mapped[dict[str, str]] = mapped_column(JSON, default=dict, nullable=False)
    experience_level: Mapped[str | None] = mapped_column(String(30), nullable=True)
    no_experience_required: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    degree_required: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    recognition_required: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    # Read out of the text by services/job_sources/text.py, see DERIVED_VERSION there.
    occupation: Mapped[str | None] = mapped_column(String(24), nullable=True, index=True)
    german_level: Mapped[str | None] = mapped_column(String(4), nullable=True)
    german_level_stated: Mapped[bool] = mapped_column(Boolean, default=False, server_default=false(), nullable=False)
    requirement_codes: Mapped[list[dict[str, Any]] | None] = mapped_column(JSON, nullable=True)
    apply_kind: Mapped[str] = mapped_column(String(10), default="website", server_default="website", nullable=False)
    apply_email: Mapped[str | None] = mapped_column(String(254), nullable=True)
    apply_documents: Mapped[dict[str, Any] | None] = mapped_column(JSON, nullable=True)
    derived_version: Mapped[int] = mapped_column(SmallInteger, default=0, server_default="0", nullable=False)
    employer_id: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"), nullable=True, index=True)
    status: Mapped[str] = mapped_column(String(20), default="active", nullable=False, index=True)
    is_verified: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False, index=True)
    is_promoted: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False, index=True)
    moderation_notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    source_updated_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    posted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True, index=True)
    first_seen_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    last_seen_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )


class JobProviderState(Base):
    __tablename__ = "job_provider_states"

    provider: Mapped[str] = mapped_column(String(60), primary_key=True)
    configured: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    status: Mapped[str] = mapped_column(String(20), default="disabled", nullable=False)
    last_started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_success_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_error_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    last_error: Mapped[str | None] = mapped_column(String(500), nullable=True)
    last_item_count: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    consecutive_failures: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )


class JobSourceBudget(Base):
    """Requests used today and the next word to ask, one row per source and scope: every Jooble
    country has its own key, Adzuna counts the requests of the account and the words per country."""

    __tablename__ = "job_source_budgets"

    source: Mapped[str] = mapped_column(String(20), primary_key=True)
    scope: Mapped[str] = mapped_column(String(20), primary_key=True)
    day: Mapped[date | None] = mapped_column(Date, nullable=True)
    used: Mapped[int] = mapped_column(Integer, default=0, server_default="0", nullable=False)
    cursor: Mapped[int] = mapped_column(Integer, default=0, server_default="0", nullable=False)
    round_started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # Every word has been asked at least once since this moment.
    covered_since: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class JobLiveSearch(Base):
    """When a search was last put to Adzuna, so that the same one is not asked again for hours."""

    __tablename__ = "job_live_searches"

    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    fetched_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False, index=True)


class JobFavorite(Base):
    __tablename__ = "job_favorites"
    __table_args__ = (UniqueConstraint("user_id", "job_id", name="uq_job_favorite_user_job"),)
    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    job_id: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    source: Mapped[str] = mapped_column(String(40), nullable=False)
    title: Mapped[str] = mapped_column(String(300), nullable=False)
    company: Mapped[str | None] = mapped_column(String(250), nullable=True)
    location: Mapped[str | None] = mapped_column(String(300), nullable=True)
    canton: Mapped[str | None] = mapped_column(String(10), nullable=True)
    country: Mapped[str] = mapped_column(String(2), default="CH", nullable=False, index=True)
    url: Mapped[str] = mapped_column(String(1200), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)


class JobApplication(Base):
    __tablename__ = "job_applications"
    __table_args__ = (UniqueConstraint("user_id", "job_id", name="uq_job_application_user_job"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    job_id: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    job_title: Mapped[str] = mapped_column(String(300), nullable=False)
    company: Mapped[str | None] = mapped_column(String(250), nullable=True)
    location: Mapped[str | None] = mapped_column(String(300), nullable=True)
    source: Mapped[str] = mapped_column(String(40), nullable=False)
    job_url: Mapped[str] = mapped_column(String(1200), nullable=False)
    status: Mapped[str] = mapped_column(String(20), default="saved", nullable=False, index=True)
    notes: Mapped[str | None] = mapped_column(String(2000), nullable=True)
    # The employer's own note on this application; never mixed with the candidate's private notes.
    employer_notes: Mapped[str | None] = mapped_column(String(2000), nullable=True)
    cover_letter: Mapped[str | None] = mapped_column(Text, nullable=True)
    applied_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # in_app, email, form, website, other. The fields below it are filled for in_app only.
    channel: Mapped[str | None] = mapped_column(String(10), nullable=True)
    candidate_name: Mapped[str | None] = mapped_column(String(150), nullable=True)
    candidate_phone: Mapped[str | None] = mapped_column(String(40), nullable=True)
    contact_email: Mapped[str | None] = mapped_column(String(254), nullable=True)
    consent_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    consent_version: Mapped[str | None] = mapped_column(String(20), nullable=True)
    # The mail service took the message / the employer opened the application or the file.
    employer_notified_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    employer_opened_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    notice_attempts: Mapped[int] = mapped_column(SmallInteger, default=0, server_default="0", nullable=False)
    notice_failed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    personal_data_deleted_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    next_action_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )


class JobApplicationFile(Base):
    """The CV of an application sent inside Sweezy. In the database, because the media storage may
    fall back to a disk that is wiped with every deploy."""

    __tablename__ = "job_application_files"

    application_id: Mapped[str] = mapped_column(
        ForeignKey("job_applications.id", ondelete="CASCADE"), primary_key=True
    )
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    filename: Mapped[str] = mapped_column(String(120), nullable=False)
    size_bytes: Mapped[int] = mapped_column(Integer, nullable=False)
    sha256: Mapped[str] = mapped_column(String(64), nullable=False)
    content: Mapped[bytes] = mapped_column(LargeBinary, nullable=False, deferred=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False, index=True
    )


class JobAlert(Base):
    __tablename__ = "job_alerts"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(100), nullable=False)
    keywords: Mapped[str] = mapped_column(String(300), nullable=False)
    canton: Mapped[str | None] = mapped_column(String(10), nullable=True)
    country: Mapped[str] = mapped_column(String(2), default="CH", nullable=False, index=True)
    employment_type: Mapped[str | None] = mapped_column(String(60), nullable=True)
    workplace_type: Mapped[str | None] = mapped_column(String(30), nullable=True)
    min_salary: Mapped[int | None] = mapped_column(Integer, nullable=True)
    enabled: Mapped[bool] = mapped_column(Boolean, default=True, nullable=False)
    last_notified_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )


class JobReport(Base):
    __tablename__ = "job_reports"
    __table_args__ = (UniqueConstraint("job_id", "reporter_id", name="uq_job_report_job_user"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    job_id: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    reporter_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    reason: Mapped[str] = mapped_column(String(40), nullable=False)
    details: Mapped[str | None] = mapped_column(String(500), nullable=True)
    status: Mapped[str] = mapped_column(String(20), default="open", nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)


class JobEmployerProfile(Base):
    __tablename__ = "job_employer_profiles"

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    company_name: Mapped[str] = mapped_column(String(250), nullable=False)
    website: Mapped[str | None] = mapped_column(String(500), nullable=True)
    canton: Mapped[str] = mapped_column(String(10), nullable=False)
    country: Mapped[str] = mapped_column(String(2), default="CH", nullable=False, index=True)
    contact_name: Mapped[str] = mapped_column(String(150), nullable=False)
    contact_email: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str | None] = mapped_column(String(2000), nullable=True)
    is_verified: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False
    )


class JobSearchEvent(Base):
    __tablename__ = "job_search_events"
    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=lambda: str(uuid4()))
    keyword: Mapped[str] = mapped_column(String(300), nullable=False)
    canton: Mapped[str | None] = mapped_column(String(10), nullable=True)
    country: Mapped[str] = mapped_column(String(2), default="CH", nullable=False, index=True)
    result_count: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)
