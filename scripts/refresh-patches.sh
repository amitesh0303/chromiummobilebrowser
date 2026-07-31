#!/usr/bin/env bash
#
# Regenerate a patch from the current state of the Chromium checkout, keeping
# its existing documentation header.
#
# This is the workflow for developing or rebasing a patch:
#
#   1. scripts/apply-patches.sh                     apply the current series
#   2. edit files under .chromium/src/ directly
#   3. scripts/build.sh mobile-arm64                confirm it compiles + works
#   4. scripts/refresh-patches.sh 0002-nimbus-mobile-ui-defaults.patch
#                                                   fold your edits back in
#   5. scripts/verify-patches.sh                    confirm the series is clean
#
# By default the patch is regenerated from exactly the files it already touches,
# so it keeps its scope. Pass explicit paths to change that scope (e.g. when a
# patch grows to cover a new file).
#
# Usage:
#   scripts/refresh-patches.sh <patch-file> [src-relative-path ...]

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PATCH_NAME="${1:-}"
[[ -n "$PATCH_NAME" ]] || die "usage: scripts/refresh-patches.sh <patch-file> [path ...]"
shift || true

PATCH_PATH="$REPO_ROOT/patches/$PATCH_NAME"
[[ -f "$PATCH_PATH" ]] || die "no such patch: $PATCH_PATH"
[[ -d "$SRC_DIR/.git" ]] || die "no Chromium checkout at $SRC_DIR"

# Scope: explicit args, else the paths the patch currently touches.
if [[ $# -gt 0 ]]; then
  PATHS=("$@")
else
  mapfile -t PATHS < <(sed -n 's|^+++ b/\(.*\)$|\1|p' "$PATCH_PATH" | sort -u)
fi
[[ ${#PATHS[@]} -gt 0 ]] || die "could not determine which files to diff for $PATCH_NAME"

log "Regenerating $PATCH_NAME from ${#PATHS[@]} file(s)"
printf '%s    %s%s\n' "$C_DIM" "$(printf '%s ' "${PATHS[@]}")" "$C_RST"

NEW_DIFF="$(git -C "$SRC_DIR" diff -- "${PATHS[@]}")"
if [[ -z "$NEW_DIFF" ]]; then
  die "the checkout has no changes in those files, so the patch would be empty.
       Did you forget scripts/apply-patches.sh, or are your edits elsewhere?"
fi

# Preserve everything above the first diff hunk as the header.
HEADER="$(sed '/^diff --git /,$d' "$PATCH_PATH")"
if [[ -z "$HEADER" ]]; then
  warn "$PATCH_NAME had no header text; the regenerated patch will have none either"
fi

# Guard the invariant that bit us once already: a header line beginning with
# '--- ' is parsed by git-apply as a file marker and silently corrupts the patch.
if printf '%s\n' "$HEADER" | grep -qE '^--- '; then
  die "the existing header of $PATCH_NAME contains a line starting with '--- '.
       git apply would misread it as a diff file marker. Use '===' for section
       rules instead, then re-run."
fi

TMP="$(mktemp)"
{
  [[ -n "$HEADER" ]] && printf '%s\n' "$HEADER"
  printf '%s\n' "$NEW_DIFF"
} > "$TMP"
mv "$TMP" "$PATCH_PATH"

ok "wrote $PATCH_NAME"
git -C "$SRC_DIR" --no-pager diff --stat -- "${PATHS[@]}" | sed 's/^/    /'
echo
log "Now run: scripts/verify-patches.sh"
