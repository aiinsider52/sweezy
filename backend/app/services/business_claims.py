"""Remembers what a business already had for free, also after its Sweezy account is deleted.

The ledger holds keyed hashes only: no name, phone, UID, App Store number or account id.
"""

from __future__ import annotations

import hashlib
import hmac
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from typing import Iterable
from uuid import uuid4

from sqlalchemy import delete, insert, select
from sqlalchemy.orm import Session

from ..core.config import get_settings
from ..core.database import insert_missing
from ..models.business import BusinessFreeClaim, BusinessProfile


FREE_BOOST = "boost_3d"
FREE_TRIAL = "trial_14d"
REFUND = "refund"
CONTACT_KINDS = ("uid", "phone")
RETENTION = timedelta(days=730)
MIN_HASH_KEY_BYTES = 32
_DIAL_CODES = {"CH": "41", "DE": "49", "AT": "43"}

Key = tuple[str, str]


# MARK: - The same business, written differently


def normal_uid(value: str | None, country_code: str | None = None) -> str | None:
    text = re.sub(r"[^A-Z0-9]", "", (value or "").upper())[:40]
    text = re.sub(r"(MWST|TVA|IVA)$", "", text)
    if country_code == "CH" and re.fullmatch(r"\d{9}", text):
        text = f"CHE{text}"
    # "none" or "-" is not a number, and two businesses that wrote it are not the same one.
    return text if len(re.sub(r"\D", "", text)) >= 6 else None


def normal_phone(value: str | None, country_code: str | None) -> str | None:
    text = (value or "").strip()
    digits = re.sub(r"[^0-9]", "", text)
    code = _DIAL_CODES.get(country_code or "", "41")
    if not text.startswith("+"):
        if digits.startswith("00"):
            digits = digits[2:]
        elif digits.startswith("0"):
            digits = code + digits[1:]
        elif len(digits) < 12 and not (len(digits) == 11 and digits.startswith(code)):
            digits = code + digits
    # "+41 (0)79 ..." and "+41 079 ..." mean the same number.
    digits = re.sub(r"^(41|49|43)0", r"\1", digits)
    return digits if 8 <= len(digits) <= 15 else None


def normal_place(name: str | None, address: str | None, city: str | None) -> str | None:
    if not (address or "").strip():
        return None
    text = unicodedata.normalize("NFKC", f"{name or ''} {address} {city or ''}").casefold()
    return " ".join(re.findall(r"\w+", text)) or None


def _contact_keys(uid_number, phone, country_code, approved_uid, approved_phone) -> set[Key]:
    pairs = (
        ("uid", normal_uid(uid_number, country_code)),
        ("uid", approved_uid),
        ("phone", normal_phone(phone, country_code)),
        ("phone", approved_phone),
    )
    return {(kind, value) for kind, value in pairs if value}


def identity_keys(profile: BusinessProfile) -> set[Key]:
    """What the page says now and what our team approved. Phone and address can change without a new check."""
    keys = _contact_keys(
        profile.uid_number, profile.phone, profile.country_code, profile.approved_uid, profile.approved_phone
    )
    for place in (normal_place(profile.display_name, profile.address, profile.city), profile.approved_place):
        if place:
            keys.add(("place", place))
    return keys


def has_contact(profile: BusinessProfile) -> bool:
    return any(kind in CONTACT_KINDS for kind, _value in identity_keys(profile))


def remember_approved_identity(profile: BusinessProfile) -> None:
    """A field that was emptied keeps its last approved value, so removing the UID changes nothing."""
    profile.approved_uid = normal_uid(profile.uid_number, profile.country_code) or profile.approved_uid
    profile.approved_phone = normal_phone(profile.phone, profile.country_code) or profile.approved_phone
    profile.approved_place = (
        normal_place(profile.display_name, profile.address, profile.city) or profile.approved_place
    )


def has_approved_identity(profile: BusinessProfile) -> bool:
    return bool(profile.approved_uid or profile.approved_phone or profile.approved_place)


# MARK: - Ledger


def _hash_key() -> bytes | None:
    key = (get_settings().FREE_CLAIM_HASH_KEY or "").strip().encode()
    return key if len(key) >= MIN_HASH_KEY_BYTES else None


def is_configured() -> bool:
    return _hash_key() is not None


def apple_key(environment: str | None, app_transaction_id: str | None) -> Key | None:
    """One App Store download per Apple Account: the same after a reinstall and on a new phone."""
    value = (app_transaction_id or "").strip()
    return ("apple", f"{environment}:{value}") if value not in {"", "0"} else None


def _hashed(benefit: str, keys: Iterable[Key]) -> list[Key]:
    secret = _hash_key()
    if secret is None:
        return []
    # Sorted, so that two claims at the same moment take their locks in the same order.
    return sorted(
        (kind, hmac.new(secret, f"{benefit}|{kind}|{value}".encode(), hashlib.sha256).hexdigest())
        for kind, value in keys
    )


def _rows(benefit: str, claim_id: str, hashed: Iterable[Key], now: datetime) -> list[dict]:
    return [
        {
            "id": str(uuid4()),
            "claim_id": claim_id,
            "benefit": benefit,
            "key_kind": kind,
            "key_hash": digest,
            "created_at": now,
        }
        for kind, digest in hashed
    ]


def _forget_old(db: Session, now: datetime) -> None:
    db.execute(delete(BusinessFreeClaim).where(BusinessFreeClaim.created_at < now - RETENTION))


def claim_free_boost(db: Session, keys: Iterable[Key], now: datetime) -> None:
    """Raises IntegrityError if any of the keys was used before. The caller commits it with the boost."""
    _forget_old(db, now)
    rows = _rows(FREE_BOOST, str(uuid4()), _hashed(FREE_BOOST, keys), now)
    db.execute(insert(BusinessFreeClaim.__table__).values(rows))


def record_trial(db: Session, profile: BusinessProfile, apple: Key | None) -> None:
    """A free trial from Apple was credited. Never refuses anything: who gets a trial is Apple's decision."""
    now = datetime.now(timezone.utc)
    _forget_old(db, now)
    hashed = _hashed(FREE_TRIAL, [apple] if apple else [])
    if profile.trial_claim_id is None:
        # The same Apple Account can have only one trial. Seen before means: the same trial, now on a new account.
        known = db.scalar(select(BusinessFreeClaim.claim_id).where(
            BusinessFreeClaim.benefit == FREE_TRIAL,
            BusinessFreeClaim.key_kind == "apple",
            BusinessFreeClaim.key_hash.in_([digest for _kind, digest in hashed]),
        )) if hashed else None
        profile.trial_claim_id = known or str(uuid4())
    insert_missing(db, BusinessFreeClaim, _rows(FREE_TRIAL, profile.trial_claim_id, hashed, now))
    if profile.status == "approved":
        record_trial_identity(db, profile)


def record_trial_identity(db: Session, profile: BusinessProfile) -> None:
    """Only for approved pages. Otherwise anyone could type in the UID of a competitor and use up its trial."""
    if profile.trial_claim_id:
        hashed = _hashed(FREE_TRIAL, identity_keys(profile))
        insert_missing(
            db, BusinessFreeClaim, _rows(FREE_TRIAL, profile.trial_claim_id, hashed, datetime.now(timezone.utc))
        )


def _trial_claims(db: Session, profiles: list[BusinessProfile]) -> dict[str, set[str]]:
    """user_id -> claims of free trials that carry the UID, phone or place of that page."""
    owners: dict[Key, set[str]] = {}
    for profile in profiles:
        for key in _hashed(FREE_TRIAL, identity_keys(profile)):
            owners.setdefault(key, set()).add(profile.user_id)
    digests = [digest for _kind, digest in owners]
    found: dict[str, set[str]] = {}
    for start in range(0, len(digests), 500):
        for kind, digest, claim_id in db.execute(
            select(BusinessFreeClaim.key_kind, BusinessFreeClaim.key_hash, BusinessFreeClaim.claim_id).where(
                BusinessFreeClaim.benefit == FREE_TRIAL,
                BusinessFreeClaim.key_hash.in_(digests[start:start + 500]),
            )
        ):
            for user_id in owners.get((kind, digest), ()):
                found.setdefault(user_id, set()).add(claim_id)
    return found


def trial_used(db: Session, profile: BusinessProfile) -> bool:
    """This business had its free trial: on this page or on an earlier one."""
    return profile.trial_claim_id is not None or profile.user_id in _trial_claims(db, [profile])


def trial_used_elsewhere(db: Session, profiles: list[BusinessProfile]) -> set[str]:
    """Pages whose business had a free trial on another page or account."""
    claims = _trial_claims(db, profiles)
    return {
        profile.user_id for profile in profiles if claims.get(profile.user_id, set()) - {profile.trial_claim_id}
    }


# MARK: - Refunds


def _refund_digest(environment: str | None, transaction_id: str) -> str:
    # No secret needed: the number says nothing about a person, and this has to work without the hash key.
    return hashlib.sha256(f"{REFUND}|{environment}|{transaction_id}".encode()).hexdigest()


def remember_refund(db: Session, environment: str | None, transaction_id: str) -> None:
    now = datetime.now(timezone.utc)
    _forget_old(db, now)
    digest = _refund_digest(environment, transaction_id)
    insert_missing(db, BusinessFreeClaim, _rows(REFUND, str(uuid4()), [("tx", digest)], now))


def forget_refund(db: Session, environment: str | None, transaction_id: str) -> None:
    db.execute(delete(BusinessFreeClaim).where(
        BusinessFreeClaim.benefit == REFUND, BusinessFreeClaim.key_hash == _refund_digest(environment, transaction_id)
    ))


def was_refunded(db: Session, environment: str | None, transaction_id: str) -> bool:
    return db.scalar(select(BusinessFreeClaim.id).where(
        BusinessFreeClaim.benefit == REFUND, BusinessFreeClaim.key_hash == _refund_digest(environment, transaction_id)
    )) is not None


# MARK: - Admin


def possible_duplicates(db: Session, profiles: list[BusinessProfile]) -> dict[str, list[str]]:
    """user_id -> names of up to five other pages with the same UID or phone. One query for the whole list."""
    pages = db.execute(
        select(
            BusinessProfile.user_id,
            BusinessProfile.display_name,
            BusinessProfile.uid_number,
            BusinessProfile.phone,
            BusinessProfile.country_code,
            BusinessProfile.approved_uid,
            BusinessProfile.approved_phone,
        ).order_by(BusinessProfile.created_at)
    ).all()
    keys_of: dict[str, set[Key]] = {}
    owners: dict[Key, dict[str, str]] = {}
    for user_id, name, *contact in pages:
        keys_of[user_id] = _contact_keys(*contact)
        for key in keys_of[user_id]:
            owners.setdefault(key, {})[user_id] = name
    result: dict[str, list[str]] = {}
    for profile in profiles:
        others: dict[str, str] = {}
        for key in sorted(keys_of.get(profile.user_id, ())):
            others.update(owners[key])
        others.pop(profile.user_id, None)
        result[profile.user_id] = list(others.values())[:5]
    return result
