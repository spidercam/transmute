# Transmute

Native macOS Swift app for converting paths between macOS and Windows.

## Development

Build and test from the repository root using Swift Package Manager:

```sh
swift build
swift test
```

## Verification

- macOS builds and tests run locally (no macOS GitHub Actions runner).
- Run `mise run verify` before pushing; `.githooks/pre-push` enforces this automatically when linked to `.git/hooks/pre-push`. See the README for prerequisites.
