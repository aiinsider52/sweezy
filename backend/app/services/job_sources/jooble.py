"""Jooble's REST API: one key and one host per country, 100 requests a day per key.

https://help.jooble.org/en/support/solutions/articles/60001448238-rest-api-documentation
"""
from __future__ import annotations

import json
import os
from dataclasses import dataclass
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
    parse_salary,
    read_limited,
    salary_currency,
    source_id,
    spend_budget,
    switched_on,
    take_request,
    web_url,
    words_done,
)
from .text import country_of, html_to_text, one_line, parse_date
from .words import occupations

EVERY_HOURS = 6
RUNS_PER_DAY = 24 // EVERY_HOURS
_LOCATIONS = {"CH": "Switzerland", "DE": "Germany", "AT": "Austria"}


@dataclass(frozen=True)
class Scope:
    country: str
    key: str
    host: str
    daily: int
    # Asked with the key of another country: only places that surely lie in this one are kept.
    borrowed: bool = False


def scopes() -> list[Scope]:
    """The countries that can be asked. A country without a key is left out quietly."""
    wanted = [code.upper() for code in csv_env("JOBS_COUNTRIES")] or list(COUNTRIES)
    daily = max(RUNS_PER_DAY, int_env("JOOBLE_DAILY_REQUESTS", 96))
    keys = {code: (os.getenv(f"JOOBLE_API_KEY_{code}") or "").strip() for code in COUNTRIES}
    keys["DE"] = keys["DE"] or (os.getenv("JOOBLE_API_KEY") or "").strip()
    # On unless switched off: one key served all three countries before there was one per country,
    # and without this a deploy with the old settings would lose Switzerland and Austria.
    shared = keys["DE"] if switched_on("JOOBLE_SHARED_KEY", default="1") else ""
    borrowers = [code for code in wanted if code in COUNTRIES and shared and not keys[code]]
    output = []
    for code in wanted:
        if code not in COUNTRIES:
            continue
        borrowed = code in borrowers
        key = shared if borrowed else keys[code]
        if key:
            uses_shared = borrowed or (code == "DE" and bool(borrowers))
            output.append(
                Scope(
                    country=code,
                    key=key,
                    host=f"{'de' if borrowed else code.lower()}.jooble.org",
                    daily=daily // (len(borrowers) + ("DE" in wanted)) if uses_shared else daily,
                    borrowed=borrowed,
                )
            )
    return output


def parse(payload: Any, scope: Scope) -> list[NormalizedJob]:
    output = []
    for row in payload.get("jobs") or []:
        title, url = one_line(row.get("title"), 300), web_url(row.get("link"))
        location = one_line(row.get("location"), 300)
        named = country_of(location)
        # The country comes from the place in the answer, never from the question.
        country = named or (None if scope.borrowed else scope.country)
        if not title or not url or not country or (scope.borrowed and country != scope.country):
            continue
        company = one_line(row.get("company"), 250)
        pay = one_line(row.get("salary"), 180)
        low, high, period = parse_salary(pay)
        updated = parse_date(row.get("updated"))
        output.append(
            NormalizedJob(
                source="jooble",
                source_job_id=source_id(row.get("id"), url, title, company),
                title=title,
                company=company,
                apply_url=url,
                description=html_to_text(row.get("snippet")),
                location=location,
                country=country,
                employment_type=one_line(row.get("type"), 60),
                salary_text=pay,
                salary_min=low,
                salary_max=high,
                salary_currency=salary_currency(pay, "CHF" if country == "CH" else "EUR"),
                salary_period=period,
                posted_at=updated,
                source_updated_at=updated,
            )
        )
    return output


async def read(client: httpx.AsyncClient, db: Session, scope: Scope) -> Fetched:
    """The next words of the list, page 1 only: it holds the newest vacancies."""
    words = [item.query for item in occupations()]
    result = Fetched()
    failures = 0
    for word in next_words(db, "jooble", scope.country, words, scope.daily // RUNS_PER_DAY):
        if not take_request(db, "jooble", scope.country, scope.daily):
            break  # used up is not an error
        result.asked += 1
        try:
            body = await read_limited(
                client,
                "POST",
                f"https://{scope.host}/api/{scope.key}",
                json={
                    "keywords": word,
                    "location": _LOCATIONS[scope.country],
                    "page": "1",
                    "ResultOnPage": "50",
                    "SearchMode": "0",
                    "companysearch": "false",
                },
            )
            result.rows += parse(json.loads(body), scope)
        except (httpx.HTTPError, ValueError, AttributeError) as exc:
            # What already came in is kept. A refused key or a dead service is not asked again.
            result.problem = error_text(exc)
            failures += 1
            status = exc.response.status_code if isinstance(exc, httpx.HTTPStatusError) else 0
            if status == 429:
                spend_budget(db, "jooble", scope.country, scope.daily)
            if status in {401, 403, 429} or failures >= 3:
                break
            continue
        failures = 0
        words_done(db, "jooble", scope.country, len(words), 1)
    return result
