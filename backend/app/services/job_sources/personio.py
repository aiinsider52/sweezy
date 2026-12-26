"""Public XML feed of a Personio career page: https://{company}.jobs.personio.de/xml"""
from __future__ import annotations

import os
import xml.etree.ElementTree as ET

import httpx

from .base import NormalizedJob, read_limited, salary_period, source_id, web_url, whole
from .board import Board
from .text import country_of, html_to_text, one_line, parse_date


def _value(node: ET.Element, *names: str) -> str | None:
    for name in names:
        text = node.findtext(name)
        if text and text.strip():
            return text.strip()
    return None


def _description(row: ET.Element) -> str | None:
    """Every part with its heading on a line of its own."""
    parts = []
    for part in row.iterfind(".//jobDescription"):
        name, value = one_line(part.findtext("name"), 200), html_to_text(part.findtext("value"))
        if value:
            parts.append(f"{name}\n{value}" if name else value)
    return "\n\n".join(parts)[:30_000] or html_to_text(_value(row, "jobDescriptionCombined"))


def parse(body: bytes, board: Board) -> list[NormalizedJob]:
    if b"<!ENTITY" in body or b"<!DOCTYPE" in body:
        raise ValueError("Personio feed with a document type is refused")
    page = f"https://{board.board}.jobs.personio.{board.tld}"
    output = []
    for row in ET.fromstring(body).iter("position"):
        title = one_line(_value(row, "name", "title"), 300)
        raw_id = _value(row, "id", "positionId")
        url = web_url(_value(row, "applyUrl", "url", "jobUrl")) or (web_url(f"{page}/job/{raw_id}") if raw_id else None)
        location = one_line(_value(row, "office", "location", "city"), 300)
        country = country_of(location) or board.country
        if not title or not url or not country:
            continue
        kind, schedule = _value(row, "employmentType"), _value(row, "schedule")
        low, high = whole(_value(row, "salaryInformation/min")), whole(_value(row, "salaryInformation/max"))
        output.append(
            NormalizedJob(
                source=board.source,
                source_job_id=source_id(raw_id, url, title, board.company),
                title=title,
                company=one_line(_value(row, "subcompany"), 250) or board.company,
                apply_url=url,
                description=_description(row),
                location=location,
                country=country,
                # "full-time", "part-time, trainee": version 2.4 looks for these words.
                employment_type=", ".join(value for value in (schedule, kind) if value and value != "permanent")[:60]
                or None,
                salary_min=low,
                salary_max=high,
                salary_currency=(_value(row, "salaryInformation/currencyCode") or "")[:3].upper() or None,
                salary_period=salary_period(_value(row, "salaryInformation/type")) if low or high else None,
                posted_at=parse_date(_value(row, "createdAt", "created")),
            )
        )
    return output


async def read(client: httpx.AsyncClient, board: Board) -> list[NormalizedJob]:
    body = await read_limited(
        client,
        "GET",
        f"https://{board.board}.jobs.personio.{board.tld}/xml",
        params={"language": os.getenv("PERSONIO_FEED_LANGUAGE", "de")},
        follow_redirects=True,
    )
    return parse(body, board)
