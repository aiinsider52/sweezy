"""Files from strangers: what is refused, what is left of the rest, and what the decoder may still do."""

from __future__ import annotations

import io
import os
import random
import struct
import subprocess
import sys
import threading
import time

import pytest
from PIL import Image

from backend.app.services import chat_media_decoder, chat_media_photo, chat_media_voice
from backend.app.services.chat_media_photo import Refused, clean_jpeg, clean_photo
from backend.app.services.chat_media_voice import adts_frames, clean_voice

from .chat_media_samples import (
    HOSTILE_PHOTOS,
    HOSTILE_VOICES,
    adts,
    jpeg,
    jpeg_with_gps,
    noise_jpeg,
    picture,
    saved,
    with_size,
    zip_file,
)

# `CHAT_MEDIA_FUZZ_SECONDS=60 pytest -k fuzz` for the long run.
FUZZ_SECONDS = float(os.getenv("CHAT_MEDIA_FUZZ_SECONDS", "2"))


@pytest.fixture(scope="module", autouse=True)
def decoder_is_ready():
    chat_media_photo.protect_memory()
    assert chat_media_photo.self_test(), "the decoder must work, and on Linux all its doors must be closed"


def opened(data: bytes) -> Image.Image:
    image = Image.open(io.BytesIO(data))
    image.load()
    return image


def refused(action, *arguments) -> str | None:
    """The code, or None when it was accepted. Anything but `Refused` fails the test."""
    try:
        action(*arguments)
    except Refused as exc:
        return exc.code
    return None


# Photos


def test_photo_is_drawn_again_in_two_sizes() -> None:
    source = jpeg((1440, 1920))
    photo = clean_photo(source)
    full, thumb = opened(photo.full), opened(photo.thumb)
    assert (photo.width, photo.height) == full.size == (1440, 1920)
    assert thumb.size == (480, 640)
    assert (full.format, full.mode, thumb.format, thumb.mode) == ("JPEG", "RGB", "JPEG", "RGB")
    assert photo.full != source and clean_jpeg(photo.full)[0] == photo.full
    assert len(photo.tone) == 6 and int(photo.tone, 16) >= 0
    before, after = picture((1440, 1920)).resize((1, 1)), full.resize((1, 1))
    assert all(abs(a - b) < 6 for a, b in zip(before.getpixel((0, 0)), after.getpixel((0, 0))))


def test_grey_photo_and_very_narrow_photo_work() -> None:
    assert opened(clean_photo(jpeg((300, 200), mode="L")).full).mode == "RGB"
    narrow = clean_photo(jpeg((16, 2048)))
    assert opened(narrow.full).size == (16, 2048)
    assert opened(narrow.thumb).size == (5, 640)


def test_metadata_place_and_profile_are_gone() -> None:
    source = jpeg_with_gps()
    assert opened(source).getexif().get_ifd(0x8825)
    photo = clean_photo(source)
    for data in (photo.full, photo.thumb):
        assert not dict(opened(data).getexif())
        assert not {"exif", "icc_profile", "comment", "jfif"} & set(opened(data).info)
        assert b"Secret" not in data
        # tables, size, scan: no APPn and no comment segment at all
        assert not [mark for mark in (*range(0xE0, 0xF0), 0xFE) if bytes([0xFF, mark]) in data[: data.index(b"\xff\xda")]]


@pytest.mark.parametrize(
    "tail",
    [b"<html><script>alert(1)</script>", zip_file(), jpeg((64, 64)), b"%PDF-1.7 /JavaScript", b"\0" * 5000],
    ids=["html", "zip", "second jpeg", "pdf", "zeros"],
)
def test_nothing_behind_the_picture_survives(tail: bytes) -> None:
    clean, _ = clean_jpeg(jpeg() + tail)
    assert clean == clean_jpeg(jpeg())[0]
    photo = clean_photo(jpeg() + tail)
    assert tail not in photo.full and tail not in photo.thumb


def test_script_inside_a_comment_or_table_segment_does_not_survive() -> None:
    script = b"<script>alert(document.cookie)</script>"
    data = jpeg()
    for marker in (0xE0, 0xE1, 0xE2, 0xED, 0xEE, 0xFE):
        polyglot = data[:2] + bytes([0xFF, marker]) + struct.pack(">H", len(script) + 2) + script + data[2:]
        photo = clean_photo(polyglot)
        assert b"script" not in photo.full + photo.thumb
    # Behind the scan data of a table: accepted by the first wall, but never copied by the second one.
    table = bytes([0xFF, 0xDB]) + struct.pack(">H", 67) + b"\x03" + (script + b"\x01" * 64)[:64]
    assert b"script" not in clean_photo(data[:2] + table + data[2:]).full


@pytest.mark.parametrize("name", HOSTILE_PHOTOS)
def test_hostile_photo_is_refused_quickly_and_before_the_decoder(name: str, monkeypatch) -> None:
    monkeypatch.setattr(chat_media_photo, "_run_decoder", lambda *_: pytest.fail("reached the decoder"))
    started = time.monotonic()
    code = refused(clean_photo, HOSTILE_PHOTOS[name])
    assert code in {"chat_media_type", "chat_media_broken", "chat_media_dimensions"}
    assert time.monotonic() - started < 1
    if "bomb" in name or "wide" in name or "high" in name or name == "no size":
        assert code == "chat_media_dimensions"


def test_no_size_in_the_head_can_exceed_the_limit() -> None:
    for width, height in ((2049, 2048), (2048, 2049), (65535, 65535), (30000, 100), (15, 100), (0, 0)):
        assert refused(clean_photo, with_size(jpeg((64, 64)), width, height)) == "chat_media_dimensions"
    # The largest size that is allowed, with data for 64 x 64 only: costs a bounded amount and is not a crash.
    assert refused(clean_photo, with_size(jpeg((64, 64)), 2048, 2048)) in {None, "chat_media_broken"}


def test_the_decoder_checks_type_and_size_by_itself() -> None:
    """The second wall holds without the first."""
    for data in (saved(picture((64, 64)), "PNG"), saved(picture((64, 64)), "GIF"), b"", b"\xff\xd8", jpeg((2049, 20))):
        code, output = chat_media_photo._run_decoder(data)
        assert (code, output) == (chat_media_decoder.EXIT_BROKEN, b"")


def test_result_is_checked_after_encoding() -> None:
    source = noise_jpeg((1440, 1920), quality=83)
    assert 1_850_000 < len(source) < 2_000_000
    photo = clean_photo(source)
    assert len(photo.full) <= chat_media_decoder.MAX_FULL and len(photo.thumb) <= chat_media_photo.MAX_THUMB
    assert opened(photo.full).size == (1440, 1920)


def test_photo_that_stays_too_large_is_refused(monkeypatch) -> None:
    monkeypatch.setattr(chat_media_photo, "_run_decoder", lambda *_: (chat_media_decoder.EXIT_TOO_LARGE, b""))
    assert refused(clean_photo, jpeg()) == "chat_media_too_large"
    with pytest.raises(OverflowError):
        limit, chat_media_decoder.MAX_FULL = chat_media_decoder.MAX_FULL, 1000
        try:
            chat_media_decoder.draw(Image, jpeg())
        finally:
            chat_media_decoder.MAX_FULL = limit


@pytest.mark.parametrize("answer", ["short", "wrong size", "wrong length", "not a jpeg", "huge full"])
def test_answers_of_a_decoder_that_was_taken_over_are_not_believed(answer: str, monkeypatch) -> None:
    source = jpeg((64, 64))
    head = chat_media_decoder.HEAD
    output = {
        "short": b"abc",
        "wrong size": head.pack(65, 64, b"abc", len(source), len(source)) + source * 2,
        "wrong length": head.pack(64, 64, b"abc", len(source), len(source) + 5) + source * 2,
        "not a jpeg": head.pack(64, 64, b"abc", 30, len(source)) + b"<script>alert(1)</script>12345" + source,
        "huge full": head.pack(64, 64, b"abc", 0xFFFFFFFF, 1) + source,
    }[answer]
    monkeypatch.setattr(chat_media_photo, "_run_decoder", lambda *_: (0, output))
    assert refused(clean_photo, source)


# The process


def test_decoder_has_given_up_its_rights() -> None:
    code, open_doors = chat_media_photo._run_decoder(b"", "probe")
    assert (code, open_doors) == (0, b"none")


@pytest.mark.skipif(sys.platform != "linux", reason="seccomp and process_vm_readv exist on Linux only")
def test_probe_notices_an_open_door_on_linux(monkeypatch) -> None:
    """Without the filter a program can be started: the self-test has to see that."""
    script = (
        "import sys, os; sys.path.insert(0, sys.argv[1]); import chat_media_decoder as d; "
        "d._filter_system_calls = lambda: None; os.write(1, d.probe())"
    )
    folder = str(chat_media_photo.DECODER.parent)
    done = subprocess.run([sys.executable, "-I", "-c", script, folder], stdout=subprocess.PIPE, env={}, cwd="/", timeout=20)
    assert done.stdout != b"none"


def test_self_test_turns_photos_off_when_a_door_is_open(monkeypatch) -> None:
    monkeypatch.setattr(chat_media_photo, "_ready", True)
    for answer in ((0, b"file, connection"), (0, b""), (1, b""), (-9, b"none")):
        with monkeypatch.context() as patch:
            patch.setattr(chat_media_photo, "_run_decoder", lambda *_, answer=answer: answer)
            assert chat_media_photo.self_test() is False
            assert chat_media_photo.photo_ready() is False
    assert chat_media_photo.self_test() is True


def _run_filter(machine: str, architecture: int, number: int) -> int:
    """The part of the kernel's filter machine that the program uses."""
    program = chat_media_decoder.filter_program(machine)
    data = struct.pack("<iI", number, architecture)
    position, value = 0, 0
    while True:
        code, if_true, if_false, k = program[position]
        position += 1
        if code == 0x20:
            value = struct.unpack_from("<I", data, k)[0]
        elif code == 0x15:
            position += if_true if value == k else if_false
        else:
            assert code == 0x06
            return k


@pytest.mark.parametrize("machine, architecture", [("x86_64", 0xC000003E), ("aarch64", 0xC00000B7)])
def test_system_call_filter_allows_only_the_list(machine: str, architecture: int) -> None:
    allow, refuse, kill = 0x7FFF0000, 0x00050001, 0x80000000
    allowed = {number for number in range(1024) if _run_filter(machine, architecture, number) == allow}
    assert allowed == set(chat_media_decoder._SYSCALLS[machine][1])
    # open, openat, socket, connect, clone, fork, vfork, execve, execveat, ptrace, process_vm_readv, kill, clone3, io_uring
    forbidden = {
        "x86_64": {2, 257, 41, 42, 56, 57, 58, 59, 322, 101, 310, 62, 435, 425, 437},
        "aarch64": {56, 198, 203, 220, 221, 281, 117, 270, 129, 435, 425, 437},
    }[machine]
    assert not allowed & forbidden
    assert all(_run_filter(machine, architecture, number) == refuse for number in forbidden)
    assert _run_filter(machine, architecture, 0x40000000) == refuse  # the x32 numbers of x86_64
    assert _run_filter(machine, 0x40000003, min(allowed)) == kill  # 32 bit


def test_decoder_gets_no_environment_and_no_secrets(monkeypatch) -> None:
    monkeypatch.setenv("JWT_SECRET_KEY", "must-not-be-passed-on")
    seen = {}
    start = subprocess.Popen

    def spy(command, **options):
        seen.update(options, command=command)
        return start(command, **options)

    monkeypatch.setattr(subprocess, "Popen", spy)
    clean_photo(jpeg((64, 64)))
    assert seen["env"] == {} and seen["cwd"] == "/" and seen["close_fds"] is True
    assert seen["command"] == [sys.executable, "-I", str(chat_media_photo.DECODER)]


def test_decoder_is_killed_after_the_timeout(monkeypatch) -> None:
    started = []
    start = subprocess.Popen
    monkeypatch.setattr(chat_media_photo, "DECODER_SECONDS", 0.5)

    def hang(command, **options):
        started.append(start([sys.executable, "-I", "-c", "import time; time.sleep(60)"], **options))
        return started[-1]

    monkeypatch.setattr(subprocess, "Popen", hang)
    before = time.monotonic()
    # Larger than a pipe holds, so that writing to the hanging process blocks as well.
    assert refused(clean_photo, noise_jpeg((800, 800), 90)) == "chat_media_busy"
    assert time.monotonic() - before < 5
    assert started[0].poll() is not None


def test_output_of_the_decoder_is_bounded(monkeypatch) -> None:
    start = subprocess.Popen
    script = "import os\nwhile True: os.write(1, b'x' * 65536)"
    monkeypatch.setattr(subprocess, "Popen", lambda command, **options: start([sys.executable, "-I", "-c", script], **options))
    code, output = chat_media_photo._run_decoder(b"")
    assert code != 0 and len(output) < 2_300_000


def test_four_photos_wait_and_the_sixth_is_told_to_come_back(monkeypatch) -> None:
    go_on, results = threading.Event(), []
    real = chat_media_photo._run_decoder
    running, most = [], []

    def slow(data, *arguments):
        running.append(1)
        most.append(len(running))
        go_on.wait(10)
        try:
            return real(data, *arguments)
        finally:
            running.pop()

    monkeypatch.setattr(chat_media_photo, "_run_decoder", slow)
    source = jpeg((64, 64))
    threads = [threading.Thread(target=lambda: results.append(refused(clean_photo, source))) for _ in range(5)]
    for thread in threads:
        thread.start()
    deadline = time.monotonic() + 5
    while chat_media_photo._places._value and time.monotonic() < deadline:
        time.sleep(0.01)
    assert refused(clean_photo, source) == "chat_media_busy"
    go_on.set()
    for thread in threads:
        thread.join(20)
    assert results == [None] * 5
    assert max(most) == 1
    assert refused(clean_photo, source) is None


def test_waiting_ends_after_the_limit(monkeypatch) -> None:
    monkeypatch.setattr(chat_media_photo, "WAIT_SECONDS", 0.05)
    with chat_media_photo._drawing:
        assert refused(clean_photo, jpeg((64, 64))) == "chat_media_busy"
    assert refused(clean_photo, jpeg((64, 64))) is None


# Voice


def boxes(data: bytes, start: int = 0, end: int | None = None) -> dict[bytes, tuple[int, int]]:
    """Name -> start and end of the content, for one level of an MP4 file."""
    found, end = {}, len(data) if end is None else end
    while start < end:
        size, name = struct.unpack_from(">I4s", data, start)
        assert 8 <= size <= end - start
        found[name] = (start + 8, start + size)
        start += size
    assert start == end
    return found


def test_voice_is_put_into_a_new_file_with_the_right_length() -> None:
    source = adts(288, payload=90)
    voice = clean_voice(source)
    assert voice.duration_ms == 12288
    data = voice.audio
    top = boxes(data)
    assert list(top) == [b"ftyp", b"moov", b"mdat"]
    sound = data[slice(*top[b"mdat"])]
    assert sound == b"".join(adts_frames(source))
    movie = boxes(data, *top[b"moov"])
    track = boxes(data, *movie[b"trak"])
    media = boxes(data, *track[b"mdia"])
    rate, duration = struct.unpack_from(">II", data, media[b"mdhd"][0] + 12)
    assert (rate, duration) == (24000, 288 * 1024)
    table = boxes(data, *boxes(data, *media[b"minf"])[b"stbl"])
    assert struct.unpack_from(">II", data, table[b"stco"][0] + 4) == (1, top[b"mdat"][0])
    count = struct.unpack_from(">I", data, table[b"stsz"][0] + 8)[0]
    sizes = struct.unpack_from(f">{count}I", data, table[b"stsz"][0] + 12)
    assert sizes == (90,) * 288
    assert struct.unpack_from(">III", data, table[b"stts"][0] + 4) == (1, 288, 1024)


def test_shortest_and_longest_voice() -> None:
    assert clean_voice(adts(24)).duration_ms == 1024
    longest = clean_voice(adts(7150, payload=100))
    assert longest.duration_ms == 305066 and len(longest.audio) < 1_600_000


@pytest.mark.parametrize("name", HOSTILE_VOICES)
def test_hostile_voice_is_refused(name: str) -> None:
    code = refused(clean_voice, HOSTILE_VOICES[name])
    assert code in {"chat_media_type", "chat_media_broken", "chat_media_duration"}
    if name in {"nothing", "23 frames", "7151 frames"}:
        assert code == "chat_media_duration"


# Damage at random


def damaged(source: bytes, dice: random.Random) -> bytes:
    data = bytearray(source)
    for _ in range(dice.choice((1, 1, 2, 5, 30))):
        at = dice.randrange(len(data))
        action = dice.randrange(6)
        if action == 0:
            data[at] = dice.randrange(256)
        elif action == 1:
            data[at] ^= 1 << dice.randrange(8)
        elif action == 2:
            del data[at : at + dice.randrange(1, 200)]
        elif action == 3:
            data[at:at] = dice.randbytes(dice.randrange(1, 200))
        elif action == 4:
            data[at : at + 2] = bytes([0xFF, dice.choice((0x00, 0xC0, 0xC2, 0xC4, 0xD8, 0xD9, 0xDA, 0xDB, 0xDD, 0xE1))])
        else:
            other = dice.randrange(len(data))
            data[at : at + 50] = data[other : other + 50]
        if len(data) < 2:
            break
    return bytes(data)


def test_5000_damaged_files_cause_nothing_but_a_refusal() -> None:
    dice = random.Random(20261226)
    photo, voice = jpeg((160, 120)), adts(60, payload=40)
    passed = 0
    for _ in range(5000):
        data = damaged(photo, dice)
        if refused(clean_jpeg, data) is None:
            passed += 1
            clean = clean_jpeg(data)[0]
            assert clean_jpeg(clean)[0] == clean
        data = damaged(voice, dice)
        if refused(adts_frames, data) is None:
            assert sum(len(frame) + 7 for frame in adts_frames(data)) == len(data)
    assert passed > 100


def test_fuzz_through_the_decoder(capsys) -> None:
    """Damage in the head and the tables, the part libjpeg has to believe, all the way through."""
    seed = random.randrange(1 << 32)
    dice = random.Random(seed)
    sources = [jpeg((160, 120)), jpeg((64, 64), mode="L"), jpeg((200, 40), subsampling=0), jpeg((100, 100), restart_marker_blocks=2)]
    until, tries, drawn, codes = time.monotonic() + FUZZ_SECONDS, 0, 0, {}
    while time.monotonic() < until:
        tries += 1
        source = dice.choice(sources)
        head = source.index(b"\xff\xda") + 14
        data = damaged(source[:head], dice) + source[head:] if dice.random() < 0.7 else damaged(source, dice)
        try:
            code = refused(clean_photo, data)
        except BaseException:
            print(f"seed {seed}, try {tries}, data {data.hex()}")
            raise
        codes[code] = codes.get(code, 0) + 1
        if code is None:
            drawn += 1
            photo = clean_photo(data)
            assert opened(photo.full).size == (photo.width, photo.height)
    assert tries and set(codes) <= {None, "chat_media_type", "chat_media_broken", "chat_media_dimensions"}
    with capsys.disabled():
        print(f"\nfuzz: seed {seed}, {tries} files, {drawn} drawn, {codes}")
