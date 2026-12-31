from __future__ import annotations

from sqlalchemy import ColumnElement, or_

SEARCH_MAX_LENGTH = 80


def contains_words(search: str | None, *columns) -> list[ColumnElement[bool]]:
    """Every word has to be somewhere, in any order: the same rule as in the app."""
    # PostgreSQL refuses a text with a zero byte.
    words = (search or "").replace("\x00", " ").split()
    return [or_(*(column.icontains(word, autoescape=True) for column in columns)) for word in words]
