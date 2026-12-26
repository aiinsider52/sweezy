"""What every source of vacancies shares: the row format, safe requests, budgets."""
from __future__ import annotations

import hashlib
import os
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any
from urllib.parse import parse_qsl, quote, urlencode, urlsplit, urlunsplit

import httpx
from sqlalchemy import or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ...models.job import JobSourceBudget

BOARD_PROVIDERS = ("personio", "recruitee", "greenhouse", "lever")
SAMPLED_PROVIDERS = ("adzuna", "jooble")
PROVIDERS = ("jooble", "adzuna", *BOARD_PROVIDERS)
COUNTRIES = ("CH", "DE", "AT")
MAX_ANSWER_BYTES = 15_000_000
_TRACKING_PARAMS = {"utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "gh_src"}
_URL_PATH_RE = re.compile(r"(https?://[^/\s'\"]+)/[^\s'\"]*")
_SECRETS = (
    "JOOBLE_API_KEY",
    "JOOBLE_API_KEY_CH",
    "JOOBLE_API_KEY_DE",
    "JOOBLE_API_KEY_AT",
    "ADZUNA_APP_KEY",
    "ADZUNA_APP_ID",
)


@dataclass
class NormalizedJob:
    source: str
    source_job_id: str
    title: str
    apply_url: str
    company: str | None = None
    description: str | None = None
    location: str | None = None
    canton: str | None = None
    country: str = "CH"
    latitude: float | None = None
    longitude: float | None = None
    employment_type: str | None = None
    workplace_type: str | None = None
    salary_text: str | None = None
    salary_min: int | None = None
    salary_max: int | None = None
    salary_currency: str | None = None
    salary_period: str | None = None
    posted_at: datetime | None = None
    source_updated_at: datetime | None = None
    apply_documents: dict[str, Any] | None = None


@dataclass
class Fetched:
    """Rows of a source with a request budget. problem: why it stopped early, without the key."""

    rows: list[NormalizedJob] = field(default_factory=list)
    asked: int = 0
    problem: str | None = None


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def aware(value: datetime) -> datetime:
    """In UTC. SQLite forgets the time zone, PostgreSQL answers in the zone of its session."""
    return value.astimezone(timezone.utc) if value.tzinfo else value.replace(tzinfo=timezone.utc)


def rank(source: str) -> int:
    """Which copy of the same vacancy wins: Sweezy, the employer's own board, Adzuna, Jooble."""
    provider = source.partition(":")[0]
    return {"jooble": 0, "adzuna": 1, "sweezy": 3}.get(provider, 2)


# ---------------------------------------------------------------- settings


def switched_on(name: str, default: str = "0") -> bool:
    return (os.getenv(name) or default).strip().lower() in {"1", "true", "yes", "on"}


def in_app_countries() -> list[str]:
    """Where an application can be sent inside Sweezy. Nowhere until the owner says so: for
    Switzerland the labour office has to answer first whether that needs a permit (AVG)."""
    return [code for value in csv_env("JOB_IN_APP_APPLY_COUNTRIES") if (code := value.upper()) in COUNTRIES]


def csv_env(name: str) -> list[str]:
    return [value.strip() for value in (os.getenv(name) or "").split(",") if value.strip()]


def int_env(name: str, default: int) -> int:
    try:
        return max(0, int(os.getenv(name) or default))
    except ValueError:
        return default


def hide_keys(text: str) -> str:
    """Replace the keys of the providers that are set today."""
    secrets = [os.getenv(name) or "" for name in _SECRETS]
    secrets += [item.partition(":")[2] for item in csv_env("RECRUITEE_TOKENS")]
    for secret in secrets:
        if len(secret.strip()) >= 4:
            text = text.replace(secret.strip(), "***")
    return text


def without_secrets(text: str) -> str:
    """Cut every address down to its host: Jooble's key is part of the path, Adzuna's of the query."""
    return hide_keys(_URL_PATH_RE.sub(r"\1/...", text))


def error_text(exc: Exception) -> str:
    """Text for logs, the database and the admin."""
    if isinstance(exc, httpx.HTTPStatusError):
        code = exc.response.status_code
        hint = ", request limit reached" if code == 429 else ""
        return f"HTTP {code} from {exc.request.url.host}{hint}"
    return without_secrets(str(exc) or type(exc).__name__)


# ---------------------------------------------------------------- requests


async def read_limited(client: httpx.AsyncClient, method: str, url: str, **options: Any) -> bytes:
    """The body of a good answer. A huge one is refused instead of filling the memory."""
    async with client.stream(method, url, **options) as response:
        response.raise_for_status()
        body = bytearray()
        async for chunk in response.aiter_bytes():
            body += chunk
            if len(body) > MAX_ANSWER_BYTES:
                raise ValueError(f"Answer of {response.request.url.host} is too large")
    return bytes(body)


def web_url(value: Any) -> str | None:
    """Only http and https, and short enough for the column."""
    url = str(value or "").strip().replace("\x00", "")
    try:
        parts = urlsplit(url)
    except ValueError:
        return None
    if parts.scheme.lower() not in {"http", "https"} or not parts.hostname or len(url) > 1200:
        return None
    return quote(url, safe="%/:=&?~#+!$,;'@()*[]")[:1200]


def canonical_url(value: str) -> str:
    try:
        parts = urlsplit(value)
        query = [
            (key, item)
            for key, item in parse_qsl(parts.query, keep_blank_values=True)
            if key.lower() not in _TRACKING_PARAMS
        ]
    except ValueError:
        return value[:1200]
    return urlunsplit((parts.scheme.lower(), parts.netloc.lower(), parts.path.rstrip("/"), urlencode(query), ""))[:1200]


def job_fingerprint(title: str, company: str | None, location: str | None) -> str:
    normalized = "|".join(" ".join((value or "").casefold().split()) for value in (title, company, location))
    return hashlib.sha256(normalized.encode("utf-8")).hexdigest()


def source_id(raw_id: Any, url: str, title: str, company: str | None) -> str:
    if raw_id not in (None, ""):
        return str(raw_id).replace("\x00", "")[:255]
    return hashlib.sha256(f"{url}|{title}|{company or ''}".encode()).hexdigest()[:48]


# ---------------------------------------------------------------- salary


def whole(value: Any) -> int | None:
    try:
        number = round(float(str(value).replace(" ", "")))
    except (TypeError, ValueError, OverflowError):
        return None
    return number if 0 < number < 10_000_000 else None


def salary_period(value: Any) -> str | None:
    text = str(value or "").lower()
    for period, words in (
        ("hour", ("hour", "stunde", "/h")),
        ("month", ("month", "monat")),
        ("year", ("year", "jahr", "annum", "annual")),
    ):
        if any(word in text for word in words):
            return period
    return None


def parse_salary(value: str | None) -> tuple[int | None, int | None, str | None]:
    compact = re.sub(r"(?<=\d)[’'., \u00a0](?=\d{3}(?!\d))", "", value or "")
    numbers = [int(number) for number in re.findall(r"(?<![\d.,])\d{2,7}(?!\d)", compact)]
    if not numbers:
        return None, None, None
    return min(numbers), max(numbers), salary_period(compact)


def salary_currency(value: str | None, default: str = "CHF") -> str:
    text = (value or "").upper()
    for currency, signs in (("EUR", ("EUR", "€")), ("USD", ("USD", "$")), ("GBP", ("GBP", "£")), ("CHF", ("CHF",))):
        if any(sign in text for sign in signs):
            return currency
    return default


# ---------------------------------------------------------------- budget


def _budget(db: Session, source: str, scope: str) -> JobSourceBudget:
    row = db.get(JobSourceBudget, (source, scope), populate_existing=True)
    if row is None:
        db.add(JobSourceBudget(source=source, scope=scope, used=0, cursor=0))
        try:
            db.commit()
        except IntegrityError:  # another process was faster
            db.rollback()
        row = db.get(JobSourceBudget, (source, scope), populate_existing=True)
        assert row is not None
    return row


def take_request(db: Session, source: str, scope: str, cap: int) -> bool:
    """Count one request of today (UTC) if there is one left. Stored before the request goes out, so
    neither a restart nor a second process can spend the limit twice."""
    _budget(db, source, scope)
    today = utcnow().date()
    row = (JobSourceBudget.source == source, JobSourceBudget.scope == scope)
    db.execute(
        update(JobSourceBudget)
        .where(*row, or_(JobSourceBudget.day.is_(None), JobSourceBudget.day != today))
        .values(day=today, used=0),
        execution_options={"synchronize_session": False},
    )
    taken = db.execute(
        update(JobSourceBudget).where(*row, JobSourceBudget.used < cap).values(used=JobSourceBudget.used + 1),
        execution_options={"synchronize_session": False},
    )
    db.commit()
    return taken.rowcount == 1


def spend_budget(db: Session, source: str, scope: str, cap: int) -> None:
    """The provider said "too many": nothing more today for this key."""
    row = _budget(db, source, scope)
    row.day, row.used = utcnow().date(), max(cap, row.used)
    db.commit()


def used_today(db: Session, source: str) -> int:
    today = utcnow().date()
    return sum(
        db.execute(
            select(JobSourceBudget.used).where(JobSourceBudget.source == source, JobSourceBudget.day == today)
        ).scalars()
    )


def next_words(db: Session, source: str, scope: str, words: list[str], count: int) -> list[str]:
    cursor = _budget(db, source, scope).cursor % len(words)
    return [words[(cursor + offset) % len(words)] for offset in range(min(count, len(words)))]


def words_done(db: Session, source: str, scope: str, total: int, count: int) -> None:
    """Move on. After the last word a round is complete, and only then can a missing vacancy mean
    something: covered_since tells since when every word has been asked."""
    row = _budget(db, source, scope)
    now = utcnow()
    row.round_started_at = row.round_started_at or now
    if row.cursor + count >= total:
        row.covered_since = row.round_started_at
        row.round_started_at = now
    row.cursor = (row.cursor + count) % total
    db.commit()
