from __future__ import annotations

import unicodedata
from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, BeforeValidator, Field, StringConstraints, model_validator

MAX_ANSWERS = 10
PARTNER_MAX_CHARS = 600
# A person may speak for 60 seconds, which is more than 600 characters.
LEARNER_MAX_CHARS = 1200

Scene = Literal["doctor", "landlord", "office", "work", "shop", "school", "phone", "interview"]
Level = Literal["A1", "A2", "B1", "B2"]
SpokenLanguage = Literal["de", "fr", "it", "en", "uk"]


def _composed(value: object) -> object:
    """Count "й" as one character, however the phone encodes it."""
    return unicodedata.normalize("NFC", value) if isinstance(value, str) else value


def _text(max_length: int, min_length: int = 0):
    return Annotated[
        str,
        # Next to `str`, so that the length is checked after trimming.
        StringConstraints(strip_whitespace=True, min_length=min_length, max_length=max_length),
        BeforeValidator(_composed),
    ]


class TrainerMessage(BaseModel):
    role: Literal["partner", "learner"]
    content: _text(LEARNER_MAX_CHARS, 1)

    @model_validator(mode="after")
    def partner_lines_are_short(self) -> "TrainerMessage":
        if self.role == "partner" and len(self.content) > PARTNER_MAX_CHARS:
            raise ValueError("partner line is too long")
        return self


class TrainerJob(BaseModel):
    title: _text(300, 2)
    company: _text(250) | None = None
    # Vacancies are long. The prompt uses the beginning, a long one is not refused.
    description: _text(8000) = ""


class TrainerConversation(BaseModel):
    """What the phone sends. The server keeps none of it."""

    session_id: UUID
    scene: Scene
    level: Level
    spoken_language: SpokenLanguage = "de"
    language: Literal["uk", "en", "de"] = "uk"
    country: Literal["CH", "DE", "AT"] = "CH"
    # Ten answers are 20 entries, and 21 with the partner's goodbye.
    history: list[TrainerMessage] = Field(min_length=2, max_length=2 * MAX_ANSWERS + 1)
    # Words the phone was not sure it heard right. Empty for typed text.
    uncertain: list[_text(100)] = Field(default_factory=list, max_length=200)
    job: TrainerJob | None = None
    cv_summary: _text(1500) = ""

    @model_validator(mode="after")
    def fits_together(self) -> "TrainerConversation":
        for index, message in enumerate(self.history):
            if message.role != ("learner" if index % 2 else "partner"):
                raise ValueError("history starts with the partner and the roles alternate")
        if self.scene == "interview":
            if self.job is None:
                raise ValueError("an interview needs a job")
        elif self.job is not None or self.cv_summary or self.spoken_language != "de":
            raise ValueError("job, cv_summary and other languages are only for the interview")
        return self

    @property
    def answers(self) -> list[str]:
        return [message.content for message in self.history if message.role == "learner"]


class TrainerTurnRequest(TrainerConversation):
    @model_validator(mode="after")
    def ends_with_an_answer(self) -> "TrainerTurnRequest":
        if self.history[-1].role != "learner":
            raise ValueError("history ends with an answer of the learner")
        return self


class TrainerSummaryRequest(TrainerConversation):
    pass


class TrainerQuota(BaseModel):
    is_plus: bool
    period: Literal["week", "day"]
    limit: int
    used: int
    left: int
    resets_at: datetime
    plus_daily: int


class TrainerStatus(BaseModel):
    quota: TrainerQuota
    turns_total: int = MAX_ANSWERS


class TrainerCorrection(BaseModel):
    better: str
    why: str
    kind: Literal["grammar", "word", "order", "polite", "language"]


class TrainerTurnResponse(BaseModel):
    reply: str
    reply_translation: str
    correction: TrainerCorrection | None
    tip: str | None
    hints: list[str]
    notice: Literal["none", "advice", "emergency"]
    done: bool
    turn: int
    turns_total: int = MAX_ANSWERS
    quota: TrainerQuota


class TrainerPractisePoint(BaseModel):
    title: str
    example: str
    why: str


class TrainerWord(BaseModel):
    language: SpokenLanguage  # what `german` is written in: an interview can be in another language
    german: str
    meaning: str
    example: str


class TrainerTask(BaseModel):
    kind: Literal["quiz", "gap", "order", "speak"]
    language: SpokenLanguage
    prompt: str
    german: str
    answer: str
    options: list[str]
    accepted: list[str]  # "order" only: other right orders of the same words


class TrainerSummaryResponse(BaseModel):
    went_well: list[str]
    practise: list[TrainerPractisePoint]
    words: list[TrainerWord]
    tasks: list[TrainerTask]
    interview_score: int | None
