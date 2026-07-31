#!/usr/bin/env bash
#
# Re-sign a built APK with your own release key.
#
# Chromium's build signs chrome_public_apk with a checked-in *public debug key*.
# That key is not secret, so anyone can forge an update to an APK signed with it.
# Never distribute the build output as-is; sign it yourself.
#
# Usage:
#   scripts/package.sh <profile> [keystore]
#
#   scripts/package.sh mobile-arm64 ~/keys/nimbus.jks
#
# Env:
#   KEYSTORE_PASS, KEY_PASS   read from the environment if set, else prompted.
#
# Generate a release key once (keep the .jks and its passwords safe -- losing
# them means you can never ship an update to installed users):
#   keytool -genkeypair -v -keystore nimbus.jks \
#     -alias "$KEYSTORE_ALIAS" -keyalg RSA -keysize 4096 -validity 10000

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PROFILE="${1:-}"
KEYSTORE="${2:-${KEYSTORE:-}}"
[[ -n "$PROFILE" ]] || die "usage: scripts/package.sh <profile> [keystore]"
[[ -n "$KEYSTORE" ]] || die "no keystore given. Pass one as \$2 or set \$KEYSTORE."
[[ -f "$KEYSTORE" ]] || die "keystore not found: $KEYSTORE"

IN_APK="$SRC_DIR/out/$PROFILE/apks/ChromePublic.apk"
[[ -f "$IN_APK" ]] || die "no built APK at $IN_APK. Run scripts/build.sh $PROFILE first."

OUT_DIR="$REPO_ROOT/dist"
mkdir -p "$OUT_DIR"
OUT_APK="$OUT_DIR/${BROWSER_NAME}-${CHROMIUM_VERSION}-${PROFILE}.apk"

# Prefer the Android SDK build-tools that the Chromium checkout already pulled,
# so we do not depend on a separately installed SDK.
SDK_BT="$SRC_DIR/third_party/android_sdk/public/build-tools"
APKSIGNER=""
ZIPALIGN=""
if [[ -d "$SDK_BT" ]]; then
  # Highest version directory available.
  latest="$(ls -1 "$SDK_BT" | sort -V | tail -1)"
  [[ -x "$SDK_BT/$latest/apksigner" ]] && APKSIGNER="$SDK_BT/$latest/apksigner"
  [[ -x "$SDK_BT/$latest/zipalign" ]]  && ZIPALIGN="$SDK_BT/$latest/zipalign"
fi
[[ -n "$APKSIGNER" ]] || APKSIGNER="$(command -v apksigner || true)"
[[ -n "$ZIPALIGN" ]]  || ZIPALIGN="$(command -v zipalign || true)"
[[ -n "$APKSIGNER" ]] || die "apksigner not found (looked in $SDK_BT and \$PATH)"
[[ -n "$ZIPALIGN" ]]  || die "zipalign not found (looked in $SDK_BT and \$PATH)"

: "${KEYSTORE_PASS:=}"
: "${KEY_PASS:=}"
if [[ -z "$KEYSTORE_PASS" ]]; then
  read -r -s -p "Keystore password: " KEYSTORE_PASS; echo
fi
[[ -n "$KEY_PASS" ]] || KEY_PASS="$KEYSTORE_PASS"

TMP_APK="$(mktemp -u).apk"

log "Zipaligning"
# -p aligns .so files on page boundaries, which Android needs to mmap the
# native libraries directly out of the APK. Must run BEFORE signing: zipalign
# rewrites offsets and would invalidate an existing signature.
"$ZIPALIGN" -p -f 4 "$IN_APK" "$TMP_APK"
ok "aligned"

log "Signing as $KEYSTORE_ALIAS"
KEYSTORE_PASS="$KEYSTORE_PASS" KEY_PASS="$KEY_PASS" \
"$APKSIGNER" sign \
  --ks "$KEYSTORE" \
  --ks-key-alias "$KEYSTORE_ALIAS" \
  --ks-pass env:KEYSTORE_PASS \
  --key-pass env:KEY_PASS \
  --out "$OUT_APK" \
  "$TMP_APK"
rm -f "$TMP_APK" "${TMP_APK}.idsig" 2>/dev/null || true
ok "signed"

log "Verifying signature"
"$APKSIGNER" verify --print-certs "$OUT_APK" | sed 's/^/    /'

echo
ok "release APK ready"
printf '    %s (%s)\n' "$OUT_APK" "$(du -h "$OUT_APK" | cut -f1)"
