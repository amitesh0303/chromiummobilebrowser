# Roadmap

Features a Kiwi/Quetta-class browser is expected to have that this fork does not
yet implement, with how I'd actually approach each and what makes it hard.

Everything here needs a **working build loop first** (`scripts/sync.sh` +
`scripts/build.sh`). None of it can be developed honestly by writing patches
blind — feature work touches Java, resources, prefs and `BUILD.gn` registration
simultaneously, and only a compiler will tell you when you've got it wrong.

Ordered by value-to-effort.

---

## 1. User-facing appearance settings

**Want:** theme colour, toolbar position (top/bottom), custom new-tab page.

Chromium already has the *machinery* for most of this; what's missing is a
settings surface exposing it, instead of `chrome://flags`.

**Approach:** add a `SettingsFragment` under
`chrome/android/java/src/org/chromium/chrome/browser/settings/`, backed by a new
pref registered in the Android pref registry, read at toolbar-construction time.

**Hard parts:** new Java files must be added to
`chrome/android/chrome_java_sources.gni` and resources to
`chrome_java_resources.gni` or they silently aren't compiled. Prefs need
registration in the browser-prefs registry to persist. Strings belong in a
`.grd`, and adding GRD entries requires regenerating resource IDs.

**Effort:** days. **Rebase cost:** medium — new files, so conflicts are rare, but
`.gni` list edits conflict often.

---

## 2. Ad / content blocking

**Want:** filter-list blocking (EasyList), toggleable per-site.

Three viable designs, in increasing order of both effort and quality:

1. **Declarative Net Request via the extensions profile.** Cheapest, since
   `enable_desktop_android_extensions` already builds the extensions system —
   but it inherits that profile's desktop-UI trade-off, so it's a dead end for a
   phone build.
2. **`subresource_filter` reuse.** Chromium ships a filter engine for abusive-ad
   enforcement, driven by a Safe Browsing list. Repointing it at a user-supplied
   ruleset is far less code than writing a new engine, and it lives in the right
   place in the network stack.
3. **Custom `URLLoaderThrottle`.** A throttle in the network service matching
   against a compiled ruleset. Most control, most code, and the most exposed to
   upstream network-stack churn.

**Recommendation:** (2). Cromite is the reference implementation to study, and its
patch series shows the real scope.

**Hard parts:** the network stack is Chromium's most actively refactored area, so
this is where a fork accrues the most ongoing rebase cost. Also the easiest place
to introduce a security bug or a serious performance regression — a throttle is
on the hot path for every request.

**Effort:** weeks. **Rebase cost:** high. This is the single largest item here.

---

## 3. Phone UI *plus* extensions

**Want:** Kiwi's actual headline feature.

`enable_desktop_android_extensions` is gated on `is_desktop_android`, which also
swaps in desktop UI. Decoupling them means finding where the extension code
depends on desktop-only surfaces (`Browser`, `TabStripModel`,
`ExtensionWindowController` and friends) and providing Android equivalents backed
by `TabModel`.

**Approach:** build the `extensions-arm64` profile first and read the actual
link/compile errors. That error list *is* the work list — everything before that
is speculation.

**Hard parts:** extension UI surfaces (action popups, options pages) assume a
desktop window model. Upstream is actively moving here, so some of this may
simply arrive for free — check upstream state before starting.

**Effort:** weeks to months. **Rebase cost:** high, but falling as upstream
matures. Reassess before committing; this may become mostly-free.

---

## 4. Userscripts (Tampermonkey-style)

**Want:** inject user JS per-site.

**Approach:** an isolated-world script injector keyed on URL match patterns.
Chromium's `mojom::LocalFrame`/script-injection plumbing already supports
isolated worlds; the fork provides storage plus a management UI.

**Hard parts:** isolated-world semantics and CSP interaction are subtle, and
getting this wrong is a genuine security hole — user scripts run with page
privileges. Don't ship without a careful look at injection timing and origin
checks.

**Effort:** days to weeks. **Rebase cost:** low-medium.

---

## 5. De-Googling

Patch 0003 and `use_official_google_api_keys = false` reduce phone-home surface.
Thorough removal means *severing connections*, not disabling features that use
them: Safe Browsing update fetches, DNS-over-HTTPS auto-upgrade, component
updater, field-trial fetches, the omnibox suggest endpoint.

**Approach:** enumerate outbound endpoints empirically with a proxy on a real
build rather than by grepping. Then patch defaults per subsystem, preferring
existing enterprise-policy switches over new code where they exist.

**Hard parts:** removing the component updater breaks CRLSet delivery, so
certificate revocation silently stops working. That is a real security downgrade
and needs a deliberate decision, not a side effect.

**Effort:** weeks. **Rebase cost:** medium.

---

## Rebase economics

The reason this repo is a patch series and not a source fork: cost scales with
*how deep* patches cut, not how many there are.

- Branding and string patches: ~free forever.
- Feature-flag default flips: cheap, but flags get renamed and deleted. Expect to
  drop lines periodically. Normal.
- New self-contained files: cheap, except the `.gni` source-list edits.
- Patches inside actively-refactored subsystems (network stack, tab model):
  expensive, permanently.

Practical rule: prefer a GN arg over a patch; prefer a flag flip over a code
change; prefer a new file over editing an existing one. Everything in this repo
so far follows that ordering deliberately, which is why the current series is
three small patches instead of thirty.
