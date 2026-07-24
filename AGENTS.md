# AGENTS.md

This repository contains `mac-tools`, a collection of small, low-overhead
macOS menu-bar utilities. Keep changes small, testable, and consistent with the
menu-bar agent app form factor (no window, no Dock icon, minimal footprint).

## Project Shape

- Xcode project: `mac-tools/mac-tools.xcodeproj` (macOS app target, non-sandboxed,
  deployment target macOS 13, `LSUIElement = YES`).
- Entry point: `mac-tools/mac-tools/main.swift` — manually boots
  `NSApplication`, sets the delegate, `setActivationPolicy(.accessory)`, runs.
  Do NOT use `@main`/`NSApplicationMain` (storyboard removed; it fails to
  connect the delegate).
- Core logic:
  - `ClipboardCleaner.swift` — detect rich types, extract plain text, write
    back; `stripMarkdown`/`deepCleanOnce` for Markdown tag stripping.
  - `ClipboardWatcher.swift` — GCD timer polling changeCount; main-thread
    serialized state; dual auto-clean switches (regular + deep).
  - `HotKeyRegistry.swift` — Carbon `RegisterEventHotKey` bridge for global
    hotkeys (⌘⇧K: single-click regular clean, double-click adds deep clean).
  - `AutoStart.swift` — `SMAppService` login-item wrapper.
  - `AppDelegate.swift` — menu bar, menu items, wiring.
  - `SMC.c`/`SMC.h` — AppleSMC IOKit bridge (IOConnectCallStructMethod),
    reads fan RPM keys (F0Ac/F1Ac). Ported from MacMonitor (MIT), struct
    layout must match AppleSMC binary protocol (do not trim fields).
  - `FanSpeedReader.swift` — SMC connection lifecycle + fan RPM reading.
    Uses `FNum` (ui8) for fan count; `SMCReadKey` return code distinguishes
    key-exists (rpm=0 = fan stalled) from key-missing (fanless Mac).
    Supports `flt` (IEEE-754, Apple Silicon) and `fpe2` (fixed-point 15.2,
    some Intel Macs) SMC data types.
  - `FanSpeedWatcher.swift` — GCD `DispatchSourceTimer` (5s interval, utility
    queue), calls `FanSpeedReader` on background, dispatches `FanSample` to
    main thread for UI update.
  - `FanSample.swift` — pure data + title formatting (no SMC/UI dependency,
    unit-testable). Multi-fan displays max RPM.
- Tests: `tests/main.swift` (unit, `swiftc`-runnable, no XCTest).
- E2E: `scripts/verify-all.sh` (needs a GUI session; not for headless CI).
  Backs up/restores `UserDefaults` to avoid mutating user state.
- Fan CLI: `scripts/fan-cli.swift` (`@main`, compiles `FanSpeedReader`+`SMC.c`
  directly, outputs JSON; verify-all.sh uses it for fan e2e without launching
  the GUI app).
- Specs/artifacts: `_bmad-output/implementation-artifacts/`.
- Deferred work: `_bmad-output/implementation-artifacts/deferred-work.md`.

## Development Commands

Run these before finishing changes:

```sh
# build
xcodebuild -project mac-tools/mac-tools.xcodeproj -scheme mac-tools \
  -configuration Debug build

# unit tests (must stay green; 57 cases covering spec I/O + FanSample formatting)
xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
  -framework AppKit mac-tools/mac-tools/ClipboardCleaner.swift \
  mac-tools/mac-tools/FanSample.swift tests/main.swift \
  -o /tmp/mt_unit_tests && /tmp/mt_unit_tests

# e2e (local GUI only; do NOT run in CI)
bash scripts/verify-all.sh

# pre-commit
pre-commit run --all-files
```

## Conventions

- **Menu-bar agent form factor**: never introduce windows, Dock icons, or
  activation prompts. `LSUIElement` + `setActivationPolicy(.accessory)` are
  load-bearing.
- **No runtime disk writes** beyond `UserDefaults` booleans (auto-clean,
  auto-deep-clean, fan-speed-display, launch-at-login). Clipboard cleanup is
  in-memory (`NSPasteboard`).
- **No third-party dependencies**: Carbon hotkey bridge and SMC IOKit bridge
  are both hand-written.
- **Self-loop guard**: `ClipboardCleaner.lastSelfChangeCount` + watcher
  baseline comparison prevent clean → changeCount → re-clean loops. Preserve
  this invariant when touching the watcher/cleaner.
- **SMC struct layout**: `SMCKeyData_t` field layout must match the AppleSMC
  user-client binary protocol (including `vers`/`pLimitData` reserved
  fields). Do not trim struct fields — offset mismatch silently returns 0.
- **Tests cover the spec I/O & Edge-Case Matrix**: when changing
  `ClipboardCleaner` or `FanSample` logic, add/adjust cases in
  `tests/main.swift` and keep 57/57 green.
- **Spec change log**: when a review surfaces a spec-level issue, append to the
  Spec Change Log in `spec-clipboard-plain-text.md` rather than silently
  deviating.

## CI / Release

- CI (`.github/workflows/ci.yml`): build + unit tests on `macos-14`, on push to
  `main` and PRs.
- Release (`.github/workflows/release.yml`): tag `v*.*.*` triggers a Release
  archive + zip + sha256, published as a GitHub Release with an auto-generated
  changelog. Artifacts are unsigned (ad-hoc); notarization is deferred until a
  Development Team is configured.