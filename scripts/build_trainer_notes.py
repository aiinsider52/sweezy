#!/usr/bin/env python3
"""Renders the ten notes of the speaking trainer: a soft wooden bar, 0.35 s, mono, AAC.

The sound is made only from sine waves here, so nobody else holds rights to it.
Usage (macOS): python3 scripts/build_trainer_notes.py
"""
import array
import math
import pathlib
import subprocess
import tempfile
import wave

RATE = 44_100
LENGTH = 0.35
# C4 D4 E4 G4 A4 C5 D5 E5 G5 C6, as MIDI numbers. Any two neighbours sound good together.
TUNE = [60, 62, 64, 67, 69, 72, 74, 76, 79, 84]
# Partials of a tuned wooden bar: factor, loudness, seconds until it has faded to a third.
PARTIALS = [(1.0, 1.0, 0.085), (3.93, 0.22, 0.03), (9.2, 0.05, 0.012)]
OUT = pathlib.Path(__file__).resolve().parent.parent / "sweezy/sweezy/Resources/Sounds"


def note(midi: int) -> array.array:
    pitch = 440 * 2 ** ((midi - 69) / 12)
    samples = []
    for index in range(int(RATE * LENGTH)):
        t = index / RATE
        value = sum(loud * math.exp(-t / fade) * math.sin(2 * math.pi * pitch * factor * t) for factor, loud, fade in PARTIALS)
        attack = min(t / 0.004, 1)
        tail = min((LENGTH - t) / 0.06, 1)
        samples.append(value * attack * tail)
    peak = max(abs(value) for value in samples)
    return array.array("h", [int(value / peak * 0.8 * 32_767) for value in samples])


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as folder:
        for index, midi in enumerate(TUNE):
            raw = pathlib.Path(folder) / f"{index}.wav"
            with wave.open(str(raw), "wb") as file:
                file.setnchannels(1)
                file.setsampwidth(2)
                file.setframerate(RATE)
                file.writeframes(note(midi).tobytes())
            target = OUT / f"trainer-note-{index}.m4a"
            subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "64000", str(raw), str(target)], check=True)
            print(target.name, target.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
