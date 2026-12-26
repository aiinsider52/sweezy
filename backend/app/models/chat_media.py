from __future__ import annotations

from datetime import datetime

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Index, Integer, LargeBinary, String, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from ..core.database import Base


class ChatMedia(Base):
    """What a chat message with a photo or a voice message has beyond a text. The bytes stand apart."""

    __tablename__ = "chat_media"
    __table_args__ = (
        CheckConstraint("kind IN ('photo', 'voice')", name="ck_chat_media_kind"),
        Index("ix_chat_media_sender_created", "sender_id", "created_at"),
        Index("ix_chat_media_removed", "removed_at"),
    )

    message_id: Mapped[str] = mapped_column(ForeignKey("chat_messages.id", ondelete="CASCADE"), primary_key=True)
    sender_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    kind: Mapped[str] = mapped_column(String(10), nullable=False)
    caption: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    size_bytes: Mapped[int] = mapped_column(Integer, nullable=False)  # all variants together
    width: Mapped[int | None] = mapped_column(Integer, nullable=True)
    height: Mapped[int | None] = mapped_column(Integer, nullable=True)
    tone: Mapped[str | None] = mapped_column(String(6), nullable=True)  # average colour, "7A6F5B"
    duration_ms: Mapped[int | None] = mapped_column(Integer, nullable=True)
    waveform: Mapped[str | None] = mapped_column(String(48), nullable=True)  # 48 hex digits
    played_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # Removed: nobody in the chat can load it any more. Purged: the bytes are gone as well.
    removed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    purged_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now(), nullable=False)

    files: Mapped[list["ChatMediaFile"]] = relationship(lazy="raise_on_sql", passive_deletes=True)

    @property
    def removed(self) -> bool:
        return self.removed_at is not None


class ChatMediaFile(Base):
    """Only ever read by its full key, so that no list of messages loads the bytes."""

    __tablename__ = "chat_media_files"

    message_id: Mapped[str] = mapped_column(
        ForeignKey("chat_media.message_id", ondelete="CASCADE"), primary_key=True
    )
    variant: Mapped[str] = mapped_column(String(8), primary_key=True)  # full | thumb | audio
    data: Mapped[bytes] = mapped_column(LargeBinary, nullable=False)
