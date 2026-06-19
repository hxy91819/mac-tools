# mac-tools

A collection of small, low-overhead macOS menu-bar utilities. The first tool
is a clipboard plain-text cleaner that strips rich formatting (RTF/RTFD/HTML)
from the system pasteboard, leaving only `public.utf8-plain-text`.

## Tools

### Clipboard plain-text cleaner

- **Auto mode**: polls `NSPasteboard.general.changeCount` every 1s via a GCD
  timer; on change, strips rich types and writes back plain text.
- **Manual mode**: global hotkey ⌘⇧K triggers one cleanup regardless of the
  auto toggle.
- **Menu bar only**: `LSUIElement` app — no window, no Dock icon.
- **Low overhead**: steady-state CPU ≈ 0%, no runtime disk writes beyond a
  single `UserDefaults` boolean.
- **Auto-launch**: optional login-item via `SMAppService` (requires a
  Development Team in signing; ad-hoc signature cannot register).

## Build

```sh
xcodebuild -project mac-tools/mac-tools.xcodeproj \
  -scheme mac-tools -configuration Debug \
  -destination 'generic/platform=macOS' build
```

Run the binary directly (ad-hoc signed LSUIElement apps may not launch via
`open` due to LaunchServices caching):

```sh
# after build, locate under DerivedData/.../Build/Products/Debug/mac-tools.app
mac-tools.app/Contents/MacOS/mac-tools
```

## Tests

Unit tests (no XCTest dependency; `swiftc`-runnable):

```sh
xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
  -framework AppKit mac-tools/mac-tools/ClipboardCleaner.swift tests/main.swift \
  -o /tmp/mt_unit_tests && /tmp/mt_unit_tests
```

E2E clipboard behavior (requires a GUI session + real pasteboard):

```sh
bash scripts/verify-clipboard.sh
```

## Release

```sh
scripts/build-release.sh --version v0.1.0 --output dist
```

Tagging `v*.*.*` triggers the GitHub Actions release workflow, which archives a
Release build, zips it, generates a sha256, and publishes a GitHub Release with
an auto-generated changelog.

## Project Layout

- `mac-tools/mac-tools.xcodeproj` — Xcode project (macOS app target).
- `mac-tools/mac-tools/` — Swift sources (AppDelegate, ClipboardCleaner,
  ClipboardWatcher, HotKeyRegistry, AutoStart, main).
- `tests/main.swift` — unit tests (covers spec I/O & Edge-Case Matrix).
- `scripts/` — build, verify, and changelog scripts.
- `_bmad/` — BMAD method workflow config.
- `_bmad-output/` — generated specs and artifacts.

## Development Checks

```sh
# build
xcodebuild -project mac-tools/mac-tools.xcodeproj -scheme mac-tools \
  -configuration Debug build
# unit tests
xcrun swiftc -target arm64-apple-macos13 -sdk "$(xcrun --show-sdk-path)" \
  -framework AppKit mac-tools/mac-tools/ClipboardCleaner.swift tests/main.swift \
  -o /tmp/mt_unit_tests && /tmp/mt_unit_tests
# e2e (local GUI only)
bash scripts/verify-clipboard.sh
# pre-commit
pre-commit run --all-files
```

## License

MIT (see LICENSE).