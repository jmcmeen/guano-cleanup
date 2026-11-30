# guano-cleanup

Batch-correct the **GPS coordinates in the GUANO metadata** of Wildlife
Acoustics WAV recordings, driven by a simple site → coordinate mapping file.

Built on [**riffy**](https://github.com/jmcmeen/riffy) (pinned to `v0.4.0`), a
pure-Python RIFF/WAV metadata library. It corrects the canonical **GUANO**
field, and — with `--wamd` — the legacy **WAMD** copy that older Wildlife
Acoustics recordings also carry.

> **The story**
>
> A set of recorders (Song Meter family) sync their GPS position from a paired
> mobile device. On one deployment the phone's location services were stale, so
> **every** recording got stamped with the **wrong** coordinates. The audio is
> fine; only the location tag is wrong. Rather than hand-edit hundreds of files,
> this repo maps the *correct*, known coordinates to each site and rewrites the
> GUANO `Loc Position` field in bulk — safely, with a dry run first.
>


---

## How it works

Recordings are assumed to live in a per-site tree. The exact depth is flexible;
what matters is that **the site's directory name appears somewhere in each file's
path**:

```text
<project>/.../<site>/<date-range>/Data/<recording>.wav
```

You provide a CSV mapping each site directory name to its true coordinates. The
scripts recurse the tree, match every `.wav` to its site by path segment, and
write `Loc Position = "<lat> <lon>"` into the GUANO chunk via riffy.

- **Dry run by default.** Nothing is written until you pass `--apply`.
- **Backups on** by default when applying (`riffy --backup` leaves a `.bak`).
- **File-driven.** Sites and coordinates live in a config file, not in the code.
- **Unknown sites are skipped**, never guessed.
- **Legacy WAMD too**, with `--wamd` — corrected only on files that already
  carry it, never injected into a GUANO-only file (see below).

---

## Setup

Requires [`uv`](https://docs.astral.sh/uv/) and Python ≥ 3.11 (riffy 0.4 needs it).

```bash
make setup      # creates .venv and installs riffy==0.4.0
```

---

## The mapping file

Copy the example and fill in your real coordinates (decimal degrees, WGS84):

```bash
cp sites.example.csv sites.csv
```

```csv
# site,latitude,longitude
my-site-1,12.3450,-45.6780
my-site-2,12.3510,-45.6832
```

`site` must exactly match a directory name in your data tree. Blank lines and
`#` comments are ignored.

---

## Usage

Point the tools at your data root and mapping file. `DATA_DIR` is your data;
it is **not** part of this repo.

```bash
# 1. Preview every change without touching a file
make dry-run DATA_DIR=/path/to/project SITES=sites.csv

# 2. Write the coordinates (keeps a .bak per file)
make apply   DATA_DIR=/path/to/project SITES=sites.csv

# 3. Read the metadata back and confirm it matches the mapping
make verify  DATA_DIR=/path/to/project SITES=sites.csv
```

Or call the scripts directly. They need `riffy` and `python` on `PATH`, so run
them from an activated venv (`source .venv/bin/activate`) or via `make`:

```bash
scripts/update-gps.sh --data-dir DIR --sites sites.csv                 # dry run
scripts/update-gps.sh --data-dir DIR --sites sites.csv --apply         # write GUANO
scripts/update-gps.sh --data-dir DIR --sites sites.csv --apply --wamd  # + legacy WAMD
scripts/verify-gps.sh --data-dir DIR --sites sites.csv                 # check all dialects
```

The Make targets take `WAMD=1` to pass `--wamd` through:

```bash
make apply DATA_DIR=/path/to/project SITES=sites.csv WAMD=1
```

Flags: `--wamd` (also correct the legacy WAMD copy where present), `--no-backup`
(skip `.bak`), `--force-rf64` (large-file form for recordings > 4 GB),
`--tolerance DEG` (verify's float comparison window).

### Example run

```text
$ make dry-run DATA_DIR=~/my_data_dir SITES=sites.csv WAMD=1
[info]  loaded 2 site(s) from sites.csv
[info]  DRY RUN — no files will be modified (pass --apply to write)
[info]  WAMD mode — also correcting the legacy WAMD copy where present
[my-site-2] GUANO+WAMD .../07162024_07222024/Data/REC-1_20240716_123502.wav -> 12.3510 -45.6832
[dry-run] .../REC-1_20240716_123502.wav
    guano GUANO|Version = '1.0'
    guano Loc Position = '12.3510 -45.6832'
    wamd GPS = '12.3510 -45.6832'
...
[info]  summary: 3 wav file(s) | 3 processed | 0 skipped | 0 error(s)
```

---

## Testing

A self-contained harness generates tiny WAV fixtures with the standard library
(no real audio, no `dev-data/`) and runs the whole dry-run → apply → verify
loop, including the "unknown site is skipped" case and the full WAMD path
(a stale `wamd` copy and a WAMD-in-`junk` file are seeded, `verify` catches the
stale copy, `--wamd` corrects both, and the never-inject-WAMD gate is asserted):

```bash
make test
```

`make lint` runs `shellcheck` if it is installed.

---

## Legacy WAMD

riffy always corrects **GUANO** (the modern, canonical location field). Some
Wildlife Acoustics recordings *also* carry a legacy **WAMD** copy of the
coordinates — either a `wamd` chunk or the WAMD-in-`junk` variant older firmware
emits. Since riffy `0.3.1` added WAMD read/write, this tool can correct that copy
too:

- Pass **`--wamd`** (or `make … WAMD=1`) and each file's WAMD copy is corrected
  in the *same* write as GUANO — but **only on files that already carry it**. A
  GUANO-only file is never given a WAMD chunk it didn't have, matching the
  "skip, never guess" rule.
- **`verify` always checks every dialect a file carries.** A stale WAMD copy
  left behind by a plain (GUANO-only) `apply` is reported as a **failure** — so
  a dual-dialect file only passes once you re-run with `--wamd`. That is honest
  signal that a coordinate is still wrong somewhere in the file, not a
  regression.

---

## Layout

```text
scripts/
  lib.sh            # shared helpers: logging, CSV mapping, path->site, per-dialect riffy I/O
  update-gps.sh     # main tool — dry run by default, --apply to write, --wamd for the legacy copy
  verify-gps.sh     # reads metadata back and checks every dialect against the mapping
tests/
  make_fixture.py   # stdlib-only WAV fixture generator
  test_update_gps.sh# end-to-end test harness
sites.example.csv   # copy to sites.csv and edit
Makefile            # uv-based aliases (setup / dry-run / apply / verify / test)
requirements.txt    # riffy==0.4.0
```
