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
  - `HotKeyRegistry.swift` — Carbon `RegisterEventHotKey` bridge for multiple
    hotkeys (⌘⇧K regular clean, ⌘⇧D deep Markdown clean).
  - `AutoStart.swift` — `SMAppService` login-item wrapper.
  - `AppDelegate.swift` — menu bar, menu items, wiring.
- Tests: `tests/main.swift` (unit, `swiftc`-runnable, no XCTest).
- E2E: `scripts/verify-clipboard.sh` (needs a GUI session; not for headless CI).
- Specs/artifacts: `_bmad-output/implementation-artifacts/`.
- Deferred work: `_bmad-output/implementation-artifacts/deferred-work.md`.

## Development Commands

Run these before finishing changes:

```sh
# build
xcodebuild -project mac-tools/mac-tools.xcodeproj -scheme mac-tools \
  -configuration Debug build

# unit tests (must stay green; 55 cases covering spec I/O + FanSample formatting)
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
  auto-deep-clean, launch-at-login). Clipboard cleanup is in-memory
  (`NSPasteboard`).
- **No third-party dependencies**: Carbon hotkey bridge is hand-written.
- **Self-loop guard**: `ClipboardCleaner.lastSelfChangeCount` + watcher
  baseline comparison prevent clean → changeCount → re-clean loops. Preserve
  this invariant when touching the watcher/cleaner.
- **Tests cover the spec I/O & Edge-Case Matrix**: when changing
  `ClipboardCleaner` logic, add/adjust cases in `tests/main.swift` and keep
  48/48 green.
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