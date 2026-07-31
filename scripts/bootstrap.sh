#!/usr/bin/env bash
#
# Install depot_tools and the Android build dependencies.
# Run once per machine. Safe to re-run.
#
# Requires: Linux (x86-64), git, curl, python3, and sudo for system packages.
# Chromium for Android does not build on macOS or Windows hosts -- upstream only
# supports a Linux host for Android targets.

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need_cmd git
need_cmd python3

if [[ "$(uname -s)" != "Linux" ]]; then
  die "Chromium for Android requires a Linux host. Detected: $(uname -s)"
fi

mkdir -p "$CHROMIUM_DIR"

if [[ -d "$DEPOT_TOOLS_DIR/.git" ]]; then
  log "depot_tools present, updating"
  git -C "$DEPOT_TOOLS_DIR" pull --ff-only -q || warn "could not fast-forward depot_tools; continuing with existing copy"
else
  log "Cloning depot_tools into $DEPOT_TOOLS_DIR"
  git clone -q "$DEPOT_TOOLS_GIT" "$DEPOT_TOOLS_DIR"
fi
ok "depot_tools ready"

add_depot_tools_to_path

if [[ -d "$SRC_DIR/build" ]]; then
  log "Installing Android build dependencies (needs sudo)"
  # --android pulls the extra 32-bit + Android-specific packages.
  if sudo -n true 2>/dev/null || [[ -w /var/lib/dpkg ]]; then
    "$SRC_DIR/build/install-build-deps.sh" --android --no-prompt \
      || warn "install-build-deps.sh reported errors; review output above"
  else
    warn "sudo unavailable non-interactively. Run this manually:"
    warn "  $SRC_DIR/build/install-build-deps.sh --android"
  fi
else
  log "Chromium not synced yet, so system deps are deferred."
  log "Run scripts/sync.sh next, then re-run this script to install them."
fi

cat <<EOF

$(ok "bootstrap complete")

  depot_tools: $DEPOT_TOOLS_DIR

  Add depot_tools to your PATH for interactive use:
    export PATH="$DEPOT_TOOLS_DIR:\$PATH"

  Next: scripts/sync.sh   (downloads Chromium -- large and slow, see README)
EOF
