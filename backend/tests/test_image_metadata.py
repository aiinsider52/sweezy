"""Uploaded pictures lose the place and the device, and stay the same picture."""

from __future__ import annotations

import random
from io import BytesIO

import pytest
from PIL import Image, ImageCms, PngImagePlugin

from backend.app.services.image_metadata import BrokenImage, strip_metadata

SECRETS = (b"Secret Phone", b"2026:12:26", b"private note")


def _picture() -> Image.Image:
    noise = random.Random(7)
    image = Image.new("RGB", (64, 40))
    image.putdata([(noise.randrange(256), x % 256, 120) for x in range(64 * 40)])
    return image


def _exif(orientation: int) -> Image.Exif:
    exif = Image.Exif()
    exif[0x0110] = "Secret Phone"
    exif[0x0132] = "2026:12:26 10:00:00"
    exif[0x0112] = orientation
    exif.get_ifd(0x8825).update({1: "N", 2: (47.0, 22.0, 36.0), 3: "E", 4: (8.0, 32.0, 24.0)})
    return exif


def _file(kind: str, **options) -> bytes:
    out = BytesIO()
    _picture().save(out, kind, **options)
    return out.getvalue()


def _open(data: bytes) -> Image.Image:
    image = Image.open(BytesIO(data))
    image.load()
    return image


@pytest.mark.parametrize("progressive", [False, True])
@pytest.mark.parametrize("orientation", [1, 6])
def test_jpeg_loses_the_place_and_keeps_the_picture(progressive: bool, orientation: int) -> None:
    profile = ImageCms.ImageCmsProfile(ImageCms.createProfile("sRGB")).tobytes()
    before = _file(
        "JPEG", exif=_exif(orientation), comment=b"private note", icc_profile=profile, progressive=progressive, quality=90
    ) + b"private note behind the end"
    assert Image.open(BytesIO(before)).getexif().get_ifd(0x8825)
    after = strip_metadata(before, "image/jpeg")
    assert not any(secret in after for secret in SECRETS)
    image = _open(after)
    assert dict(image.getexif()) == ({} if orientation == 1 else {0x0112: 6})
    assert not image.getexif().get_ifd(0x8825)
    assert image.info["icc_profile"] == profile
    assert image.tobytes() == _open(before).tobytes()
    assert strip_metadata(after, "image/jpeg") == after


def test_png_and_webp_lose_their_notes() -> None:
    notes = PngImagePlugin.PngInfo()
    notes.add_text("Comment", "private note")
    notes.add_itxt("XML:com.adobe.xmp", "private note")
    xmp = b"<x>private note</x>"
    for content_type, before in (
        ("image/png", _file("PNG", pnginfo=notes, exif=_exif(1)) + b"private note"),
        ("image/webp", _file("WEBP", exif=_exif(1), xmp=xmp, lossless=True)),
        ("image/webp", _file("WEBP", exif=_exif(1), xmp=xmp, quality=80)),
        ("image/webp", _file("WEBP", quality=80)),
    ):
        after = strip_metadata(before, content_type)
        assert not any(secret in after for secret in SECRETS)
        image = _open(after)
        assert not dict(image.getexif())
        assert "xmp" not in image.info
        assert image.tobytes() == _open(before).tobytes()


def test_broken_files_are_refused_and_never_hang() -> None:
    files = {
        "image/jpeg": _file("JPEG", exif=_exif(6)),
        "image/png": _file("PNG"),
        "image/webp": _file("WEBP", exif=_exif(1)),
    }
    noise = random.Random(11)
    for content_type, good in files.items():
        for wrong in (b"", good[:4], good[: len(good) // 2], b"\xff\xd8\xffpayload", b"\xff\xd8\xff\xd9"):
            with pytest.raises(BrokenImage):
                strip_metadata(wrong, content_type)
        for _ in range(1500):
            damaged = bytearray(good)
            for _ in range(noise.randrange(1, 6)):
                damaged[noise.randrange(len(damaged))] = noise.randrange(256)
            try:
                strip_metadata(bytes(damaged[: noise.randrange(1, len(damaged) + 1)]), content_type)
            except BrokenImage:
                pass
    with pytest.raises(BrokenImage):
        strip_metadata(files["image/png"], "image/gif")
