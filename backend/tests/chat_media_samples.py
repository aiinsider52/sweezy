"""Pictures and sounds for the tests, honest and hostile. No file from outside is needed."""

from __future__ import annotations

import io
import os
import struct
import zipfile

from PIL import Image


def picture(size: tuple[int, int] = (800, 600), mode: str = "RGB") -> Image.Image:
    image = Image.linear_gradient("L").resize(size)
    return Image.merge("RGB", (image, image.transpose(Image.Transpose.ROTATE_180), image)).convert(mode)


def saved(image: Image.Image, kind: str = "JPEG", **options) -> bytes:
    out = io.BytesIO()
    image.save(out, kind, **options)
    return out.getvalue()


def jpeg(size: tuple[int, int] = (800, 600), mode: str = "RGB", **options) -> bytes:
    return saved(picture(size, mode), **{"quality": 80, **options})


def noise_jpeg(size: tuple[int, int], quality: int) -> bytes:
    return saved(Image.frombytes("RGB", size, os.urandom(size[0] * size[1] * 3)), quality=quality)


def jpeg_with_gps() -> bytes:
    exif = Image.Exif()
    exif[0x010F] = "SecretCameraMaker"
    exif[0x0112] = 6
    exif.get_ifd(0x8825).update({1: "N", 2: (47.0, 22.0, 30.0), 3: "E", 4: (8.0, 32.0, 10.0)})
    return jpeg(exif=exif, comment=b"SecretComment", icc_profile=b"SecretProfile" * 20)


def with_size(data: bytes, width: int, height: int) -> bytes:
    """The same picture claiming another size in its head: a decompression bomb."""
    at = data.index(b"\xff\xc0") + 5
    return data[:at] + struct.pack(">HH", height, width) + data[at + 4 :]


def zip_file() -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        archive.writestr("evil.html", "<script>alert(1)</script>")
    return out.getvalue()


def adts_head(length: int, *, profile: int = 1, rate: int = 6, channels: int = 1, blocks: int = 0, checksum: bool = False) -> bytes:
    size = length + 7
    return bytes(
        [
            0xFF,
            0xF0 if checksum else 0xF1,
            (profile << 6) | (rate << 2) | (channels >> 2),
            ((channels & 3) << 6) | (size >> 11),
            (size >> 3) & 0xFF,
            ((size & 7) << 5) | 0x1F,
            0xFC | blocks,
        ]
    )


def adts(frames: int = 288, payload: int = 90, **head) -> bytes:
    """288 frames are 12.288 seconds. The sound inside is noise: the server does not decode it."""
    return b"".join(adts_head(payload, **head) + bytes([index % 32]) * payload for index in range(frames))


HOSTILE_PHOTOS: dict[str, bytes] = {
    "nothing": b"",
    "one byte": b"\xff",
    "only the start": b"\xff\xd8",
    "start and end": b"\xff\xd8\xff\xd9",
    "text": b"just some words",
    "html": b"<!DOCTYPE html><script>alert(1)</script>",
    "svg": b'<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1)"/>',
    "pdf": b"%PDF-1.7\n1 0 obj<</OpenAction<</S/JavaScript/JS(app.alert(1))>>>>",
    "php": b"<?php system($_GET['c']); ?>",
    "elf": b"\x7fELF\x02\x01\x01" + b"\0" * 64,
    "mach-o": b"\xcf\xfa\xed\xfe" + b"\0" * 64,
    "zip": zip_file(),
    "heic": struct.pack(">I", 24) + b"ftypheic" + b"\0" * 12,
    "png": saved(picture((64, 64)), "PNG"),
    "png with a jpeg behind": saved(picture((64, 64)), "PNG") + jpeg((64, 64)),
    "webp": saved(picture((64, 64)), "WEBP"),
    "gif": saved(picture((64, 64)), "GIF"),
    "gif with 200 frames": saved(
        Image.new("P", (32, 32), 0), "GIF", save_all=True,
        append_images=[Image.new("P", (32, 32), index % 255) for index in range(1, 200)], duration=10,
    ),
    "webp with many frames": saved(
        Image.new("RGB", (32, 32)), "WEBP", save_all=True,
        append_images=[Image.new("RGB", (32, 32), (index, 0, 0)) for index in range(1, 60)],
    ),
    "tiff": saved(picture((64, 64)), "TIFF"),
    "bmp": saved(picture((64, 64)), "BMP"),
    "progressive jpeg": jpeg(progressive=True),
    "cmyk jpeg": jpeg(mode="CMYK"),
    "12 bit jpeg": jpeg().replace(b"\xff\xc0\x00\x11\x08", b"\xff\xc0\x00\x11\x0c", 1),
    "lossless jpeg": jpeg().replace(b"\xff\xc0", b"\xff\xc3", 1),
    "arithmetic jpeg": jpeg().replace(b"\xff\xc0", b"\xff\xc9", 1),
    "two scans": jpeg()[:-2] + b"\xff\xda\x00\x0c\x03\x01\x00\x02\x11\x03\x11\x00\x3f\x00" + b"\0" * 20 + b"\xff\xd9",
    "two heads": jpeg()[:-2].replace(b"\xff\xda", with_size(jpeg((64, 64)), 64, 64)[2:200] + b"\xff\xda", 1) + b"\xff\xd9",
    "bomb 65535 x 65535": with_size(jpeg((64, 64)), 65535, 65535),
    "bomb 65535 x 16": with_size(jpeg((64, 64)), 65535, 16),
    "no size": with_size(jpeg((64, 64)), 0, 0),
    "2049 wide": jpeg((2049, 64)),
    "15 high": jpeg((64, 15)),
    "cut in half": jpeg()[: len(jpeg()) // 2],
    "cut in the head": jpeg()[:300],
    "cut before the end mark": jpeg()[:-2],
    "endless small segments": b"\xff\xd8" + b"\xff\xe0\x00\x02" * 450_000,
    "segment without length": b"\xff\xd8\xff\xe0\x00\x00" + jpeg()[2:],
}

HOSTILE_VOICES: dict[str, bytes] = {
    "nothing": b"",
    "one byte": b"\xff",
    "m4a": struct.pack(">I", 24) + b"ftypM4A " + b"\0" * 4000,
    "mp3": b"ID3\x04\x00\x00" + b"\xff\xfb\x90\x00" * 1000,
    "wav": b"RIFF\x24\x00\x00\x00WAVEfmt " + b"\0" * 4000,
    "ogg": b"OggS" + b"\0" * 4000,
    "html": b"<script>alert(1)</script>" * 100,
    "44.1 kHz": adts(rate=4),
    "stereo": adts(channels=2),
    "eight channels": adts(channels=7),
    "channels hidden in the stream": adts(channels=0),
    "AAC Main": adts(profile=0),
    "AAC LTP": adts(profile=3),
    "with checksum": adts(checksum=True),
    "two blocks per frame": adts(blocks=1),
    "rubbish at the end": adts() + b"<script>alert(1)</script>",
    "rubbish at the start": b"\0" + adts(),
    "jpeg behind the sound": adts() + jpeg((64, 64)),
    "cut": adts()[:-10],
    "frame too long": adts(payload=769),
    "frame without sound": adts_head(0) * 100,
    "23 frames": adts(23),
    "7151 frames": adts(7151, payload=20),
}
