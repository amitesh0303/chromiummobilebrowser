#!/usr/bin/env bash
#
# Fetch/refresh the Chromium checkout at exactly the revision pinned in
# config/upstream.env, with the Android toolchains.
#
# BE AWARE OF THE COST. This is the step people underestimate:
#   * ~50-60 GB for the source checkout
#   * plus ~30 GB of toolchains/SDK/NDK pulled by runhooks
#   * budget 100 GB free disk minimum, 150 GB to also hold build output
#   * 1-3 hours on a fast connection
#
# The checkout is deliberately shallow (--no-history). That saves a lot of disk
# and time. If you need to bisect upstream or author patches against arbitrary
# revisions, drop NO_HISTORY=1.
#
# Usage:
#   scripts/sync.sh              # shallow sync at the pinned revision
#   NO_HISTORY=0 scripts/sync.sh # full history (much larger)

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

add_depot_tools_to_path
need_cmd gclient

NO_HISTORY="${NO_HISTORY:-1}"

mkdir -p "$CHROMIUM_DIR"

# .gclient must declare target_os android BEFORE the first sync, otherwise
# gclient will not pull the Android-specific dependencies and the later
# `gn gen` will fail with confusing missing-toolchain errors.
GCLIENT_FILE="$CHROMIUM_DIR/.gclient"
if [[ ! -f "$GCLIENT_FILE" ]]; then
  log "Writing .gclient with target_os = android"
  cat > "$GCLIENT_FILE" <<'EOF'
solutions = [
  {
    "name": "src",
    "url": "https://chromium.googlesource.com/chromium/src.git",
    "managed": False,
    "custom_deps": {},
    "custom_vars": {},
  },
]
target_os = ["android"]
EOF
  ok "wrote $GCLIENT_FILE"
else
  if ! grep -q 'target_os' "$GCLIENT_FILE"; then
    warn "$GCLIENT_FILE exists but has no target_os entry."
    warn "Add:  target_os = [\"android\"]   then re-run, or the Android deps will be missing."
  fi
fi

SYNC_ARGS=(
  --revision "src@$CHROMIUM_REVISION"
  --reset            # discard local modifications in DEPS-managed repos
  --force
  --with_branch_heads
  --with_tags
  --jobs "$(nproc)"
)
[[ "$NO_HISTORY" == "1" ]] && SYNC_ARGS+=(--no-history)

log "Syncing Chromium to $CHROMIUM_REVISION (Chromium $CHROMIUM_VERSION)"
warn "This downloads tens of gigabytes and can take hours. Do not interrupt it."
( cd "$CHROMIUM_DIR" && gclient sync "${SYNC_ARGS[@]}" )
ok "source synced"

log "Running hooks (Android SDK/NDK, clang, sysroots)"
( cd "$CHROMIUM_DIR" && gclient runhooks )
ok "hooks complete"

actual_rev="$(git -C "$SRC_DIR" rev-parse HEAD)"
if [[ "$actual_rev" != "$CHROMIUM_REVISION" ]]; then
  die "checkout is at $actual_rev but config/upstream.env pins $CHROMIUM_REVISION"
fi

cat <<EOF

$(ok "checkout ready at the pinned revision")

  src: $SRC_DIR
  rev: $CHROMIUM_REVISION (Chromium $CHROMIUM_VERSION)

  Next:
    scripts/apply-patches.sh
    scripts/build.sh mobile-arm64
EOF
