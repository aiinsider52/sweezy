from __future__ import annotations

from datetime import datetime
from typing import Dict
from urllib.parse import urlparse, urljoin
import io
import re
import time
from uuid import uuid4

import feedparser
import httpx
from sqlalchemy.orm import Session

from ..models.news import News
from ..models.rss_feed import RSSFeed
from .media_storage import LocalMediaStorage, MediaStorageError, get_media_storage
from .news_service import NewsService
from ..core.config import get_settings
from ..core.logging import get_logger
from ..core.url_security import fetch_public_bytes, fetch_public_url, validate_public_http_url

log = get_logger(component="rss_importer")

MAX_PICTURE_BYTES = 8 * 1024 * 1024
# Earlier versions saved pictures under names the server refuses to serve.
_BROKEN_PICTURE = re.compile(r"/media/[0-9a-f]+-[0-9a-f-]+\.jpg\Z")


def _parse(text: str):
  # As a stream: feedparser opens a plain string that looks like an address by itself, past our checks.
  # The header wins over the encoding the feed itself names, which is no longer true for this copy.
  return feedparser.parse(
    io.BytesIO(text.encode("utf-8")), response_headers={"content-type": "application/xml; charset=utf-8"}
  )


def _picture_kind(content: bytes) -> tuple[str, str] | None:
  if content.startswith(b"\xff\xd8\xff"):
    return ".jpg", "image/jpeg"
  if content.startswith(b"\x89PNG\r\n\x1a\n"):
    return ".png", "image/png"
  if content[:4] == b"RIFF" and content[8:12] == b"WEBP":
    return ".webp", "image/webp"
  return None


def _has_picture(news: News | None) -> bool:
  return bool(news and news.image_url and not _BROKEN_PICTURE.match(news.image_url))


def _store_picture(client: httpx.Client, url: str) -> str:
  """Our own copy of a picture, or the address it came from when a copy cannot be kept."""
  settings = get_settings()
  try:
    storage = get_media_storage(settings)
    if isinstance(storage, LocalMediaStorage) and settings.APP_ENV.lower() == "production":
      # The disk of the server is empty after every deploy, the original address is not.
      return url
    content = fetch_public_bytes(client, url, max_bytes=MAX_PICTURE_BYTES)[0]
    kind = _picture_kind(content)
    if kind is None:
      return url
    extension, content_type = kind
    name = f"{uuid4().hex}{extension}"
    storage.put(name, content, content_type)
    return f"/media/{name}"
  except (httpx.HTTPError, ValueError, OSError, MediaStorageError) as exc:
    log.info("news_picture_not_copied", error_type=type(exc).__name__)
    return url


class RSSImporter:
  @staticmethod
  def _fetch_text(client: httpx.Client, url: str) -> str:
    try:
      return fetch_public_url(client, url)[0]
    except (httpx.HTTPError, ValueError) as exc:
      raise ValueError(f"Unsafe or unavailable import URL: {exc}") from exc

  @staticmethod
  def import_from_url(
    db: Session,
    feed_url: str,
    *,
    language: str = "uk",
    status: str = "draft",
    max_items: int = 50,
    download_images: bool = True,
    import_reference_id: str | None = None,
    max_seconds: float = 90,
  ) -> Dict[str, int]:
    """What does not fit into `max_seconds` is left for the next run."""
    validate_public_http_url(feed_url)
    with httpx.Client(timeout=10, follow_redirects=False, headers={
      "User-Agent": "SweezyRSS/1.0 (+https://sweezy-api.onrender.com)"
    }) as client:
      return RSSImporter._import(
        db, client, feed_url, language=language, status=status, max_items=max_items,
        download_images=download_images, import_reference_id=import_reference_id,
        deadline=time.monotonic() + max_seconds,
      )

  @staticmethod
  def _import(
    db: Session,
    client: httpx.Client,
    feed_url: str,
    *,
    language: str,
    status: str,
    max_items: int,
    download_images: bool,
    import_reference_id: str | None,
    deadline: float,
  ) -> Dict[str, int]:
    text = RSSImporter._fetch_text(client, feed_url)
    parsed = _parse(text)
    created = updated = skipped = 0
    src = parsed.feed.get("title") if getattr(parsed, "feed", None) else (urlparse(feed_url).hostname or "RSS")

    # Fallback to discover <link rel="alternate" type="application/rss+xml">
    if not getattr(parsed, "entries", None):
      m = re.search(r'<link[^>]+type="application/(?:rss|atom)\+xml"[^>]+href="([^"]+)"', text, flags=re.I) if text else None
      if m:
        feed_abs = urljoin(feed_url, m.group(1))
        text2 = RSSImporter._fetch_text(client, feed_abs)
        parsed = _parse(text2)

    if not getattr(parsed, "entries", None):
      # Single article import via OpenGraph
      try:
        html = text or RSSImporter._fetch_text(client, feed_url)
        def meta(prop=None, name=None):
          if prop:
            m = re.search(rf'<meta[^>]+property=["\']{re.escape(prop)}["\'][^>]*content=["\']([^"\']+)["\']', html, flags=re.I)
            if m:
              return m.group(1)
          if name:
            m = re.search(rf'<meta[^>]+name=["\']{re.escape(name)}["\'][^>]*content=["\']([^"\']+)["\']', html, flags=re.I)
            if m:
              return m.group(1)
          return None
        title = meta(prop="og:title") or meta(name="title")
        if not title:
          mtitle = re.search(r'<title[^>]*>(.*?)</title>', html, flags=re.I|re.S)
          title = (mtitle.group(1).strip() if mtitle else "Untitled")
        desc = meta(prop="og:description") or meta(name="description") or ""
        img = meta(prop="og:image") or meta(name="image")
        pub = meta(prop="article:published_time") or meta(name="article:published_time")
        pub_dt = datetime.utcnow()
        try:
          p = pub.replace("Z","").split("+")[0] if pub else ""
          if p:
            pub_dt = datetime.fromisoformat(p)
        except Exception:
          pass
        existing = db.query(News).filter(News.url == feed_url).first()
        db.commit()
        image_url = None
        if img and not _has_picture(existing):
          image_url = urljoin(feed_url, img)
          if download_images:
            image_url = _store_picture(client, image_url)
        data = {
          "title": title.strip(),
          "summary": desc.strip(),
          "content": None,
          "url": feed_url,
          "source": src,
          "language": language,
          "status": status,
          "published_at": pub_dt,
          "image_url": image_url,
          "import_source": "rss",
          "import_reference_id": import_reference_id,
        }
        if existing:
          RSSImporter._refresh(db, existing, data, dated=bool(pub))
          updated += 1
        else:
          NewsService.create(db, **data)
          created += 1
        return {"created": created, "updated": updated, "skipped": skipped}
      except Exception as exc:
        db.rollback()
        log.warning("news_page_import_failed", feed_id=import_reference_id, error_type=type(exc).__name__)
        return {"created": created, "updated": updated, "skipped": skipped}

    # Feed entries
    for entry in getattr(parsed, "entries", [])[:max_items]:
      if time.monotonic() > deadline:
        log.warning("news_feed_import_cut_short", feed_id=import_reference_id)
        break
      try:
        url = entry.get("link")
        if not url:
          skipped += 1
          continue
        existing = db.query(News).filter(News.url == url).first()
        # Gives the connection back: a picture may take many seconds.
        db.commit()
        title = (entry.get("title") or "Untitled").strip()
        summary = entry.get("summary") or entry.get("description") or ""
        pub_dt = datetime.utcnow()
        if entry.get("published_parsed"):
          pub_dt = datetime.fromtimestamp(time.mktime(entry.published_parsed))
        image_url = None
        media = entry.get("media_content") or entry.get("enclosures") or []
        if isinstance(media, list) and media:
          m0 = media[0]
          if isinstance(m0, dict):
            image_url = m0.get("url")
        if not image_url and isinstance(summary, str):
          m = re.search(r'<img[^>]+src="([^"]+)"', summary)
          if m:
            image_url = m.group(1)
        if _has_picture(existing):
          image_url = None
        elif image_url:
          image_url = urljoin(url, image_url)
          if download_images:
            image_url = _store_picture(client, image_url)
        data = {
          "title": title,
          "summary": summary,
          "content": None,
          "url": url,
          "source": src,
          "language": language,
          "status": status,
          "published_at": pub_dt,
          "image_url": image_url,
          "import_source": "rss",
          "import_reference_id": import_reference_id,
        }
        if existing:
          RSSImporter._refresh(db, existing, data, dated=bool(entry.get("published_parsed")))
          updated += 1
        else:
          NewsService.create(db, **data)
          created += 1
      except Exception as exc:
        db.rollback()
        log.warning("news_item_import_failed", feed_id=import_reference_id, error_type=type(exc).__name__)
        skipped += 1
        continue
    return {"created": created, "updated": updated, "skipped": skipped}

  @staticmethod
  def _refresh(db: Session, news: News, data: dict, *, dated: bool) -> None:
    """An article we already have keeps the status an editor gave it, and its date when the source names none."""
    kept = {"status"} if dated else {"status", "published_at"}
    NewsService.update(db, news, **{field: value for field, value in data.items() if field not in kept})

  @staticmethod
  def import_feed_record(db: Session, feed: RSSFeed) -> Dict[str, int]:
    res = RSSImporter.import_from_url(
      db,
      feed.url,
      language=feed.language,
      status=feed.status,
      max_items=feed.max_items,
      download_images=feed.download_images,
      import_reference_id=feed.id,
    )
    feed.last_imported_at = datetime.utcnow()
    db.add(feed)
    db.commit()
    return res

