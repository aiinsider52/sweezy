from __future__ import annotations

from datetime import datetime

from sqlalchemy import Boolean, DateTime, ForeignKey, Index, Integer, String
from sqlalchemy.orm import Mapped, mapped_column

from ..core.database import Base


class TrainerSession(Base):
    """One conversation with the speaking trainer: counters and times, never a word of what was said."""

    __tablename__ = "trainer_sessions"
    __table_args__ = (Index("ix_trainer_sessions_user_started", "user_id", "started_at"),)

    id: Mapped[str] = mapped_column(String(36), primary_key=True)  # made by the app
    user_id: Mapped[str] = mapped_column(String(36), ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    scene: Mapped[str] = mapped_column(String(16), nullable=False)
    level: Mapped[str] = mapped_column(String(2), nullable=False)
    country: Mapped[str] = mapped_column(String(2), nullable=False)
    is_plus: Mapped[bool] = mapped_column(Boolean, nullable=False)
    # Answers the AI has replied to. A conversation is charged once this is at least 1.
    turns: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    calls: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    summaries: Mapped[int] = mapped_column(Integer, nullable=False, default=0, server_default="0")
    # While the first answer waits for the AI the conversation is held until this moment, so that
    # requests at the same time cannot get around the limit.
    pending_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), nullable=False)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
