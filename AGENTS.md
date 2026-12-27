# Transmute

Native macOS Swift app for converting paths between macOS and Windows.

## Development

Build and test from the repository root using Swift Package Manager:

```sh
swift build
swift test
```

## CI & Supply Chain

- GitHub Actions runs `swift build` and `swift test` on `macos-latest` for pushes to `master` and pull requests.
- Keep GitHub Actions pinned to full commit SHAs with `persist-credentials: false`.
- Dependabot updates GitHub Actions weekly with a 3-day cooldown.

## Local verification

Run `mise run verify` before pushing. See the README for prerequisites.
