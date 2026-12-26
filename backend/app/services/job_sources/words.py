"""The word lists of the job search (app/data/job_*.json) and how a word matches.

The app reads the same lists, so the rule is kept simple: a word matches at the beginning of a word,
"it$" ends there too, "*reinig" may start inside a word, because German joins words.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path
from typing import Any

DATA_DIR = Path(__file__).resolve().parents[2] / "data"
_APOSTROPHES = str.maketrans({"’": "'", "ʼ": "'", "‘": "'", "`": "'"})
WORD_LANGUAGES = ("uk", "en", "de", "fr")

# The gate for the profession in the score: 300 real titles labelled by hand, 95 % of the assigned
# ones right, 80 % of the fitting ones found (tests/data/job_titles.json holds 129 so far). Until then
# the profession helps to search and picks the icon, but gives no points.
TITLES_FOR_SCORE = 300
OCCUPATION_SCORED = False


def fold(value: str) -> str:
    return value.translate(_APOSTROPHES).casefold()


def load(name: str) -> dict[str, Any]:
    return json.loads((DATA_DIR / name).read_text(encoding="utf-8"))


def compile_words(words: list[str]) -> re.Pattern[str]:
    parts = []
    for word in words:
        inside, whole = word.startswith("*"), word.endswith("$")
        body = re.escape(fold(word.removeprefix("*").removesuffix("$")))
        parts.append(("" if inside else r"(?<!\w)") + body + (r"(?!\w)" if whole else ""))
    return re.compile("|".join(parts) or r"(?!)")


def bare(word: str) -> str:
    return fold(word.removeprefix("*").removesuffix("$"))


@dataclass(frozen=True)
class Occupation:
    id: str
    icon: str
    group: str
    labels: dict[str, str]
    query: str
    words: dict[str, list[str]]
    pattern: re.Pattern[str] = field(repr=False)


@dataclass(frozen=True)
class Requirement:
    code: str
    kind: str
    labels: dict[str, str]
    words: list[str]
    pattern: re.Pattern[str] = field(repr=False)
    unless: re.Pattern[str] | None = field(repr=False)


@lru_cache
def occupations() -> tuple[Occupation, ...]:
    return tuple(
        Occupation(
            id=row["id"],
            icon=row["icon"],
            group=row["group"],
            labels={code: row[code] for code in ("uk", "en", "de")},
            query=row["query"],
            words={code: row[f"{code}_words"] for code in WORD_LANGUAGES},
            pattern=compile_words([word for code in WORD_LANGUAGES for word in row[f"{code}_words"]]),
        )
        for row in load("job_occupations.json")["occupations"]
    )


@lru_cache
def occupation_exceptions() -> tuple[tuple[re.Pattern[str], str | None], ...]:
    return tuple(
        (compile_words(row["words"]), row["id"])
        for row in load("job_occupations.json")["exceptions"]
    )


@lru_cache
def occupation_by_id() -> dict[str, Occupation]:
    return {item.id: item for item in occupations()}


@lru_cache
def requirements() -> dict[str, Requirement]:
    output = {}
    for row in load("job_requirements.json")["requirements"]:
        pattern = compile_words(row["words"]).pattern
        extra = "|".join(row.get("ad_patterns", []))
        unless = "|".join(row.get("unless", []))
        output[row["code"]] = Requirement(
            code=row["code"],
            kind=row["kind"],
            labels={code: row[code] for code in ("uk", "en", "de")},
            words=[bare(word) for word in row["words"]],
            pattern=re.compile(f"{pattern}|{extra}" if extra else pattern),
            unless=re.compile(unless) if unless else None,
        )
    return output


def find_occupation(folded: str) -> tuple[str | None, re.Pattern[str] | None]:
    """The profession and the words that named it. The exceptions come first, then the list order."""
    for pattern, occupation_id in occupation_exceptions():
        if pattern.search(folded):
            return occupation_id, pattern
    for item in occupations():
        if item.pattern.search(folded):
            return item.id, item.pattern
    return None, None


def occupation(title: str | None) -> str | None:
    """The profession a job title names, or None."""
    return find_occupation(fold(title or ""))[0]
