"""Takes everything out of an uploaded picture that is not the picture: place, time, device, comments.

The picture data itself is copied byte by byte, so nothing is lost and no image library reads a
stranger's file. How the photo has to be turned stays, because browsers need it.
"""

from __future__ import annotations

import re

_SCAN_END = re.compile(rb"\xff+[^\x00\xd0-\xd7\xff]")
_ORIENTATION_TAG = 0x0112
_PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
_PNG_DROPPED = {b"eXIf", b"tEXt", b"zTXt", b"iTXt", b"tIME"}
_WEBP_DROPPED = {b"EXIF", b"XMP "}
_WEBP_METADATA_FLAGS = 0x08 | 0x04


class BrokenImage(ValueError):
    """The file is not built like the type it claims to be."""


def strip_metadata(content: bytes, content_type: str) -> bytes:
    if content_type == "image/jpeg":
        return _jpeg(content)
    if content_type == "image/png":
        return _png(content)
    if content_type == "image/webp":
        return _webp(content)
    raise BrokenImage(content_type)


def _orientation(tiff: bytes) -> int:
    """How the photo is turned (1 to 8), 1 if the block does not say so."""
    order = {b"II": "little", b"MM": "big"}.get(tiff[:2])
    if order is None:
        return 1
    start = int.from_bytes(tiff[4:8], order)
    for index in range(min(int.from_bytes(tiff[start : start + 2], order), 200)):
        entry = tiff[start + 2 + 12 * index :][:12]
        if len(entry) == 12 and int.from_bytes(entry[:2], order) == _ORIENTATION_TAG:
            value = int.from_bytes(entry[8:10], order)
            return value if 1 <= value <= 8 else 1
    return 1


def _orientation_segment(value: int) -> bytes:
    """An EXIF block that holds the orientation and nothing else."""
    entry = _ORIENTATION_TAG.to_bytes(2, "big") + b"\x00\x03" + b"\x00\x00\x00\x01" + value.to_bytes(2, "big") + b"\x00\x00"
    body = b"Exif\x00\x00" + b"MM\x00\x2a\x00\x00\x00\x08" + b"\x00\x01" + entry + b"\x00\x00\x00\x00"
    return b"\xff\xe1" + (len(body) + 2).to_bytes(2, "big") + body


def _jpeg(data: bytes) -> bytes:
    if data[:2] != b"\xff\xd8":
        raise BrokenImage("start")
    header: list[bytes] = []
    picture: list[bytes] = []
    turned, i, scans = 1, 2, 0
    while True:
        while data[i : i + 2] == b"\xff\xff":  # padding before a marker is allowed
            i += 1
        if len(data) < i + 2 or data[i] != 0xFF:
            raise BrokenImage("marker")
        marker = data[i + 1]
        if marker == 0xD9:
            if not scans:
                raise BrokenImage("no picture")
            break  # whatever follows, a second photo or a film, is left behind
        length = int.from_bytes(data[i + 2 : i + 4], "big")
        part = data[i : i + 2 + length]
        if length < 2 or len(part) != 2 + length:
            raise BrokenImage("length")
        i += len(part)
        if marker == 0xDA:
            end = _SCAN_END.search(data, i)
            if not end:
                raise BrokenImage("end")
            picture.append(part + data[i : end.start()])
            i = end.start()
            scans += 1
        elif marker == 0xE1:
            if part[4:10] == b"Exif\x00\x00" and turned == 1:
                turned = _orientation(part[10:])
        elif marker == 0xE0 and part[4:9] == b"JFIF\x00":
            # The version and the density, without the small preview that may follow them.
            if len(part) >= 18:
                header.append(b"\xff\xe0\x00\x10" + part[4:16] + b"\x00\x00")
        elif marker == 0xE2 and part[4:16] == b"ICC_PROFILE\x00" or marker == 0xEE and part[4:9] == b"Adobe":
            picture.append(part)  # colours would change without them
        elif 0xE0 <= marker <= 0xEF or marker == 0xFE:
            continue
        else:
            picture.append(part)
    if turned != 1:
        header.append(_orientation_segment(turned))
    return b"".join([b"\xff\xd8", *header, *picture, b"\xff\xd9"])


def _png(data: bytes) -> bytes:
    if not data.startswith(_PNG_SIGNATURE):
        raise BrokenImage("start")
    out, i = [_PNG_SIGNATURE], len(_PNG_SIGNATURE)
    while True:
        length, kind = int.from_bytes(data[i : i + 4], "big"), data[i + 4 : i + 8]
        chunk = data[i : i + 12 + length]
        if len(chunk) != 12 + length or (len(out) == 1) != (kind == b"IHDR"):
            raise BrokenImage("chunk")
        i += len(chunk)
        if kind not in _PNG_DROPPED:
            out.append(chunk)
        if kind == b"IEND":
            return b"".join(out)


def _webp(data: bytes) -> bytes:
    if data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        raise BrokenImage("start")
    end = 8 + int.from_bytes(data[4:8], "little")
    if end > len(data):
        raise BrokenImage("length")
    out, i = [], 12
    while i < end:
        kind, length = data[i : i + 4], int.from_bytes(data[i + 4 : i + 8], "little")
        chunk = data[i : i + 8 + length]
        if len(chunk) != 8 + length or i + len(chunk) > end:
            raise BrokenImage("chunk")
        i += len(chunk) + length % 2
        if kind == b"VP8X" and length >= 1:
            chunk = chunk[:8] + bytes([chunk[8] & ~_WEBP_METADATA_FLAGS]) + chunk[9:]
        if kind not in _WEBP_DROPPED:
            out.append(chunk + b"\x00" * (length % 2))
    if not any(chunk[:4] in (b"VP8 ", b"VP8L", b"ANMF") for chunk in out):
        raise BrokenImage("no picture")
    body = b"WEBP" + b"".join(out)
    return b"RIFF" + len(body).to_bytes(4, "little") + body
