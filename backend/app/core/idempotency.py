from __future__ import annotations

from typing import Annotated, Optional
from uuid import NAMESPACE_URL, uuid5

from fastapi import Header

# The app sends the same key when it sends the same form again, because no answer came the first time.
IdempotencyKey = Annotated[Optional[str], Header(alias="Idempotency-Key", include_in_schema=False)]


def id_for_key(kind: str, user_id: str, key: str | None) -> str | None:
    """The id of what a person posts with this key: a second try finds the row of the first one."""
    return str(uuid5(NAMESPACE_URL, f"sweezy:{kind}:{user_id}:{key}")) if key else None
