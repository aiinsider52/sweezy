"""Adzuna's search API (https://developer.adzuna.com/activedocs), for ch, de and at.

Off until the owner has the written answers of Adzuna: ADZUNA_ENABLED=1 and both keys are needed.
Its vacancies are only shown to an app that carries the Adzuna label (client >= 2).
"""
from __future__ import annotations

import json
import os
from typing import Any

import httpx
from sqlalchemy.orm import Session

from .base import (
    COUNTRIES,
    Fetched,
    NormalizedJob,
    csv_env,
    error_text,
    int_env,
    next_words,
    read_limited,
    source_id,
    spend_budget,
    switched_on,
    take_request,
    web_url,
    whole,
    words_done,
)
from .text import html_to_text, one_line, parse_date, region_code
from .words import occupations

EVERY_HOURS = 6
WORDS_PER_RUN = 8
PAGES = 2
SCOPE = "account"


def enabled() -> bool:
    return bool(switched_on("ADZUNA_ENABLED") and os.getenv("ADZUNA_APP_ID") and os.getenv("ADZUNA_APP_KEY"))


def daily_cap() -> int:
    return int_env("ADZUNA_DAILY_REQUESTS", 100)


def countries() -> list[str]:
    wanted = [code.upper() for code in csv_env("JOBS_COUNTRIES")] or list(COUNTRIES)
    return [code for code in wanted if code in COUNTRIES] if enabled() else []


def live_cap() -> int:
    """What a search by a person may use: the regular sync keeps its share of the day."""
    return max(0, daily_cap() - len(countries()) * PAGES * 24 // EVERY_HOURS)


def request(country: str, page: int, **search: str) -> tuple[str, dict[str, str]]:
    return f"https://api.adzuna.com/v1/api/jobs/{country.lower()}/search/{page}", {
        "app_id": os.getenv("ADZUNA_APP_ID", "").strip(),
        "app_key": os.getenv("ADZUNA_APP_KEY", "").strip(),
        "results_per_page": "50",
        "sort_by": "date",
        "content-type": "application/json",
        **search,
    }


def parse(payload: Any, country: str) -> list[NormalizedJob]:
    output = []
    for row in payload.get("results") or []:
        title, url = one_line(row.get("title"), 300), web_url(row.get("redirect_url"))
        if not title or not url:
            continue
        place = row.get("location") or {}
        area = [str(part) for part in place.get("area") or []][1:]
        company = one_line((row.get("company") or {}).get("display_name"), 250)
        real_salary = str(row.get("salary_is_predicted") or "0") == "0"
        low, high = (whole(row.get("salary_min")), whole(row.get("salary_max"))) if real_salary else (None, None)
        kinds = [str(row.get(key) or "").replace("_", "-") for key in ("contract_time", "contract_type")]
        output.append(
            NormalizedJob(
                source="adzuna",
                source_job_id=source_id(row.get("id"), url, title, company),
                title=title,
                company=company,
                apply_url=url,
                description=html_to_text(row.get("description")),
                location=one_line(place.get("display_name"), 300),
                country=country,
                canton=region_code(country, ", ".join(area)),
                latitude=row.get("latitude") if isinstance(row.get("latitude"), float) else None,
                longitude=row.get("longitude") if isinstance(row.get("longitude"), float) else None,
                employment_type=", ".join(kind for kind in kinds if kind)[:60] or None,
                salary_min=low,
                salary_max=high,
                salary_currency="CHF" if country == "CH" else "EUR",
                salary_period="year" if low or high else None,
                posted_at=parse_date(row.get("created")),
            )
        )
    return output


async def read(client: httpx.AsyncClient, db: Session, country: str) -> Fetched:
    """Two pages for the next eight words of this country. The budget belongs to the account."""
    words = [item.query for item in occupations()]
    group = next_words(db, "adzuna", country, words, WORDS_PER_RUN)
    result = Fetched()
    for page in range(1, PAGES + 1):
        if not take_request(db, "adzuna", SCOPE, daily_cap()):
            return result
        result.asked += 1
        url, params = request(country, page, what_or=" ".join(group), max_days_old="14")
        try:
            result.rows += parse(json.loads(await read_limited(client, "GET", url, params=params)), country)
        except (httpx.HTTPError, ValueError, AttributeError) as exc:
            result.problem = error_text(exc)
            if isinstance(exc, httpx.HTTPStatusError) and exc.response.status_code == 429:
                spend_budget(db, "adzuna", SCOPE, daily_cap())
            return result
    words_done(db, "adzuna", country, len(words), len(group))
    return result


def live(country: str, occupation: str | None, place: str | None) -> list[NormalizedJob]:
    """One search for a known profession and a known place. The caller has checked the budget."""
    search = {"max_days_old": "30"}
    if occupation:
        search["what_or"] = next(item.query for item in occupations() if item.id == occupation)
    if place:
        search["where"] = place
    url, params = request(country, 1, **search)
    with httpx.Client(timeout=httpx.Timeout(4)) as client:
        response = client.get(url, params=params)
        response.raise_for_status()
        return parse(response.json(), country)
