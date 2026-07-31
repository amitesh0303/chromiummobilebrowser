#!/usr/bin/env bash
# Shared helpers for Nimbus build scripts. Source this, do not execute it.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

# Where the Chromium checkout and depot_tools live. Override CHROMIUM_DIR to
# put the (very large) checkout on a different disk.
CHROMIUM_DIR="${CHROMIUM_DIR:-$REPO_ROOT/.chromium}"
DEPOT_TOOLS_DIR="${DEPOT_TOOLS_DIR:-$CHROMIUM_DIR/depot_tools}"
SRC_DIR="${SRC_DIR:-$CHROMIUM_DIR/src}"
export CHROMIUM_DIR DEPOT_TOOLS_DIR SRC_DIR

# shellcheck source=../config/upstream.env
source "$REPO_ROOT/config/upstream.env"
# shellcheck source=../config/branding.env
source "$REPO_ROOT/config/branding.env"

# These are consumed by the scripts that source this file, so shellcheck cannot
# see the uses from here.
# shellcheck disable=SC2034
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_BLU=$'\033[34m'; C_DIM=$'\033[2m'; C_RST=$'\033[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_DIM=''; C_RST=''
fi

log()  { printf '%s==>%s %s\n' "$C_BLU" "$C_RST" "$*"; }
ok()   { printf '%s  ok%s %s\n' "$C_GRN" "$C_RST" "$*"; }
warn() { printf '%swarn%s %s\n' "$C_YEL" "$C_RST" "$*" >&2; }
die()  { printf '%s fail%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

add_depot_tools_to_path() {
  [[ -d "$DEPOT_TOOLS_DIR" ]] || die "depot_tools missing. Run scripts/bootstrap.sh first."
  case ":$PATH:" in
    *":$DEPOT_TOOLS_DIR:"*) ;;
    *) export PATH="$DEPOT_TOOLS_DIR:$PATH" ;;
  esac
  # depot_tools ships its own Python bootstrap; keep it from phoning home about
  # metrics on developer machines and CI alike.
  export DEPOT_TOOLS_METRICS=0
}

# Print the patch files listed in patches/series, in order, skipping comments
# and blank lines. Returns non-zero (does NOT call die) if a listed patch is
# missing.
#
# Why return instead of die: callers consume this via command substitution or
# process substitution, i.e. in a SUBSHELL. `die`/`exit` there only kills the
# subshell -- the parent carries on with a short list and happily reports
# success. That exact bug let a typo'd series entry pass verification silently.
# Returning a status lets load_series() fail in the caller's own shell.
series_patches() {
  local series="$REPO_ROOT/patches/series" line rc=0
  if [[ ! -f "$series" ]]; then
    printf 'missing patches/series\n' >&2
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    # trim surrounding whitespace
    line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -z "$line" ]] && continue
    if [[ ! -f "$REPO_ROOT/patches/$line" ]]; then
      printf 'patches/series lists a patch that does not exist: %s\n' "$line" >&2
      rc=1
      continue
    fi
    printf '%s\n' "$line"
  done < "$series"
  return $rc
}

# Every source path touched by the patch series, as repo-relative paths.
# Used to build a minimal sparse-checkout for fast verification.
# Same contract as series_patches: returns non-zero rather than dying.
series_touched_paths() {
  local out
  out="$(series_patches)" || return 1
  [[ -z "$out" ]] && return 0
  # Read the b/ side of each diff header.
  while IFS= read -r p; do
    [[ -z "$p" ]] && continue
    sed -n 's|^+++ b/\(.*\)$|\1|p' "$REPO_ROOT/patches/$p"
  done <<< "$out" | sort -u
}

# Load the series into the global arrays NIMBUS_PATCHES and NIMBUS_PATHS,
# failing in the CALLER's shell if the series is invalid or empty.
# Always use this from scripts rather than calling the two helpers directly.
load_series() {
  local patches_out paths_out
  patches_out="$(series_patches)" \
    || die "patches/series is invalid (see above). Fix it before continuing."
  [[ -n "$patches_out" ]] || die "patches/series contains no patches"
  # Populated for the caller; shellcheck cannot see the uses across files.
  # shellcheck disable=SC2034
  mapfile -t NIMBUS_PATCHES <<< "$patches_out"

  paths_out="$(series_touched_paths)" \
    || die "could not read the file list from the patch series"
  [[ -n "$paths_out" ]] \
    || die "the patch series does not touch any files -- are the patches empty or malformed?"
  # shellcheck disable=SC2034
  mapfile -t NIMBUS_PATHS <<< "$paths_out"
}
