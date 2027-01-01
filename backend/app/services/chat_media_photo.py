"""Chat photos: strangers' bytes in, a newly drawn picture out.

Two walls. `clean_jpeg` keeps only the tables, the size and the picture data of a baseline JPEG and needs
no image library. What is left goes to `chat_media_decoder.py`, a short-lived process without rights, and
what comes back is checked again. The bytes that were uploaded are never stored.
"""

from __future__ import annotations

import base64
import ctypes
import re
import subprocess
import sys
import threading
from dataclasses import dataclass
from pathlib import Path

from ..core.config import get_settings
from ..core.logging import get_logger
from .chat_media_decoder import EXIT_TOO_LARGE, HEAD, MAX_FULL, MAX_SIDE, THUMB_SIDE

log = get_logger(module="chat_media")

DECODER = Path(__file__).with_name("chat_media_decoder.py")
DECODER_SECONDS = 10.0
WAIT_SECONDS = 15.0
MAX_THUMB = 400_000
MAX_SEGMENTS = 500  # a real photo has a few dozen
_END = re.compile(rb"\xff[^\x00\xd0-\xd7]")
_TINY = base64.b64decode(  # 16 x 16, grey
    "/9j/2wBDAA0JCgsKCA0LCgsODg0PEyAVExISEyccHhcgLikxMC4pLSwzOko+MzZGNywtQFdBRkxOUlNSMj5aYVpQYEpRUk//wAAL"
    "CAAQABABAREA/8QAFQABAQAAAAAAAAAAAAAAAAAAAAP/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAA/AJAP/9k="
)

# One photo is drawn, four wait. The small server has little memory and a tenth of a processor.
_places = threading.BoundedSemaphore(5)
_drawing = threading.BoundedSemaphore(1)
_ready = False


class Refused(Exception):
    """An uploaded file or request that is turned down; `code` is what the app is told."""

    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code


@dataclass(frozen=True)
class Photo:
    full: bytes
    thumb: bytes
    width: int
    height: int
    tone: str


def clean_jpeg(data: bytes, max_side: int = MAX_SIDE, min_side: int = 16) -> tuple[bytes, tuple[int, int]]:
    """Baseline JPEG without anything but the picture: no EXIF, GPS, colour profile, comment or tail."""
    if data[:2] != b"\xff\xd8":
        raise Refused("chat_media_type")
    out, i, size, channels = [b"\xff\xd8"], 2, None, 0
    for _ in range(MAX_SEGMENTS):
        head = data[i : i + 4]
        if len(head) < 4 or head[0] != 0xFF:
            raise Refused("chat_media_broken")
        marker, length = head[1], int.from_bytes(head[2:4], "big")
        part = data[i : i + 2 + length]
        if length < 2 or len(part) != 2 + length:
            raise Refused("chat_media_broken")
        i += 2 + length
        if marker == 0xC0:  # baseline only
            if size or length < 11 or part[4] != 8 or part[9] not in (1, 3) or length != 8 + 3 * part[9]:
                raise Refused("chat_media_type")
            height, width = int.from_bytes(part[5:7], "big"), int.from_bytes(part[7:9], "big")
            if not (min_side <= width <= max_side and min_side <= height <= max_side):
                raise Refused("chat_media_dimensions")
            size, channels = (width, height), part[9]
        elif marker in (0xC4, 0xDB, 0xDD):  # Huffman and quantisation tables, restart interval
            pass
        elif marker == 0xDA:  # one scan with all channels, then the end
            if not size or length != 6 + 2 * channels or part[4] != channels:
                raise Refused("chat_media_type")
            end = _END.search(data, i)
            if not end or data[end.start() + 1] != 0xD9:
                raise Refused("chat_media_broken")
            return b"".join(out) + part + data[i : end.end()], size
        elif 0xE0 <= marker <= 0xEF or marker == 0xFE:  # APPn, comment
            continue
        else:
            raise Refused("chat_media_type")
        out.append(part)
    raise Refused("chat_media_broken")


def _run_decoder(data: bytes, *arguments: str) -> tuple[int, bytes]:
    """Exit code and output. Reads no more than a correct answer can have, so that a decoder that was
    taken over cannot fill the memory of the server."""
    limit = HEAD.size + MAX_FULL + MAX_THUMB
    process = subprocess.Popen(  # noqa: S603 - fixed program, nothing from the client in the arguments
        [sys.executable, "-I", str(DECODER), *arguments],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env={},
        cwd="/",
        close_fds=True,
    )
    timed_out = threading.Event()

    def stop() -> None:
        timed_out.set()
        process.kill()

    timer = threading.Timer(DECODER_SECONDS, stop)
    timer.start()
    try:
        try:
            process.stdin.write(data)
            process.stdin.close()
        except BrokenPipeError:
            pass
        output = process.stdout.read(limit + 1)
        if len(output) > limit:
            process.kill()
        code = process.wait()
    finally:
        timer.cancel()
        process.kill()
        process.wait()
        process.stdout.close()
        try:
            process.stdin.close()
        except BrokenPipeError:
            pass
    if timed_out.is_set():
        # A picture that is slow by itself runs into the decoder's own processor limit first.
        log.warning("chat_photo_decoder_timeout")
        raise Refused("chat_media_busy")
    return code, output


def clean_photo(data: bytes) -> Photo:
    stripped, size = clean_jpeg(data)
    if not _places.acquire(blocking=False):
        raise Refused("chat_media_busy")
    try:
        if not _drawing.acquire(timeout=WAIT_SECONDS):
            raise Refused("chat_media_busy")
        try:
            code, output = _run_decoder(stripped)
        finally:
            _drawing.release()
    finally:
        _places.release()
    if code == EXIT_TOO_LARGE:
        raise Refused("chat_media_too_large")
    if code != 0 or len(output) < HEAD.size:
        log.warning("chat_photo_decoder_failed", exit_code=code)
        raise Refused("chat_media_broken")

    width, height, tone, full_length, thumb_length = HEAD.unpack_from(output)
    middle = HEAD.size + full_length
    if (width, height) != size or full_length > MAX_FULL or len(output) != middle + thumb_length:
        raise Refused("chat_media_broken")
    full, full_size = clean_jpeg(output[HEAD.size : middle])
    thumb, _ = clean_jpeg(output[middle:], max_side=THUMB_SIDE, min_side=1)
    if full_size != size:
        raise Refused("chat_media_broken")
    return Photo(full=full, thumb=thumb, width=width, height=height, tone=tone.hex().upper())


def protect_memory() -> bool:
    """Linux: other processes of the same user may no longer read this one's memory, where the secrets are."""
    if sys.platform != "linux":
        return False
    get_dumpable, set_dumpable, zero = 3, 4, ctypes.c_ulong(0)
    libc = ctypes.CDLL(None, use_errno=True)
    libc.prctl(set_dumpable, zero, zero, zero, zero)
    protected = libc.prctl(get_dumpable, zero, zero, zero, zero) == 0
    log.info("process_memory_protected", protected=protected)
    return protected


def self_test() -> bool:
    """Photos stay off unless the decoder works and none of its doors is open."""
    global _ready
    _ready = False
    try:
        if sys.platform != "linux" and get_settings().APP_ENV.lower() == "production":
            raise RuntimeError("photos need Linux in production")
        code, open_doors = _run_decoder(_TINY, "probe")
        if code != 0 or open_doors != b"none":
            raise RuntimeError(f"exit {code}, open: {open_doors[:200].decode(errors='replace')}")
        clean_photo(_TINY)
        _ready = True
        log.info("chat_photo_self_test_ok")
    except Exception as exc:  # noqa: BLE001 - any failure means the same: no photos
        log.error("chat_photo_self_test_failed", reason=str(exc) or type(exc).__name__)
    return _ready


def photo_ready() -> bool:
    return _ready
