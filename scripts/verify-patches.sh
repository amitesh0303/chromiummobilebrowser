#!/usr/bin/env bash
#
# Verify every patch in patches/series applies cleanly to the pinned Chromium
# revision -- WITHOUT a full ~100GB Chromium checkout.
#
# How: clone chromium/src blobless (--filter=blob:none) and shallow (--depth=1)
# with no working tree, then sparse-checkout ONLY the handful of files the patch
# series actually touches. Git lazily fetches just those blobs. That turns a
# multi-hour, 100GB operation into a ~30 second, sub-200MB one, so this can run
# on any free CI runner on every push.
#
# This checks that patches APPLY. It does not and cannot check that the result
# COMPILES -- that requires the real build (scripts/build.sh, or the build-apk
# CI workflow). Keep that distinction in mind when reading a green check here.
#
# Usage: scripts/verify-patches.sh [--keep]
#   --keep   don't delete the temporary clone (useful for debugging a failure)

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

KEEP=0
[[ "${1:-}" == "--keep" ]] && KEEP=1

need_cmd git

WORK="${VERIFY_DIR:-$(mktemp -d -t nimbus-verify-XXXXXX)}"
cleanup() { [[ $KEEP -eq 1 ]] || rm -rf "$WORK"; }
trap cleanup EXIT

load_series
PATCHES=("${NIMBUS_PATCHES[@]}")
PATHS=("${NIMBUS_PATHS[@]}")

log "Verifying ${#PATCHES[@]} patch(es) against Chromium $CHROMIUM_VERSION"
log "Pinned revision: $CHROMIUM_REVISION"
printf '%s     %s touched file(s):%s\n' "$C_DIM" "${#PATHS[@]}" "$C_RST"
printf '%s       %s%s\n' "$C_DIM" "$(printf '%s\n' "${PATHS[@]}" | paste -sd' ' -)" "$C_RST"

log "Creating blobless sparse clone (no full checkout)"
git init -q "$WORK/src"
git -C "$WORK/src" remote add origin "$CHROMIUM_GIT"
git -C "$WORK/src" config core.sparseCheckout true
git -C "$WORK/src" config extensions.partialClone origin

# Fetch exactly the pinned commit, trees only, no blobs.
git -C "$WORK/src" fetch -q --depth=1 --filter=blob:none origin "$CHROMIUM_REVISION"

# --no-cone lets us name individual files rather than whole directories, which
# keeps the lazy blob fetch as small as possible.
git -C "$WORK/src" sparse-checkout set --no-cone "${PATHS[@]}"
git -C "$WORK/src" checkout -q FETCH_HEAD

actual_rev="$(git -C "$WORK/src" rev-parse HEAD)"
[[ "$actual_rev" == "$CHROMIUM_REVISION" ]] \
  || die "checked out $actual_rev but config/upstream.env pins $CHROMIUM_REVISION"
ok "checked out pinned revision"

# Confirm every file we intend to patch actually materialised. If upstream moved
# or deleted a file, we want a clear message here rather than a confusing
# "patch does not apply" further down.
missing=0
for p in "${PATHS[@]}"; do
  if [[ ! -f "$WORK/src/$p" ]]; then
    warn "expected file not present in upstream tree: $p"
    missing=1
  fi
done
[[ $missing -eq 0 ]] || die "one or more patch targets no longer exist upstream; patches need rebasing"
ok "all patch target files exist upstream"

log "Applying series"
failed=0
for p in "${PATCHES[@]}"; do
  if git -C "$WORK/src" apply --check -p1 "$REPO_ROOT/patches/$p" 2>/dev/null; then
    git -C "$WORK/src" apply -p1 "$REPO_ROOT/patches/$p"
    ok "$p"
  else
    printf '%s fail%s %s does not apply:\n' "$C_RED" "$C_RST" "$p" >&2
    # Re-run without silencing so the reason is visible in CI logs.
    git -C "$WORK/src" apply --check -p1 "$REPO_ROOT/patches/$p" 2>&1 | sed 's/^/       /' >&2 || true
    failed=1
  fi
done

if [[ $failed -ne 0 ]]; then
  echo >&2
  die "patch series does not apply to $CHROMIUM_REVISION.
       Either rebase the failing patch(es) onto this revision, or if you meant to
       move to a newer Chromium, bump config/upstream.env and refresh the series
       with scripts/refresh-patches.sh."
fi

echo
log "Resulting changes:"
git -C "$WORK/src" --no-pager diff --stat | sed 's/^/    /'

echo
ok "all ${#PATCHES[@]} patch(es) apply cleanly to Chromium $CHROMIUM_VERSION"
printf '%s     note: this proves the patches APPLY, not that they COMPILE.%s\n' "$C_DIM" "$C_RST"
[[ $KEEP -eq 1 ]] && log "clone kept at $WORK/src"
exit 0
