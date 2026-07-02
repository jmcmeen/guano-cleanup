#!/usr/bin/env bash
#
# test_update_gps.sh — end-to-end test for the guano-cleanup scripts.
#
# Builds a throwaway WAV fixture tree (via tests/make_fixture.py, stdlib only),
# then exercises the real workflow: dry-run leaves files untouched, --apply
# writes coordinates, and verify confirms the round-trip. Also asserts that a
# recording under an unmapped site is skipped, not mangled.
#
# No dependency on dev-data/. Run via `make test`.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Make the venv's tools (riffy/python) discoverable if present.
[[ -d "$REPO_ROOT/.venv/bin" ]] && PATH="$REPO_ROOT/.venv/bin:$PATH"
export PATH

WORK="$(mktemp -d "${TMPDIR:-/tmp}/guano-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

DATA="$WORK/data"
SITES="$WORK/sites.csv"

pass=0
fail=0
check() {  # check <description> <exit-status-of-last-cmd>
  if [[ "$2" -eq 0 ]]; then
    printf 'ok   - %s\n' "$1"; pass=$((pass + 1))
  else
    printf 'FAIL - %s\n' "$1"; fail=$((fail + 1))
  fi
}

echo "# building fixture in $WORK"
python tests/make_fixture.py "$DATA"

cat >"$SITES" <<'CSV'
# test mapping — site_ghost is deliberately absent
site_alpha,10.1620,-83.9560
site_bravo,10.1701,-83.9612
CSV

# --- 1. dry run must not modify any file ----------------------------------
before="$(find "$DATA" -type f -name '*.wav' -exec md5sum {} + | sort)"
scripts/update-gps.sh --data-dir "$DATA" --sites "$SITES" >"$WORK/dry.out" 2>"$WORK/dry.err"
after="$(find "$DATA" -type f -name '*.wav' -exec md5sum {} + | sort)"
[[ "$before" == "$after" ]]
check "dry-run leaves all files byte-for-byte unchanged" $?

grep -q 'DRY RUN' "$WORK/dry.err"
check "dry-run announces itself" $?

# ghost site is warned about, not written
grep -q 'no site match' "$WORK/dry.err"
check "dry-run skips the unmapped site with a warning" $?

# --- 1b. seed a file with a rich pre-existing GUANO chunk -----------------
# Real recordings carry Make/Model/Serial/etc. The apply must UPDATE only the
# coordinate and preserve the rest (riffy 'set' must merge, not replace).
seed="$(find "$DATA" -path '*site_alpha*' -name '*.wav' | head -1)"
riffy set "$seed" \
  --guano 'GUANO|Version=1.0' \
  --guano 'Make=Wildlife Acoustics, Inc.' \
  --guano 'Model=Song Meter Micro' \
  --guano 'Serial=2MM02782' \
  --guano 'Loc Position=0.0 0.0' --apply >/dev/null 2>&1

# --- 2. apply must succeed ------------------------------------------------
scripts/update-gps.sh --data-dir "$DATA" --sites "$SITES" --apply --no-backup \
  >"$WORK/apply.out" 2>"$WORK/apply.err"
check "apply exits 0" $?

# apply must not clobber the pre-existing GUANO fields
seeded_guano="$(riffy inspect "$seed" --json 2>/dev/null | python -c "import sys,json;print(json.load(sys.stdin)['guano'])")"
[[ "$seeded_guano" == *"2MM02782"* && "$seeded_guano" == *"Song Meter Micro"* ]]
check "apply preserves pre-existing GUANO fields (merge, not replace)" $?

# --- 3. verify must pass for mapped files, skip the ghost -----------------
scripts/verify-gps.sh --data-dir "$DATA" --sites "$SITES" \
  >"$WORK/verify.out" 2>"$WORK/verify.err"
check "verify exits 0 (all mapped files match)" $?

alpha_passes="$(grep -c '^PASS  \[site_alpha\]' "$WORK/verify.out" || true)"
[[ "$alpha_passes" -eq 2 ]]
check "both site_alpha recordings verify PASS" $?

grep -q '^SKIP .*site_ghost' "$WORK/verify.out"
check "unmapped site recording is SKIPPED by verify" $?

# ghost file must still be a valid, unmodified WAV (no GUANO written)
ghost="$(find "$DATA" -path '*site_ghost*' -name '*.wav' | head -1)"
ghost_guano="$(python - "$ghost" <<'PY'
import sys
from riffy import read_metadata
m = read_metadata(sys.argv[1])
print("HAS_GUANO" if m.guano is not None else "", end="")
PY
)"
[[ -z "$ghost_guano" ]]
check "unmapped site file was left without GUANO metadata" $?

# --- 4. verify catches a wrong coordinate ---------------------------------
cat >"$WORK/wrong.csv" <<'CSV'
site_alpha,0.0,0.0
site_bravo,10.1701,-83.9612
CSV
if scripts/verify-gps.sh --data-dir "$DATA" --sites "$WORK/wrong.csv" \
  >"$WORK/wrong.out" 2>/dev/null; then
  wrong_status=0
else
  wrong_status=$?
fi
[[ "$wrong_status" -ne 0 ]]
check "verify fails (non-zero) when coordinates are wrong" $?

# =========================================================================
# WAMD dialect — a self-contained tree so these cases don't perturb the
# GUANO-only assertions above. Real Song Meter files carry a legacy WAMD copy
# of the coordinates (a 'wamd' chunk, or the WAMD-in-'junk' variant older
# firmware emits) alongside GUANO; --wamd corrects it, and verify now checks it.
# =========================================================================
WDATA="$WORK/wamd"
python tests/make_fixture.py "$WDATA" >/dev/null

# Helper: print a file's riffy location sources, e.g. "guano wamd".
srcs() { python - "$1" <<'PY'
import sys
from riffy import read_metadata
print(" ".join(read_metadata(sys.argv[1]).sources))
PY
}

# site_alpha file: GUANO + a stale 'wamd' copy (both wrong).
wamd_file="$(find "$WDATA" -path '*site_alpha*' -name '*.wav' | sort | head -1)"
riffy set "$wamd_file" --guano 'GUANO|Version=1.0' --guano 'Loc Position=0.0 0.0' \
  --wamd 'GPS=0.0 0.0' --apply >/dev/null 2>&1
# The other site_alpha file stays GUANO-only, to prove --wamd never injects WAMD.
guano_only="$(find "$WDATA" -path '*site_alpha*' -name '*.wav' | sort | tail -1)"
riffy set "$guano_only" --guano 'GUANO|Version=1.0' --guano 'Loc Position=0.0 0.0' \
  --apply >/dev/null 2>&1
# site_bravo file: the WAMD-in-'junk' legacy variant, no GUANO at all.
junk_file="$(find "$WDATA" -path '*site_bravo*' -name '*.wav' | head -1)"
python - "$junk_file" <<'PY'
import sys, struct
from riffy.wav import WAVParser
from riffy.metadata.wamd import WamdMetadata, VERSION_ID
p = WAVParser(sys.argv[1]); p.parse()
w = WamdMetadata(chunk_id="junk")
w.set_raw(VERSION_ID, struct.pack("<H", 1))  # leading version entry = WAMD signature
w.loc_position = (0.0, 0.0)
w.write_to_parser(p)
p.write_wav(sys.argv[1], overwrite=True)
PY

[[ "$(srcs "$wamd_file")" == *wamd* ]]
check "fixture seeded a stale GUANO+WAMD file" $?
[[ "$(srcs "$junk_file")" == *wamd* ]]
check "fixture seeded a WAMD-in-junk (legacy) file" $?

# --- 5. a GUANO-only apply leaves WAMD stale → verify must FAIL ------------
scripts/update-gps.sh --data-dir "$WDATA" --sites "$SITES" --apply --no-backup \
  >/dev/null 2>&1
if scripts/verify-gps.sh --data-dir "$WDATA" --sites "$SITES" \
  >"$WORK/wamd-stale.out" 2>/dev/null; then stale_status=0; else stale_status=$?; fi
[[ "$stale_status" -ne 0 ]]
check "verify FAILS while a stale WAMD copy remains (all-dialect check)" $?
grep -q '^FAIL  \[site_alpha\] wamd' "$WORK/wamd-stale.out"
check "verify pinpoints the stale WAMD dialect" $?

# --- 6. --wamd corrects the WAMD copy (incl. junk variant) → verify PASS ---
scripts/update-gps.sh --data-dir "$WDATA" --sites "$SITES" --wamd --apply --no-backup \
  >/dev/null 2>&1
scripts/verify-gps.sh --data-dir "$WDATA" --sites "$SITES" \
  >"$WORK/wamd-fixed.out" 2>/dev/null
check "verify PASSES after --wamd corrects every dialect" $?
grep -q '^PASS  \[site_alpha\] wamd' "$WORK/wamd-fixed.out"
check "the 'wamd' chunk copy now matches the mapping" $?
grep -q '^PASS  \[site_bravo\] wamd' "$WORK/wamd-fixed.out"
check "the WAMD-in-junk copy now matches the mapping" $?

# --- 7. --wamd must NOT inject WAMD into a GUANO-only file -----------------
[[ "$(srcs "$guano_only")" != *wamd* ]]
check "--wamd never injects a WAMD chunk into a GUANO-only file" $?

echo
echo "# results: $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
