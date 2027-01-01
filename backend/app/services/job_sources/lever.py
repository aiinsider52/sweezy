"""Public postings API of Lever (https://github.com/lever/postings-api)"""
from __future__ import annotations

import json
from typing import Any

import httpx

from .base import COUNTRIES, NormalizedJob, read_limited, salary_period, source_id, web_url, whole
from .board import Board
from .text import country_of, html_to_text, one_line, parse_date

PAGE = 100
MAX_PAGES = 20


def _description(row: dict[str, Any]) -> str | None:
    parts = [html_to_text(row.get("description") or row.get("descriptionPlain"))]
    for block in row.get("lists") or []:
        content = html_to_text(block.get("content"))
        parts.append(f"{one_line(block.get('text'), 200) or ''}\n{content}".strip() if content else None)
    parts.append(html_to_text(row.get("additional") or row.get("additionalPlain")))
    return "\n\n".join(part for part in parts if part)[:30_000] or None


def parse(payload: Any, board: Board) -> list[NormalizedJob]:
    output = []
    for row in payload:
        categories = row.get("categories") or {}
        title, url = one_line(row.get("text"), 300), web_url(row.get("hostedUrl") or row.get("applyUrl"))
        location = one_line(categories.get("location"), 300)
        named = str(row.get("country") or "").upper()
        country = (named if named in COUNTRIES else None) if named else country_of(location) or board.country
        if not title or not url or not country:
            continue
        salary = row.get("salaryRange") or {}
        low, high = whole(salary.get("min")), whole(salary.get("max"))
        output.append(
            NormalizedJob(
                source=board.source,
                source_job_id=source_id(row.get("id"), url, title, board.company),
                title=title,
                company=board.company,
                apply_url=url,
                description=_description(row),
                location=location,
                country=country,
                employment_type=one_line(categories.get("commitment"), 60),
                workplace_type={"on-site": "on_site", "onsite": "on_site", "remote": "remote", "hybrid": "hybrid"}.get(
                    str(row.get("workplaceType") or "").lower()
                ),
                salary_min=low,
                salary_max=high,
                salary_currency=str(salary.get("currency") or "")[:3].upper() or None,
                salary_period=salary_period(salary.get("interval")) if low or high else None,
                posted_at=parse_date(row.get("createdAt")),
            )
        )
    return output


async def read(client: httpx.AsyncClient, board: Board) -> list[NormalizedJob]:
    rows: list[Any] = []
    for page in range(MAX_PAGES):
        body = await read_limited(
            client,
            "GET",
            f"https://api.lever.co/v0/postings/{board.board}",
            params={"mode": "json", "limit": str(PAGE), "skip": str(page * PAGE)},
            follow_redirects=True,
        )
        batch = json.loads(body)
        rows += batch
        if len(batch) < PAGE:
            return parse(rows, board)
    raise ValueError("Lever board has more pages than expected")  # half a list would close real vacancies
