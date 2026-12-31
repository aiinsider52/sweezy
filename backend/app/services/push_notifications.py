from __future__ import annotations

import asyncio
import json
import time
from datetime import datetime, timedelta, timezone
from typing import Any

import httpx
import jwt
from sqlalchemy import case, delete, func, or_, select

from ..core.chat_metrics import CHAT_PUSH_DELIVERIES
from ..core.config import get_settings
from ..core.database import SessionLocal
from ..core.logging import get_logger
from ..models.chat import ChatMessage, ChatParticipant, NotificationOutbox, PushDevice
from . import push_texts

log = get_logger(module="push_notifications")

GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token"
FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"

CLAIM_SIZE = 100
# Apple and Google take many requests over one connection. A slow phone must not hold up everybody else.
PARALLEL_SENDS = 10


class APNsClient:
    def __init__(self) -> None:
        self.settings = get_settings()
        self._provider_token: str | None = None
        self._provider_token_at: datetime | None = None
        self._client: httpx.AsyncClient | None = None

    @property
    def configured(self) -> bool:
        return all(
            [
                self.settings.APNS_KEY_ID,
                self.settings.APNS_TEAM_ID,
                self.settings.APNS_PRIVATE_KEY,
                self.settings.APNS_BUNDLE_ID,
            ]
        )

    def _token(self) -> str:
        now = datetime.now(timezone.utc)
        if self._provider_token and self._provider_token_at and now - self._provider_token_at < timedelta(minutes=50):
            return self._provider_token
        private_key = (self.settings.APNS_PRIVATE_KEY or "").replace("\\n", "\n")
        self._provider_token = jwt.encode(
            {"iss": self.settings.APNS_TEAM_ID, "iat": int(now.timestamp())},
            private_key,
            algorithm="ES256",
            headers={"kid": self.settings.APNS_KEY_ID},
        )
        self._provider_token_at = now
        return self._provider_token

    async def send(self, device: PushDevice, payload: dict[str, Any], event_key: str) -> tuple[bool, bool, str | None]:
        host = "https://api.sandbox.push.apple.com" if device.environment == "sandbox" else "https://api.push.apple.com"
        headers = {
            "authorization": f"bearer {self._token()}",
            "apns-topic": str(self.settings.APNS_BUNDLE_ID),
            "apns-push-type": "alert",
            "apns-priority": "10",
            "apns-collapse-id": event_key[:64],
        }
        try:
            if self._client is None:
                self._client = httpx.AsyncClient(http2=True, timeout=10)
            response = await self._client.post(f"{host}/3/device/{device.token}", headers=headers, json=payload)
            if response.status_code == 200:
                CHAT_PUSH_DELIVERIES.labels(outcome="success").inc()
                return True, False, None
            reason = response.text[:400]
            CHAT_PUSH_DELIVERIES.labels(outcome="permanent_failure" if response.status_code in {400, 403, 404, 410} else "retryable_failure").inc()
            return False, response.status_code in {400, 403, 404, 410}, reason
        except Exception as exc:
            CHAT_PUSH_DELIVERIES.labels(outcome="retryable_failure").inc()
            return False, False, str(exc)[:400]

    async def close(self) -> None:
        if self._client is not None:
            await self._client.aclose()
            self._client = None


class FCMClient:
    """Pushes for Android phones. The app gets only data and draws the notification itself, in its own language and
    channels, so a tap opens the right page."""

    def __init__(self) -> None:
        self.settings = get_settings()
        self._access_token: str | None = None
        self._access_token_until = 0.0
        self._client: httpx.AsyncClient | None = None
        self._sign_in: tuple[asyncio.AbstractEventLoop, asyncio.Lock] | None = None

    def _sign_in_lock(self) -> asyncio.Lock:
        """A lock belongs to one event loop, this object lives longer than that."""
        loop = asyncio.get_running_loop()
        if self._sign_in is None or self._sign_in[0] is not loop:
            self._sign_in = (loop, asyncio.Lock())
        return self._sign_in[1]

    @property
    def configured(self) -> bool:
        return bool(self.settings.FCM_SERVICE_ACCOUNT_JSON)

    async def _token(self, client: httpx.AsyncClient, account: dict[str, str]) -> str:
        async with self._sign_in_lock():
            if self._access_token and time.monotonic() < self._access_token_until:
                return self._access_token
            return await self._fetch_token(client, account)

    async def _fetch_token(self, client: httpx.AsyncClient, account: dict[str, str]) -> str:
        now = int(datetime.now(timezone.utc).timestamp())
        claims = {"iss": account["client_email"], "scope": FCM_SCOPE, "aud": GOOGLE_TOKEN_URL, "iat": now, "exp": now + 3600}
        response = await client.post(
            GOOGLE_TOKEN_URL,
            data={
                "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                "assertion": jwt.encode(claims, account["private_key"], algorithm="RS256"),
            },
        )
        response.raise_for_status()
        answer = response.json()
        self._access_token = str(answer["access_token"])
        self._access_token_until = time.monotonic() + max(60, int(answer.get("expires_in", 3600)) - 300)
        return self._access_token

    async def send(self, device: PushDevice, payload: dict[str, Any], event_key: str) -> tuple[bool, bool, str | None]:
        try:
            account = self.settings.parsed_fcm_service_account()
            if account is None:
                return False, False, "FCM is not configured"
            if self._client is None:
                self._client = httpx.AsyncClient(timeout=10)
            response = await self._client.post(
                f"https://fcm.googleapis.com/v1/projects/{account['project_id']}/messages:send",
                headers={"authorization": f"Bearer {await self._token(self._client, account)}"},
                json={"message": {"fid": device.token, "data": fcm_data(payload, event_key), "android": {"priority": "HIGH"}}},
            )
        except Exception as exc:
            CHAT_PUSH_DELIVERIES.labels(outcome="retryable_failure").inc()
            return False, False, str(exc)[:400]
        if response.status_code == 200:
            CHAT_PUSH_DELIVERIES.labels(outcome="success").inc()
            return True, False, None
        if response.status_code == 401:
            self._access_token = None
        reason = response.text[:400]
        # Only what is wrong with this phone switches it off. A wrong key must not cost everybody their pushes.
        gone = response.status_code == 404 or (response.status_code == 403 and "SENDER_ID_MISMATCH" in response.text)
        CHAT_PUSH_DELIVERIES.labels(outcome="permanent_failure" if gone else "retryable_failure").inc()
        return False, gone, reason

    async def close(self) -> None:
        if self._client is not None:
            await self._client.aclose()
            self._client = None


def fcm_data(payload: dict[str, Any], event_key: str) -> dict[str, str]:
    """The Apple payload as the flat texts Google allows."""
    alert = payload.get("aps", {}).get("alert", {})
    data = {key: str(value) for key, value in payload.items() if key != "aps" and value is not None}
    return {**data, "title": str(alert.get("title", "")), "body": str(alert.get("body", "")), "key": event_key}


apns_client = APNsClient()
fcm_client = FCMClient()


def client_for(platform: str) -> APNsClient | FCMClient | None:
    """None while the keys for this kind of phone are not there yet."""
    client = fcm_client if platform == "android" else apns_client
    return client if client.configured else None


def enqueue_chat_push(
    db,
    *,
    message_id: str,
    recipient_id: str,
    conversation_id: str,
    sender_name: str,
    message_preview: str,
    label: str | None = None,
) -> None:
    """`label` says what kind of message it is ("Photo") and nothing private, so it may be shown even
    when previews are off."""
    settings = get_settings()
    if not settings.PUSH_NOTIFICATIONS_ENABLED:
        return
    body = (
        message_preview[:120]
        if settings.PUSH_SHOW_MESSAGE_PREVIEW
        else label or push_texts.new_message(push_texts.locale_of(db, recipient_id))
    )
    unread_count = db.scalar(
        select(func.count(ChatMessage.id))
        .select_from(ChatMessage)
        .join(ChatParticipant, ChatParticipant.conversation_id == ChatMessage.conversation_id)
        .where(
            ChatParticipant.user_id == recipient_id,
            ChatParticipant.archived.is_(False),
            ChatParticipant.deleted_at.is_(None),
            ChatMessage.sender_id != recipient_id,
            ChatMessage.deleted_at.is_(None),
            or_(ChatParticipant.last_read_at.is_(None), ChatMessage.created_at > ChatParticipant.last_read_at),
        )
    ) or 0
    payload = {
        "aps": {
            "alert": {"title": sender_name[:80], "body": body},
            "sound": "default",
            "badge": min(unread_count, 999),
            "mutable-content": 1,
        },
        "type": "chat_message",
        "target_type": "conversation",
        "target_id": conversation_id,
        "conversation_id": conversation_id,
        "message_id": message_id,
    }
    db.add(
        NotificationOutbox(
            event_key=f"chat:{message_id}",
            recipient_id=recipient_id,
            event_type="chat_message",
            payload_json=json.dumps(payload, ensure_ascii=False),
        )
    )


def enqueue_account_notification(
    db,
    *,
    event_key: str,
    recipient_id: str,
    event_type: str,
    title: str,
    body: str,
    data: dict[str, Any] | None = None,
) -> None:
    settings = get_settings()
    if not settings.PUSH_NOTIFICATIONS_ENABLED:
        return
    payload = {
        "aps": {
            "alert": {"title": title[:80], "body": body[:180]},
            "sound": "default",
        },
        "type": event_type[:40],
        **(data or {}),
    }
    db.add(
        NotificationOutbox(
            event_key=event_key[:120],
            recipient_id=recipient_id,
            event_type=event_type[:40],
            payload_json=json.dumps(payload, ensure_ascii=False),
        )
    )


def enqueue_account_push(
    db,
    *,
    event_key: str,
    recipient_id: str,
    event_type: str,
    kind: str,
    target_type: str,
    target_id: str | None,
    params: dict[str, Any] | None = None,
    body: str | None = None,
    data: dict[str, Any] | None = None,
) -> bool:
    """A push in the language of its reader that says what it opens: `target_type` and `target_id`.
    False when there is already one with this key."""
    if not get_settings().PUSH_NOTIFICATIONS_ENABLED:
        return False
    if db.scalar(select(NotificationOutbox.id).where(NotificationOutbox.event_key == event_key[:120])):
        return False
    title, text = push_texts.render(kind, push_texts.locale_of(db, recipient_id), params, body=body)
    enqueue_account_notification(
        db,
        event_key=event_key,
        recipient_id=recipient_id,
        event_type=event_type,
        title=title,
        body=text,
        data={"target_type": target_type, "target_id": target_id, **(data or {})},
    )
    return True


def _claim_batch() -> list[tuple[str, str, str, list[PushDevice]]]:
    platforms = [platform for platform in ("ios", "android") if client_for(platform)]
    if not platforms:
        return []
    now = datetime.now(timezone.utc)
    with SessionLocal() as db:
        rows = db.execute(
            select(NotificationOutbox)
            .where(
                NotificationOutbox.next_attempt_at <= now,
                or_(NotificationOutbox.status == "pending", NotificationOutbox.status == "processing"),
                NotificationOutbox.attempts < 6,
            )
            # Somebody is waiting for a chat message. A digest can come a minute later.
            .order_by(case((NotificationOutbox.event_type == "chat_message", 0), else_=1), NotificationOutbox.created_at)
            .with_for_update(skip_locked=True)
            .limit(CLAIM_SIZE)
        ).scalars().all()
        devices_of: dict[str, list[PushDevice]] = {}
        if rows:
            for device in db.execute(
                select(PushDevice).where(
                    PushDevice.user_id.in_({row.recipient_id for row in rows}),
                    PushDevice.platform.in_(platforms),
                    PushDevice.enabled.is_(True),
                    PushDevice.revoked_at.is_(None),
                )
            ).scalars():
                devices_of.setdefault(device.user_id, []).append(device)
        claimed: list[tuple[str, str, str, list[PushDevice]]] = []
        for row in rows:
            row.status = "processing"
            row.attempts += 1
            row.next_attempt_at = now + timedelta(minutes=5)
            claimed.append((row.id, row.event_key, row.payload_json, devices_of.get(row.recipient_id, [])))
        db.commit()
        return claimed


async def process_notification_outbox() -> int:
    claimed = await asyncio.to_thread(_claim_batch)
    slots = asyncio.Semaphore(PARALLEL_SENDS)

    async def send(device: PushDevice, payload: dict[str, Any], event_key: str) -> tuple[str, bool, bool, str | None] | None:
        client = client_for(device.platform)
        if client is None:
            return None
        async with slots:
            return (device.id, *await client.send(device, payload, event_key))

    async def deliver(row_id: str, event_key: str, raw_payload: str, devices: list[PushDevice]) -> int:
        payload = json.loads(raw_payload)
        results = [
            result
            for result in await asyncio.gather(*(send(device, payload, event_key) for device in devices))
            if result is not None
        ]
        return await asyncio.to_thread(_finish, row_id, bool(devices), results)

    done = await asyncio.gather(*(deliver(*row) for row in claimed), return_exceptions=True)
    for (row_id, *_), outcome in zip(claimed, done):
        if isinstance(outcome, Exception):
            # The row stays claimed and is tried again in five minutes.
            log.error("push_delivery_failed", outbox_id=row_id, error=str(outcome)[:300])
    return sum(outcome for outcome in done if isinstance(outcome, int))


def _finish(row_id: str, had_devices: bool, results: list[tuple[str, bool, bool, str | None]]) -> int:
    """Writes down how it went. 1 when nothing is left to do for this push."""
    now = datetime.now(timezone.utc)
    with SessionLocal() as db:
        row = db.get(NotificationOutbox, row_id)
        if not row:
            return 0
        for device_id, _, permanent, _ in results:
            if permanent:
                device = db.get(PushDevice, device_id)
                if device:
                    device.enabled = False
                    device.revoked_at = now
        successful = any(ok for _, ok, _, _ in results)
        transient_errors = [error for _, ok, permanent, error in results if not ok and not permanent and error]
        processed = successful or not had_devices
        if processed:
            row.status = "processed"
            row.processed_at = now
            row.last_error = None
        elif row.attempts >= 6 or not transient_errors:
            row.status = "failed"
            row.last_error = "; ".join(error or "Push service rejected the device" for _, _, _, error in results)[:500]
        else:
            row.status = "pending"
            row.next_attempt_at = now + timedelta(seconds=min(900, 2 ** row.attempts * 15))
            row.last_error = "; ".join(transient_errors)[:500]
        db.commit()
        return int(processed)


def cleanup_notification_data() -> tuple[int, int]:
    """Remove delivery-only data after its configured retention window."""
    settings = get_settings()
    now = datetime.now(timezone.utc)
    outbox_cutoff = now - timedelta(days=settings.CHAT_OUTBOX_RETENTION_DAYS)
    device_cutoff = now - timedelta(days=settings.PUSH_REVOKED_RETENTION_DAYS)
    with SessionLocal() as db:
        outbox_result = db.execute(
            delete(NotificationOutbox).where(
                NotificationOutbox.status.in_(("processed", "failed")),
                NotificationOutbox.created_at < outbox_cutoff,
            )
        )
        device_result = db.execute(
            delete(PushDevice).where(
                PushDevice.enabled.is_(False),
                PushDevice.revoked_at.is_not(None),
                PushDevice.revoked_at < device_cutoff,
            )
        )
        db.commit()
        return int(outbox_result.rowcount or 0), int(device_result.rowcount or 0)


async def _deliver_forever() -> None:
    while True:
        try:
            sent = await process_notification_outbox()
        except Exception as exc:
            sent = 0
            log.error("push_outbox_failed", error=str(exc))
        # A full batch means that more is waiting.
        await asyncio.sleep(0.2 if sent >= CLAIM_SIZE else 2)


async def _plan_forever() -> None:
    """Digests, reminders and cleaning up. Apart from the delivery, so that a long run never delays a chat message."""
    from .booking_reminders import run_booking_jobs
    from .engagement_push import run_engagement_jobs

    last_cleanup = 0.0
    while True:
        for run in (run_booking_jobs, run_engagement_jobs):
            try:
                queued = await asyncio.to_thread(run)
                if any(queued.values()):
                    log.info("pushes_queued", **queued)
            except Exception as exc:
                log.error("push_planning_failed", job=run.__name__, error=str(exc))
        if time.monotonic() - last_cleanup >= 60 * 60:
            try:
                removed_outbox, removed_devices = await asyncio.to_thread(cleanup_notification_data)
                last_cleanup = time.monotonic()
                if removed_outbox or removed_devices:
                    log.info("chat_notification_cleanup", removed_outbox=removed_outbox, removed_devices=removed_devices)
            except Exception as exc:
                log.error("push_cleanup_failed", error=str(exc))
        # Everything here looks at the local time of a person, so a 15-minute step lands inside every window.
        await asyncio.sleep(15 * 60)


async def notification_worker() -> None:
    try:
        await asyncio.gather(_deliver_forever(), _plan_forever())
    finally:
        await apns_client.close()
        await fcm_client.close()
