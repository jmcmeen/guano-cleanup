#!/usr/bin/env bash
#
# update-gps.sh — stamp the correct GUANO GPS coordinates onto every WAV file,
# based on a file-driven site->coordinate mapping.
#
# Walks a data tree, resolves each recording's site from its path, and writes
# the site's coordinates into the GUANO 'Loc Position' field via riffy.
#
# With --wamd, files that already carry a legacy Wildlife Acoustics WAMD copy
# of the coordinates (a 'wamd' chunk, or the WAMD-in-'junk' variant older
# firmware emits) get that copy corrected in the same write. WAMD is only ever
# corrected where it already exists — never injected into a GUANO-only file.
#
# DRY RUN by default. Pass --apply to actually write (backups on unless
# --no-backup). See README.md for the data-layout and mapping-file conventions.
#
# Usage:
#   update-gps.sh --data-dir DIR --sites FILE [--apply] [--wamd] [--no-backup] [--force-rf64]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"

# GUANO spec version — required by riffy when creating a GUANO chunk from
# scratch, and harmless (and correct) for files that already carry one.
GUANO_VERSION="1.0"

usage() {
  sed -n '3,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

main() {
  local data_dir="" sites="" apply=0 backup=1 force_rf64=0 wamd=0

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --data-dir)   data_dir="${2:-}"; shift 2 ;;
      --sites)      sites="${2:-}"; shift 2 ;;
      --apply)      apply=1; shift ;;
      --wamd)       wamd=1; shift ;;
      --no-backup)  backup=0; shift ;;
      --force-rf64) force_rf64=1; shift ;;
      -h|--help)    usage 0 ;;
      *) log_error "unknown argument: $1"; usage 2 ;;
    esac
  done

  [[ -n "$data_dir" ]] || { log_error "--data-dir is required"; usage 2; }
  [[ -n "$sites"    ]] || { log_error "--sites is required";    usage 2; }
  [[ -d "$data_dir" ]] || { log_error "data dir not found: $data_dir"; exit 2; }

  require_cmd riffy "Run 'make setup' (or 'uv pip install -r requirements.txt')." || exit 2
  require_cmd python || exit 2
  load_sites "$sites"

  if (( apply )); then
    log_info "APPLY mode — writing changes (backup=$([[ $backup -eq 1 ]] && echo on || echo off))"
  else
    log_info "DRY RUN — no files will be modified (pass --apply to write)"
  fi
  (( wamd )) && log_info "WAMD mode — also correcting the legacy WAMD copy where present"

  local total=0 updated=0 skipped=0 errors=0
  local wav site coords lat lon dialects
  while IFS= read -r -d '' wav; do
    total=$((total + 1))
    site="$(site_for_path "$wav")"
    if [[ -z "$site" ]]; then
      log_warn "no site match, skipping: $wav"
      skipped=$((skipped + 1))
      continue
    fi
    coords="${SITE_COORDS[$site]}"
    read -r lat lon <<<"$coords"

    local -a cmd=(riffy set "$wav"
      --guano "GUANO|Version=$GUANO_VERSION"
      --guano "Loc Position=$lat $lon")
    # Correct the legacy WAMD coordinate in the same write, but only for files
    # that already carry it — never inject a WAMD chunk into a GUANO-only file.
    dialects="GUANO"
    if (( wamd )) && riffy_has_wamd "$wav"; then
      cmd+=(--wamd "GPS=$lat $lon")
      dialects="GUANO+WAMD"
    fi
    (( force_rf64 )) && cmd+=(--force-rf64)
    if (( apply )); then
      cmd+=(--apply)
      (( backup )) && cmd+=(--backup)
    fi

    printf '%-8s %-10s %s -> %s %s\n' "[$site]" "$dialects" "$wav" "$lat" "$lon"
    if "${cmd[@]}"; then
      updated=$((updated + 1))
    else
      log_error "riffy failed on: $wav"
      errors=$((errors + 1))
    fi
  done < <(find_wavs "$data_dir")

  echo
  log_info "summary: $total wav file(s) | $updated processed | $skipped skipped | $errors error(s)"
  (( apply )) || log_info "this was a DRY RUN — re-run with --apply to write"
  (( errors == 0 ))
}

main "$@"
