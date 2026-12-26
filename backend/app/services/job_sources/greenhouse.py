"""Public job board API of Greenhouse (https://developers.greenhouse.io/job-board.html)"""
from __future__ import annotations

import json
from typing import Any

import httpx

from .base import NormalizedJob, read_limited, source_id, web_url
from .board import Board
from .text import country_of, html_to_text, one_line, parse_date


def parse(payload: Any, board: Board) -> list[NormalizedJob]:
    output = []
    for row in payload["jobs"]:
        title, url = one_line(row.get("title"), 300), web_url(row.get("absolute_url"))
        location = one_line((row.get("location") or {}).get("name"), 300)
        country = country_of(location) or board.country
        if not title or not url or not country:
            continue
        output.append(
            NormalizedJob(
                source=board.source,
                source_job_id=source_id(row.get("id"), url, title, board.company),
                title=title,
                company=one_line(row.get("company_name"), 250) or board.company,
                apply_url=url,
                description=html_to_text(row.get("content")),
                location=location,
                country=country,
                posted_at=parse_date(row.get("first_published") or row.get("updated_at")),
                source_updated_at=parse_date(row.get("updated_at")),
            )
        )
    return output


async def read(client: httpx.AsyncClient, board: Board) -> list[NormalizedJob]:
    body = await read_limited(
        client,
        "GET",
        f"https://boards-api.greenhouse.io/v1/boards/{board.board}/jobs",
        params={"content": "true"},
        follow_redirects=True,
    )
    return parse(json.loads(body), board)
