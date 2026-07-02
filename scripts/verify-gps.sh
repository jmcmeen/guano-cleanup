#!/usr/bin/env bash
#
# verify-gps.sh — confirm that each WAV file's coordinates match the expected
# coordinates for its site, in *every* location dialect the file carries.
#
# Reads each parsed 'Loc Position' back through riffy — GUANO and the legacy
# Wildlife Acoustics WAMD copy — and compares each to the site->coordinate
# mapping within a small floating-point tolerance. A file passes only if every
# dialect it carries agrees; a stale WAMD copy left behind by a GUANO-only fix
# is therefore reported as a failure. Exits non-zero if any mapped file fails.
#
# Usage:
#   verify-gps.sh --data-dir DIR --sites FILE [--tolerance DEG]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  sed -n '3,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# _close <a> <b> <tol>  — 0 (true) if |a-b| <= tol
_close() {
  awk -v a="$1" -v b="$2" -v t="$3" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(d <= t) }'
}

main() {
  local data_dir="" sites="" tol="0.00001"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --data-dir)  data_dir="${2:-}"; shift 2 ;;
      --sites)     sites="${2:-}"; shift 2 ;;
      --tolerance) tol="${2:-}"; shift 2 ;;
      -h|--help)   usage 0 ;;
      *) log_error "unknown argument: $1"; usage 2 ;;
    esac
  done

  [[ -n "$data_dir" ]] || { log_error "--data-dir is required"; usage 2; }
  [[ -n "$sites"    ]] || { log_error "--sites is required";    usage 2; }
  [[ -d "$data_dir" ]] || { log_error "data dir not found: $data_dir"; exit 2; }

  require_cmd riffy "Run 'make setup' first." || exit 2
  require_cmd python || exit 2
  load_sites "$sites"

  local total=0 passed=0 failed=0 skipped=0
  local wav site elat elon line dialect alat alon file_ok
  local -a locs
  while IFS= read -r -d '' wav; do
    total=$((total + 1))
    site="$(site_for_path "$wav")"
    if [[ -z "$site" ]]; then
      printf 'SKIP  %-8s %-6s %s (no site match)\n' "-" "-" "$wav"
      skipped=$((skipped + 1))
      continue
    fi
    read -r elat elon <<<"${SITE_COORDS[$site]}"

    mapfile -t locs < <(riffy_read_locs "$wav" || true)
    if [[ ${#locs[@]} -eq 0 ]]; then
      printf 'FAIL  %-8s %-6s %s (no location metadata found)\n' "[$site]" "-" "$wav"
      failed=$((failed + 1))
      continue
    fi

    # A file passes only if *every* dialect it carries agrees with the mapping.
    file_ok=1
    for line in "${locs[@]}"; do
      read -r dialect alat alon <<<"$line"
      if _close "$alat" "$elat" "$tol" && _close "$alon" "$elon" "$tol"; then
        printf 'PASS  %-8s %-6s %s (%s %s)\n' "[$site]" "$dialect" "$wav" "$alat" "$alon"
      else
        printf 'FAIL  %-8s %-6s %s (expected %s %s, got %s %s)\n' \
          "[$site]" "$dialect" "$wav" "$elat" "$elon" "$alat" "$alon"
        file_ok=0
      fi
    done
    if (( file_ok )); then
      passed=$((passed + 1))
    else
      failed=$((failed + 1))
    fi
  done < <(find_wavs "$data_dir")

  echo
  log_info "verify: $total file(s) | $passed passed | $failed failed | $skipped skipped"
  (( failed == 0 ))
}

main "$@"
