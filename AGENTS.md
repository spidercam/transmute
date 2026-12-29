# Transmute

Native macOS Swift app for converting paths between macOS and Windows.

## Development

Build and test from the repository root using Swift Package Manager with full Xcode:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

Set `DEVELOPER_DIR` if Xcode is installed outside `/Applications/Xcode.app` (Command Line Tools alone do not include the Swift Testing / Xcode toolchain required by `swift test`).

## Verification

- macOS builds and tests run locally (no macOS GitHub Actions runner).
- Run `mise run verify` before pushing; `.githooks/pre-push` enforces this automatically when linked to `.git/hooks/pre-push`. `mise run verify` automatically sets `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` when unset. See the README for prerequisites.
