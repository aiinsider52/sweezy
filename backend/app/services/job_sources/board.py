from __future__ import annotations

from dataclasses import dataclass

# jobs.source has 40 characters and holds "provider:key".
KEY_LENGTH = 25


@dataclass(frozen=True)
class Board:
    provider: str
    board: str
    key: str
    company: str
    country: str | None = None
    tld: str = "de"

    @property
    def source(self) -> str:
        return f"{self.provider}:{self.key}"
