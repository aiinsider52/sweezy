"""Chat voice messages: an AAC stream is taken apart frame by frame and put into an M4A we write ourselves.

The phone sends AAC-LC, mono, 24 000 Hz as ADTS. Every byte belongs to a frame or the file is refused, and
nothing of the original container is kept. The sound itself is not decoded here: that would bring a large
audio library to the server.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass

from .chat_media_photo import Refused

RATE, RATE_INDEX = 24_000, 6
SAMPLES = 1024  # per frame
MIN_FRAMES = 24  # 1 second
MAX_FRAMES = 7150  # 5 minutes 5 seconds
MAX_FRAME_BYTES = 768  # the most AAC allows for one channel

_UNIT = struct.pack(">9i", 65536, 0, 0, 0, 65536, 0, 0, 0, 0x40000000)


@dataclass(frozen=True)
class Voice:
    audio: bytes
    duration_ms: int


def adts_frames(data: bytes) -> list[bytes]:
    out, i = [], 0
    while i < len(data):
        head = data[i : i + 7]
        # sync word, layer 0, no checksum; LC, 24 kHz, 1 channel, one block per frame
        if len(head) < 7 or head[0] != 0xFF or head[1] & 0xF7 != 0xF1:
            raise Refused("chat_media_type")
        channels = ((head[2] & 1) << 2) | (head[3] >> 6)
        if head[2] >> 6 != 1 or (head[2] >> 2) & 15 != RATE_INDEX or channels != 1 or head[6] & 3:
            raise Refused("chat_media_type")
        length = ((head[3] & 3) << 11) | (head[4] << 3) | (head[5] >> 5)
        if not 7 < length <= 7 + MAX_FRAME_BYTES or i + length > len(data):
            raise Refused("chat_media_broken")
        out.append(data[i + 7 : i + length])
        i += length
        if len(out) > MAX_FRAMES:
            raise Refused("chat_media_duration")
    if len(out) < MIN_FRAMES:
        raise Refused("chat_media_duration")
    return out


def _box(name: bytes, *parts: bytes) -> bytes:
    body = b"".join(parts)
    return struct.pack(">I", 8 + len(body)) + name + body


def _full(name: bytes, flags: int, *parts: bytes) -> bytes:
    return _box(name, struct.pack(">I", flags), *parts)


def m4a(frames: list[bytes]) -> bytes:
    count = len(frames)
    sizes = [len(frame) for frame in frames]
    duration = count * SAMPLES
    config = b"\x05\x02" + struct.pack(">H", (2 << 11) | (RATE_INDEX << 7) | (1 << 3))
    bits = sum(sizes) * 8 * RATE // duration
    decoder = (
        b"\x04" + bytes([13 + len(config)]) + b"\x40\x15" + max(sizes).to_bytes(3, "big")
        + struct.pack(">II", bits, bits) + config
    )
    stream = b"\x03" + bytes([len(decoder) + 6]) + b"\0\0\0" + decoder + b"\x06\x01\x02"
    entry = _box(
        b"mp4a",
        b"\0" * 6 + struct.pack(">H", 1) + b"\0" * 8 + struct.pack(">HHHHI", 1, 16, 0, 0, RATE << 16),
        _full(b"esds", 0, stream),
    )

    def moov(offset: int) -> bytes:
        table = _box(
            b"stbl",
            _full(b"stsd", 0, struct.pack(">I", 1), entry),
            _full(b"stts", 0, struct.pack(">III", 1, count, SAMPLES)),
            _full(b"stsc", 0, struct.pack(">IIII", 1, 1, count, 1)),
            _full(b"stsz", 0, struct.pack(">II", 0, count), struct.pack(f">{count}I", *sizes)),
            _full(b"stco", 0, struct.pack(">II", 1, offset)),
        )
        information = _box(
            b"minf",
            _full(b"smhd", 0, b"\0" * 4),
            _box(b"dinf", _full(b"dref", 0, struct.pack(">I", 1), _full(b"url ", 1))),
            table,
        )
        media = _box(
            b"mdia",
            _full(b"mdhd", 0, struct.pack(">IIIIHH", 0, 0, RATE, duration, 0x55C4, 0)),
            _full(b"hdlr", 0, b"\0" * 4 + b"soun" + b"\0" * 13),
            information,
        )
        track = _box(
            b"trak",
            _full(
                b"tkhd", 3, struct.pack(">IIIII", 0, 0, 1, 0, duration), b"\0" * 8,
                struct.pack(">HHHH", 0, 0, 0x100, 0), _UNIT, b"\0" * 8,
            ),
            media,
        )
        head = _full(
            b"mvhd", 0, struct.pack(">IIIIIH", 0, 0, RATE, duration, 65536, 0x100), b"\0" * 10, _UNIT,
            b"\0" * 24, struct.pack(">I", 2),
        )
        return _box(b"moov", head, track)

    kind = _box(b"ftyp", b"M4A ", struct.pack(">I", 0), b"M4A ", b"mp42", b"isom")
    return kind + moov(len(kind) + len(moov(0)) + 8) + _box(b"mdat", *frames)


def clean_voice(data: bytes) -> Voice:
    frames = adts_frames(data)
    return Voice(audio=m4a(frames), duration_ms=len(frames) * SAMPLES * 1000 // RATE)
