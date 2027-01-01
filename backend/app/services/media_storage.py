from __future__ import annotations

from collections.abc import Iterator
from contextlib import closing
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any, Protocol

from ..core.config import Settings
from ..core.logging import get_logger

log = get_logger(component="media_storage")


# A picture never changes: a new one gets a new random name.
IMMUTABLE = "public, max-age=31536000, immutable"
_CHUNK = 64 * 1024


class MediaStorageError(RuntimeError):
    """Raised when media cannot be stored or accessed safely."""


@dataclass(frozen=True)
class StoredFile:
    """A file on its way through the server in small pieces, so that many readers do not fill the memory."""

    chunks: Iterator[bytes]
    size: int


def _pieces(source: Any) -> Iterator[bytes]:
    with closing(source):
        while piece := source.read(_CHUNK):
            yield piece


class MediaStorage(Protocol):
    def put(self, key: str, content: bytes, content_type: str) -> None: ...

    def signed_read_url(self, key: str) -> str | None: ...

    def local_path(self, key: str) -> Path | None: ...

    def stream(self, key: str) -> StoredFile | None: ...

    def delete(self, key: str) -> None: ...


def _safe_local_path(root: Path, key: str) -> Path:
    root = root.resolve()
    target = (root / key).resolve()
    if target.parent != root:
        raise MediaStorageError("Invalid media key")
    return target


@dataclass(frozen=True)
class LocalMediaStorage:
    root: Path

    def put(self, key: str, content: bytes, content_type: str) -> None:
        target = _safe_local_path(self.root, key)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)

    def signed_read_url(self, key: str) -> None:
        return None

    def local_path(self, key: str) -> Path:
        return _safe_local_path(self.root, key)

    def stream(self, key: str) -> StoredFile | None:
        path = _safe_local_path(self.root, key)
        if not path.is_file():
            return None
        return StoredFile(_pieces(path.open("rb")), path.stat().st_size)

    def delete(self, key: str) -> None:
        _safe_local_path(self.root, key).unlink(missing_ok=True)


@lru_cache(maxsize=4)
def _s3_client(endpoint_url: str | None, region: str | None, access_key: str | None, secret_key: str | None):
    """Building a client takes longer than signing a link, and one client may be used from many threads."""
    try:
        import boto3
        from botocore.config import Config
    except ImportError as exc:  # pragma: no cover - deployment dependency guard
        raise MediaStorageError("S3 client dependency is unavailable") from exc

    return boto3.client(
        "s3",
        endpoint_url=endpoint_url,
        region_name=region,
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
        config=Config(
            signature_version="s3v4",
            connect_timeout=5,
            read_timeout=15,
            retries={"max_attempts": 2},
            max_pool_connections=20,
        ),
    )


@dataclass(frozen=True)
class S3MediaStorage:
    settings: Settings

    def _client(self):
        return _s3_client(
            self.settings.MEDIA_S3_ENDPOINT_URL,
            self.settings.MEDIA_S3_REGION,
            self.settings.MEDIA_S3_ACCESS_KEY_ID,
            self.settings.MEDIA_S3_SECRET_ACCESS_KEY,
        )

    def _object_key(self, key: str) -> str:
        prefix = self.settings.MEDIA_S3_PREFIX.strip("/")
        return f"{prefix}/{key}" if prefix else key

    def put(self, key: str, content: bytes, content_type: str) -> None:
        try:
            self._client().put_object(
                Bucket=self.settings.MEDIA_S3_BUCKET,
                Key=self._object_key(key),
                Body=content,
                ContentType=content_type,
                CacheControl=IMMUTABLE,
            )
        except Exception as exc:
            raise MediaStorageError("Object storage upload failed") from exc

    def signed_read_url(self, key: str) -> str:
        try:
            return self._client().generate_presigned_url(
                "get_object",
                Params={"Bucket": self.settings.MEDIA_S3_BUCKET, "Key": self._object_key(key)},
                ExpiresIn=self.settings.MEDIA_SIGNED_URL_TTL_SECONDS,
            )
        except Exception as exc:
            raise MediaStorageError("Object storage signing failed") from exc

    def local_path(self, key: str) -> None:
        return None

    def stream(self, key: str) -> StoredFile | None:
        """None when there is no such file."""
        from botocore.exceptions import ClientError

        try:
            answer = self._client().get_object(Bucket=self.settings.MEDIA_S3_BUCKET, Key=self._object_key(key))
            return StoredFile(_pieces(answer["Body"]), answer["ContentLength"])
        except ClientError as exc:
            if exc.response.get("Error", {}).get("Code") in {"NoSuchKey", "404"}:
                return None
            raise MediaStorageError("Object storage read failed") from exc
        except Exception as exc:
            raise MediaStorageError("Object storage read failed") from exc

    def delete(self, key: str) -> None:
        try:
            self._client().delete_object(Bucket=self.settings.MEDIA_S3_BUCKET, Key=self._object_key(key))
        except Exception as exc:
            raise MediaStorageError("Object storage delete failed") from exc


def get_media_storage(settings: Settings) -> MediaStorage:
    configured = all(
        (
            settings.MEDIA_S3_BUCKET,
            settings.MEDIA_S3_ACCESS_KEY_ID,
            settings.MEDIA_S3_SECRET_ACCESS_KEY,
        )
    )
    if configured:
        return S3MediaStorage(settings)
    if settings.APP_ENV.lower() in {"development", "test"} or settings.MEDIA_ALLOW_EPHEMERAL_FALLBACK:
        if settings.APP_ENV.lower() == "production":
            log.warning("media_ephemeral_fallback_enabled")
        return LocalMediaStorage(Path(settings.MEDIA_LOCAL_DIR))
    raise MediaStorageError("Object storage is required for media in this environment")
