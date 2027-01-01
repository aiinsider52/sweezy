"""The list of employer boards and what is switched on.

Everything here is off until JOB_BOARDS_ENABLED=1: the owner decides first (JOBS_RUNBOOK.md).
"""
from __future__ import annotations

import re
from collections.abc import Awaitable, Callable
from dataclasses import dataclass

import httpx

from ...core.logging import get_logger
from . import base, greenhouse, lever, personio, recruitee
from .base import BOARD_PROVIDERS, NormalizedJob, csv_env, switched_on
from .board import KEY_LENGTH, Board
from .words import load

log = get_logger(module="jobs")

READERS: dict[str, Callable[[httpx.AsyncClient, Board], Awaitable[list[NormalizedJob]]]] = {
    "personio": personio.read,
    "recruitee": recruitee.read,
    "greenhouse": greenhouse.read,
    "lever": lever.read,
}
_NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]*")
_LEGACY = {"GREENHOUSE_BOARD_TOKENS": "greenhouse", "LEVER_SITES": "lever", "PERSONIO_COMPANIES": "personio"}


@dataclass(frozen=True)
class BoardSet:
    active: list[Board]
    # Recruitee boards without a token after the deadline: no error, and nobody says "closed".
    without_token: list[Board]


def _extra(entry: str) -> Board | None:
    """personio:name:tld:CH or recruitee:name::AT, optionally :key at the end for a long name."""
    provider, board, tld, country, key, *_ = [part.strip() for part in entry.split(":")] + [""] * 5
    problem = None
    if provider not in BOARD_PROVIDERS or not _NAME_RE.fullmatch(board):
        problem = "unknown provider or bad name"
    elif len(key or board) > KEY_LENGTH or not _NAME_RE.fullmatch(key or board):
        problem = f"name longer than {KEY_LENGTH} characters, add a short key"
    elif country and country not in {"CH", "DE", "AT"}:
        problem = "unknown country"
    elif tld and tld not in {"de", "com"}:
        problem = "unknown tld"
    if problem:
        log.error("job_board_refused", entry=entry[:80], problem=problem)
        return None
    return Board(
        provider=provider,
        board=board,
        key=key or board,
        company=board.replace("-", " ").title(),
        country=country or None,
        tld=tld or "de",
    )


def configured_boards() -> BoardSet:
    if not switched_on("JOB_BOARDS_ENABLED"):
        return BoardSet([], [])
    boards = [Board(**row) for row in load("job_boards.json")["boards"]]
    extra = csv_env("JOB_BOARDS_EXTRA")
    extra += [f"{provider}:{name}" for variable, provider in _LEGACY.items() for name in csv_env(variable)]
    boards += [board for entry in extra if (board := _extra(entry))]
    off = set(csv_env("JOB_BOARDS_OFF"))
    unique: dict[str, Board] = {}
    for board in boards:
        if not {board.source, f"{board.provider}:{board.board}"} & off:
            unique.setdefault(board.source, board)
    today = base.utcnow().date()
    waiting = [
        board
        for board in unique.values()
        if board.provider == "recruitee" and today >= recruitee.TOKEN_DEADLINE and not recruitee.token(board)
    ]
    return BoardSet([board for board in unique.values() if board not in waiting], waiting)


