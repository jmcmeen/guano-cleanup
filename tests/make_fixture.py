#!/usr/bin/env python3
"""Generate a self-contained WAV fixture tree for the guano-cleanup tests.

Uses only the standard library (`wave`) — no riffy, no network, and crucially
no dependency on `dev-data/`. Produces a directory tree shaped like real
Wildlife Acoustics output:

    <root>/<project>/wav/<site>/<date-range>/Data/*.wav

Two mapped sites (site_alpha, site_bravo) plus one unmapped site
(site_ghost) so the tests can exercise the "skip unknown site" path.

Usage:  make_fixture.py <root-dir>
"""

from __future__ import annotations

import struct
import sys
import wave
from pathlib import Path

PROJECT = "my_project"
RANGE = "07162024_07222024"

# (site, [recording basenames]).  site_ghost is intentionally NOT in the
# test mapping, so update/verify must skip it.
LAYOUT = {
    "site_alpha": ["FROG-1_20240716_113523.wav", "FROG-1_20240716_123502.wav"],
    "site_bravo": ["FROG-2_20240716_125157.wav"],
    "site_ghost": ["FROG-9_20240716_090000.wav"],
}


def write_silent_wav(path: Path) -> None:
    """Write a tiny valid mono PCM WAV (no metadata chunks)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(44100)
        w.writeframes(struct.pack("<128h", *([0] * 128)))


def build(root: Path) -> int:
    count = 0
    for site, names in LAYOUT.items():
        for name in names:
            wav = root / PROJECT / "wav" / site / RANGE / "Data" / name
            write_silent_wav(wav)
            count += 1
    return count


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    root = Path(sys.argv[1])
    n = build(root)
    print(f"wrote {n} wav file(s) under {root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
