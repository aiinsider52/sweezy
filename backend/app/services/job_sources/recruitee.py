"""Careers API of a Recruitee customer: https://{company}.recruitee.com/api/offers/

From 10 February 2027 every call needs the token of that company
(https://docs.recruitee.com/reference/authentication-1). RECRUITEE_TOKENS holds them as
"board:token,board:token"; a board without a token is no longer asked from that day on.
"""
from __future__ import annotations

import json
from datetime import date
from typing import Any

import httpx

from ...core.countries import normalize_subdivision_code
from .base import COUNTRIES, NormalizedJob, csv_env, read_limited, salary_period, source_id, web_url, whole
from .board import Board
from .text import country_of, html_to_text, one_line, parse_date

TOKEN_DEADLINE = date(2027, 2, 10)
_DOCUMENTS = ("cv", "cover_letter", "photo", "phone")


def token(board: Board) -> str | None:
    tokens = dict(item.split(":", 1) for item in csv_env("RECRUITEE_TOKENS") if ":" in item)
    return (tokens.get(board.board) or tokens.get(board.key) or "").strip() or None


def _state(country: str, code: Any) -> str | None:
    try:
        return normalize_subdivision_code(country, str(code)) if code not in (None, "") else None
    except Exception:  # noqa: BLE001 - an unknown code is only a missing region
        return None


def _workplace(row: dict[str, Any]) -> str | None:
    return next((name for name in ("hybrid", "remote", "on_site") if row.get(name)), None)


def parse(payload: Any, board: Board) -> list[NormalizedJob]:
    offers = payload.get("offers") if isinstance(payload, dict) else payload
    if not isinstance(offers, list):
        raise ValueError("Recruitee answer without offers")
    output = []
    for row in offers:
        if not isinstance(row, dict) or row.get("status") not in (None, "published"):
            continue
        title = one_line(row.get("title"), 300)
        url = web_url(row.get("careers_url")) or web_url(row.get("careers_apply_url"))
        location = one_line(row.get("location") or row.get("city"), 300)
        country = str(row.get("country_code") or "").upper() or country_of(location) or board.country
        if not title or not url or country not in COUNTRIES:
            continue
        salary = row.get("salary") if isinstance(row.get("salary"), dict) else {}
        low, high = whole(salary.get("min")), whole(salary.get("max"))
        questions = row.get("open_questions")
        output.append(
            NormalizedJob(
                source=board.source,
                source_job_id=source_id(row.get("id"), url, title, board.company),
                title=title,
                company=one_line(row.get("company_name"), 250) or board.company,
                apply_url=url,
                description="\n\n".join(
                    text for key in ("description", "requirements") if (text := html_to_text(row.get(key)))
                )[:30_000]
                or None,
                location=location,
                country=country,
                canton=_state(country, row.get("state_code")),
                employment_type=one_line(row.get("employment_type_code"), 60),
                workplace_type=_workplace(row),
                salary_min=low,
                salary_max=high,
                salary_currency=str(salary.get("currency") or "")[:3].upper() or None,
                salary_period=salary_period(salary.get("period")) if low or high else None,
                posted_at=parse_date(row.get("published_at") or row.get("created_at")),
                source_updated_at=parse_date(row.get("updated_at")),
                apply_documents={
                    **{name: str(row[f"options_{name}"])[:20] for name in _DOCUMENTS if row.get(f"options_{name}")},
                    "questions": len(questions) if isinstance(questions, list) else 0,
                },
            )
        )
    return output


async def read(client: httpx.AsyncClient, board: Board) -> list[NormalizedJob]:
    secret = token(board)
    body = await read_limited(
        client,
        "GET",
        f"https://{board.board}.recruitee.com/api/offers/",
        headers={"X-Careers-Sites-Token": secret} if secret else {},
        # The token must not travel to another host.
        follow_redirects=secret is None,
    )
    return parse(json.loads(body), board)
