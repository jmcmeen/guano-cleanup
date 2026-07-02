# shellcheck shell=bash
#
# lib.sh — shared helpers for the guano-cleanup scripts.
#
# Sourced by update-gps.sh and verify-gps.sh. Provides logging, the file-driven
# site->coordinate mapping, path->site resolution, and small riffy wrappers.
#
# Requires bash 4+ (associative arrays).

# ---- logging (all to stderr, so stdout stays machine-parseable) ----------
log_info()  { printf '[info]  %s\n' "$*" >&2; }
log_warn()  { printf '[warn]  %s\n' "$*" >&2; }
log_error() { printf '[error] %s\n' "$*" >&2; }

# ---- preconditions -------------------------------------------------------
# require_cmd <name> [install hint]
require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log_error "'$1' not found on PATH. ${2:-}"
    return 1
  fi
}

# ---- site mapping --------------------------------------------------------
# SITE_COORDS[<site>]="<lat> <lon>"  (space-separated, GUANO 'Loc Position' form)
declare -gA SITE_COORDS=()

# load_sites <csv>
# Parse `site,latitude,longitude`. Blank lines and `#` comments are ignored.
load_sites() {
  local csv="$1" line site lat lon lineno=0
  [[ -f "$csv" ]] || { log_error "sites file not found: $csv"; return 1; }
  SITE_COORDS=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$((lineno + 1))
    line="${line%%$'\r'}"                       # tolerate CRLF
    [[ -z "${line//[[:space:]]/}" ]] && continue  # blank
    [[ "${line#"${line%%[![:space:]]*}"}" == \#* ]] && continue  # comment
    IFS=, read -r site lat lon _ <<<"$line"
    site="$(printf '%s' "$site" | xargs)"        # trim
    lat="$(printf '%s' "$lat" | xargs)"
    lon="$(printf '%s' "$lon" | xargs)"
    if [[ -z "$site" || -z "$lat" || -z "$lon" ]]; then
      log_warn "$csv:$lineno: expected 'site,latitude,longitude' — skipping"
      continue
    fi
    if ! _is_number "$lat" || ! _is_number "$lon"; then
      log_warn "$csv:$lineno: non-numeric coordinate for '$site' — skipping"
      continue
    fi
    if [[ -n "${SITE_COORDS[$site]:-}" ]]; then
      log_warn "$csv:$lineno: duplicate site '$site' — keeping first definition"
      continue
    fi
    SITE_COORDS[$site]="$lat $lon"
  done <"$csv"
  if [[ ${#SITE_COORDS[@]} -eq 0 ]]; then
    log_error "no valid site rows loaded from $csv"
    return 1
  fi
  log_info "loaded ${#SITE_COORDS[@]} site(s) from $csv"
}

_is_number() {
  [[ "$1" =~ ^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)$ ]]
}

# site_for_path <path>
# Echo the site key whose name exactly matches a directory component of <path>.
# Empty output if none match; empty + warning if two *different* sites match.
site_for_path() {
  local path="$1" seg match="" ambiguous=0
  local IFS='/'
  # shellcheck disable=SC2206  # deliberate word-split on '/'
  local -a segs=($path)
  for seg in "${segs[@]}"; do
    [[ -z "$seg" ]] && continue   # skip empty segments (e.g. an absolute path's leading '/')
    if [[ -n "${SITE_COORDS[$seg]:-}" ]]; then
      if [[ -n "$match" && "$seg" != "$match" ]]; then
        ambiguous=1
      fi
      match="$seg"
    fi
  done
  if (( ambiguous )); then
    log_warn "path matches multiple sites, skipping: $path"
    return 0
  fi
  printf '%s' "$match"
}

# ---- file discovery ------------------------------------------------------
# find_wavs <dir>  — print NUL-delimited *.wav paths (case-insensitive).
find_wavs() {
  find "$1" -type f -iname '*.wav' -print0
}

# ---- riffy read helpers --------------------------------------------------
# Location dialects riffy can parse a coordinate out of, canonical first. Each
# is a RecordingMetadata attribute exposing a `loc_position` (lat, lon) tuple.
LOC_DIALECTS=(guano wamd)

# riffy_read_locs <wav>
# Print one "<dialect> <lat> <lon>" line per location dialect present in the
# file (e.g. GUANO and the legacy WAMD copy). No output if a file carries no
# coordinate in any dialect. Non-zero exit only if the file is unreadable.
riffy_read_locs() {
  python - "$1" "${LOC_DIALECTS[@]}" <<'PY'
import sys
from riffy import read_metadata
path, dialects = sys.argv[1], sys.argv[2:]
try:
    m = read_metadata(path)
except Exception as exc:  # unreadable / not a wav
    print(f"__error__ {exc}", file=sys.stderr)
    sys.exit(3)
for name in dialects:
    src = getattr(m, name, None)
    if src is None:
        continue
    loc = getattr(src, "loc_position", None)
    if loc and None not in loc:
        print(f"{name} {loc[0]} {loc[1]}")
PY
}

# riffy_has_wamd <wav>  — exit 0 if the file carries a WAMD (or WAMD-in-junk)
# chunk, so callers can correct that legacy dialect only where it exists and
# never inject it into a GUANO-only file.
riffy_has_wamd() {
  python - "$1" <<'PY'
import sys
from riffy import read_metadata
try:
    m = read_metadata(sys.argv[1])
except Exception:
    sys.exit(2)
sys.exit(0 if "wamd" in m.sources else 1)
PY
}
