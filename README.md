# Nimbus

An Android browser built from **actual Chromium source** — the same approach Kiwi
Browser and Quetta take — with fork branding, a bottom-anchored mobile UI, and an
experimental extension-enabled profile.

This repository is **not** a copy of Chromium. It is a patch-overlay fork: a
pinned upstream revision, a small ordered patch series, GN build profiles, and
scripts that turn those into an APK. That is how Cromite and Bromite are
structured, and it is why this repo is kilobytes instead of tens of gigabytes.

```
config/upstream.env    the exact Chromium revision everything is built against
patches/series         ordered list of patches to apply
patches/*.patch        the fork's actual source changes
args/                  GN build profiles (common.gni + one file per profile)
scripts/               sync, patch, build, sign, and verification tooling
.github/workflows/     cheap patch verification + the expensive real build
```

Currently pinned to **Chromium 153.0.7984.0** (`1f0e9c6d`).

---

## Status: what is actually verified

I want to be precise here, because "it builds a browser" is easy to claim and
expensive to discover is false.

**Verified by execution:**

- All 3 patches apply cleanly to the pinned Chromium revision, and produce
  exactly the intended file contents. Verified against a real
  `chromium.googlesource.com` checkout, not by inspection.
- `scripts/verify-patches.sh` passes on the real series, and **fails correctly**
  on a deliberately broken patch and on a typo'd `series` entry (both tested).
- `scripts/apply-patches.sh` applies, refuses double-application, and `--revert`
  restores the tree to pristine upstream (confirmed by empty `git status`).
- `scripts/refresh-patches.sh` round-trips a patch and preserves its header.
- `shellcheck -S warning` is clean across all scripts.
- The APK output path is confirmed from upstream `chrome/android/BUILD.gn`
  (`chrome_public_apk` → `apk_name = "ChromePublic"`).

**Not verified, and I am not going to imply otherwise:**

- **Nothing here has been compiled.** A Chromium Android build needs ~150 GB of
  disk and 6–10 hours on 8 cores. That was not available in the environment this
  was authored in, so the patches are proven to *apply*, not to *compile*. The
  first real build is the remaining unknown, and the two feature-flag patches
  are the likeliest place to need adjustment.
- The runtime behaviour of the flipped UI flags is unverified on a device. They
  are disabled upstream because they are unfinished (see below).

Treat `verify-patches` (green, cheap, runs on every push) and `build-apk`
(expensive, manual) as answering two genuinely different questions.

---

## What the fork actually changes

| Patch | Change | Risk |
|---|---|---|
| `0001-nimbus-fork-branding.patch` | App and widget names → Nimbus | None (strings only) |
| `0002-nimbus-mobile-ui-defaults.patch` | Bottom bar, bottom-sheet tab switcher, swipe-between-panes on by default | **Medium — unfinished upstream code** |
| `0003-nimbus-privacy-defaults.patch` | Background UMA sessions and in-product surveys off by default | Low (disables, doesn't enable) |

Plus, with **no patch required**, via `args/`:

- Package id `com.nimbus.browser` (`chrome_public_manifest_package` is a GN arg)
- No baked-in Google API keys (`use_official_google_api_keys = false`)
- Optional Chromium **extension support** (`args/extensions-arm64.gn`)

### On the bottom-UI patch

`kAndroidBottomBar`, `kTabBottomSheet` and friends are `DISABLED_BY_DEFAULT`
upstream because they are *still being built*, not because Google made a product
choice against them. Flipping them opts you into unfinished work: expect layout
glitches and expect churn on rebase. Verify on a device before shipping.

That patch changes **defaults only** — every one of those flags is already
toggleable at runtime from `chrome://flags`. It grants no new capability, which
also makes it trivially revertible: delete the line from `patches/series`.

### On extension support

Kiwi's headline feature was desktop Chrome extensions on Android, achieved with a
large invasive patch set. Since ~M130 upstream carries its own in-progress
version behind GN args, so `args/extensions-arm64.gn` enables it as build config
rather than as patches to maintain:

```gn
is_desktop_android = true
enable_desktop_android_extensions = true
```

**The catch, stated plainly:** `is_desktop_android = true` is what gates the
extension code paths, but it also selects desktop-flavoured UI and defaults. So
this profile is *not* "phone UI plus extensions" — and that combination is
exactly the hard part Kiwi hand-patched. It is not reachable through build args.
Upstream's own comment on the flag calls it experimental and crash-prone. This
profile is a prototype; don't ship it to users.

---

## Building

### Requirements, honestly

|  | Minimum | Comfortable |
|---|---|---|
| OS | Linux x86-64 (**required** — Android targets don't build on macOS/Windows hosts) | |
| Disk | 150 GB free | 250 GB SSD |
| RAM | 16 GB | 32 GB+ |
| Cores | 8 (≈6–10 h cold build) | 32 (≈1–2 h) |
| Network | ~60 GB download | |

Incremental rebuilds after editing a patch are minutes, not hours. It's the cold
build that hurts.

### Steps

```bash
# 1. depot_tools + system build deps (once per machine)
scripts/bootstrap.sh

# 2. Fetch Chromium at the pinned revision. Slow: tens of GB.
scripts/sync.sh

# 3. Some Android deps only install once the checkout exists
scripts/bootstrap.sh

# 4. Apply the fork's changes
scripts/apply-patches.sh

# 5. Build (this is the multi-hour part)
scripts/build.sh mobile-arm64
```

Result: `.chromium/src/out/mobile-arm64/apks/ChromePublic.apk`

Install to a connected device:

```bash
.chromium/src/out/mobile-arm64/bin/chrome_public_apk install
```

### Profiles

| Profile | Purpose |
|---|---|
| `mobile-arm64` | Primary shipping build |
| `mobile-arm32` | Older / low-end devices |
| `emulator-x64` | Android emulator |
| `extensions-arm64` | Experimental extensions (see caveats above) |

`args/common.gni` is prepended to the chosen profile; the result is written to
`out/<profile>/args.gn`. Profile args come last, so a profile can intentionally
override a common value.

### Signing

Chromium signs `chrome_public_apk` with a **checked-in public debug key**. It is
not secret, so anyone can forge an update against it. Never distribute the raw
build output:

```bash
keytool -genkeypair -v -keystore nimbus.jks -alias nimbus \
        -keyalg RSA -keysize 4096 -validity 10000

scripts/package.sh mobile-arm64 nimbus.jks
```

---

## Working on patches

The loop that avoids hand-editing diffs:

```bash
scripts/apply-patches.sh                  # apply current series
$EDITOR .chromium/src/<file>              # edit real Chromium source
scripts/build.sh mobile-arm64             # confirm it compiles and works
scripts/refresh-patches.sh 0002-nimbus-mobile-ui-defaults.patch
scripts/verify-patches.sh                 # confirm the series is still clean
```

`refresh-patches.sh` regenerates a patch from the checkout while keeping its
documentation header, so patches never get hand-written.

### Verifying without a 150 GB checkout

`scripts/verify-patches.sh` clones Chromium blobless + shallow + sparse, pulling
**only the handful of files the series touches**. It checks the whole series in
about 45 seconds and runs on any free CI runner:

```
==> Verifying 3 patch(es) against Chromium 153.0.7984.0
  ok all 3 patch(es) apply cleanly to Chromium 153.0.7984.0
     note: this proves the patches APPLY, not that they COMPILE.
```

### Rebasing onto newer Chromium

1. Update `CHROMIUM_REVISION` / `CHROMIUM_VERSION` in `config/upstream.env`
2. `scripts/verify-patches.sh` — tells you which patches broke
3. Fix them via the `apply → edit → refresh` loop above
4. `scripts/sync.sh && scripts/build.sh mobile-arm64`

Feature-flag patches are the ones that rot: upstream renames flags and deletes
finished ones. A flag disappearing is normal and usually means dropping that
line.

---

## Not implemented

Named explicitly so nobody assumes otherwise:

- **Ad blocking.** No network-level or filter-list blocking. Doing this properly
  (as Cromite does) is a substantial patch set against the network stack and
  needs a working build loop to develop against.
- **Phone UI + extensions together.** See the caveat above.
- **Custom theming UI, userscript support, per-site settings, custom search
  engines, gesture remapping.** All need real UI work in `chrome/android`.
- **Thorough de-Googling.** `use_official_google_api_keys = false` plus patch
  0003 reduce phone-home surface; they don't eliminate it.

See `docs/ROADMAP.md` for how I'd approach each.

---

## Licensing

Chromium is BSD-3-Clause plus other licences for its third-party components; the
patches here are modifications to it and inherit that. If you distribute builds:
keep upstream attribution and licence text intact, and **do not** ship Google
branding, the Chrome name/logo, or Google's API keys. Rebrand properly — that is
what `config/branding.env` and patch 0001 are for.
