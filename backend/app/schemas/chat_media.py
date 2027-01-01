from __future__ import annotations

import unicodedata
from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


class ChatMediaUpload(BaseModel):
    """The text fields of the upload form."""

    model_config = ConfigDict(extra="forbid")

    client_message_id: str = Field(min_length=8, max_length=64, pattern=r"^[A-Za-z0-9-]+$")
    kind: Literal["photo", "voice"]
    caption: str | None = None
    waveform: str | None = Field(default=None, pattern=r"^[0-9a-f]{48}$")

    @field_validator("caption")
    @classmethod
    def tidy_caption(cls, value: str | None) -> str | None:
        lines = (value or "").strip().splitlines()
        text = "\n".join(
            "".join(char for char in line if unicodedata.category(char) != "Cc").rstrip() for line in lines
        ).strip()
        if len(text) > 1000:
            raise ValueError("Caption is too long")
        return text or None

    @model_validator(mode="after")
    def fields_fit_the_kind(self) -> "ChatMediaUpload":
        if self.kind == "voice" and (self.waveform is None or self.caption is not None):
            raise ValueError("A voice message needs a waveform and has no caption")
        if self.kind == "photo" and self.waveform is not None:
            raise ValueError("A photo has no waveform")
        return self


class ChatMediaResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    kind: Literal["photo", "voice"]
    caption: str | None = None
    width: int | None = None
    height: int | None = None
    tone: str | None = None
    duration_ms: int | None = None
    waveform: str | None = None
    played_at: datetime | None = None
    removed: bool = False

    @model_validator(mode="after")
    def hide_what_was_removed(self) -> "ChatMediaResponse":
        # The table keeps both for a while, in case somebody reports the message.
        if self.removed:
            self.caption = self.waveform = None
        return self


class LastMediaResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    kind: Literal["photo", "voice"]
    duration_ms: int | None = None
    caption: str | None = None
    removed: bool = False

    @model_validator(mode="after")
    def hide_what_was_removed(self) -> "LastMediaResponse":
        if self.removed:
            self.caption = None
        return self


class AttachmentsResponse(BaseModel):
    """What the reader may attach in this conversation right now."""

    photo: bool = False
    voice: bool = False
    wait_for_reply: bool = False
