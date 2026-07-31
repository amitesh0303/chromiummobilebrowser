#!/usr/bin/env bash
#
# Apply patches/series to the Chromium checkout.
#
# Idempotent: records what it applied in .nimbus-applied at the top of the
# checkout, and refuses to double-apply. Use --reset to return the checkout to
# pristine upstream first.
#
# Usage:
#   scripts/apply-patches.sh            # apply series (fails if already applied)
#   scripts/apply-patches.sh --reset    # revert to pristine upstream, then apply
#   scripts/apply-patches.sh --revert   # revert to pristine upstream only

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ -d "$SRC_DIR/.git" ]] || die "no Chromium checkout at $SRC_DIR. Run scripts/sync.sh first."

MARKER="$SRC_DIR/../.nimbus-applied"
MODE="apply"

# Populates NIMBUS_PATCHES / NIMBUS_PATHS, failing here (not in a subshell) if
# patches/series is invalid.
load_series
case "${1:-}" in
  --reset)  MODE="reset" ;;
  --revert) MODE="revert" ;;
  "")       ;;
  *)        die "unknown option: $1" ;;
esac

revert_all() {
  log "Reverting checkout to pristine upstream"
  # Only touch files our series owns; leave everything else (including
  # generated/ignored files and other DEPS repos) alone.
  if [[ -f "$MARKER" ]]; then
    while IFS= read -r f; do
      [[ -z "$f" ]] && continue
      if git -C "$SRC_DIR" ls-files --error-unmatch "$f" >/dev/null 2>&1; then
        git -C "$SRC_DIR" checkout -- "$f"
      fi
    done < <(sed -n 's/^file //p' "$MARKER")
    rm -f "$MARKER"
    ok "reverted files listed in .nimbus-applied"
  else
    warn "no .nimbus-applied marker found; falling back to reverting the paths named by patches/series"
    for f in "${NIMBUS_PATHS[@]}"; do
      git -C "$SRC_DIR" checkout -- "$f" 2>/dev/null || true
    done
  fi
}

if [[ "$MODE" == "revert" ]]; then
  revert_all
  exit 0
fi

if [[ "$MODE" == "reset" ]]; then
  revert_all
fi

if [[ -f "$MARKER" ]]; then
  die "patches already applied (see $MARKER).
       Use --reset to revert and re-apply, or --revert to just revert."
fi

PATCHES=("${NIMBUS_PATCHES[@]}")

# Refuse to patch a dirty tree: applying on top of unrelated local edits makes
# the later 'revert' unreliable and produces builds nobody can reproduce.
if [[ -n "$(git -C "$SRC_DIR" status --porcelain -- "${NIMBUS_PATHS[@]}" 2>/dev/null)" ]]; then
  die "the files this series patches have uncommitted local changes.
       Clean them up first, or run with --reset."
fi

log "Applying ${#PATCHES[@]} patch(es) to $SRC_DIR"
: > "$MARKER.tmp"
for p in "${PATCHES[@]}"; do
  if ! git -C "$SRC_DIR" apply --check -p1 "$REPO_ROOT/patches/$p" 2>/dev/null; then
    printf '%s fail%s %s does not apply:\n' "$C_RED" "$C_RST" "$p" >&2
    git -C "$SRC_DIR" apply --check -p1 "$REPO_ROOT/patches/$p" 2>&1 | sed 's/^/       /' >&2 || true
    rm -f "$MARKER.tmp"
    die "aborting. The checkout may be partially patched -- run --reset to clean it."
  fi
  git -C "$SRC_DIR" apply -p1 "$REPO_ROOT/patches/$p"
  echo "patch $p" >> "$MARKER.tmp"
  ok "$p"
done

# Record the exact files we touched so --revert is precise.
printf 'file %s\n' "${NIMBUS_PATHS[@]}" >> "$MARKER.tmp"
{
  echo "revision $CHROMIUM_REVISION"
  echo "applied_at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >> "$MARKER.tmp"
mv "$MARKER.tmp" "$MARKER"

echo
log "Changes now in the checkout:"
git -C "$SRC_DIR" --no-pager diff --stat -- "${NIMBUS_PATHS[@]}" | sed 's/^/    /'
echo
ok "series applied. Next: scripts/build.sh mobile-arm64"
