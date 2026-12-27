# Transmute

Transmute was initially created by [@jordonr](https://github.com/jordonr).

Transmute converts paths between macOS and Windows. Paste or type a path. Transmute detects its format and offers **Copy Windows** for a macOS path or **Copy macOS** for a Windows path. Hover over the button to preview the converted path, or press **⌘⇧C** to copy it.

Drop a file or folder from Finder to convert it immediately. Open **Advanced** to configure server names, mapped drives, volume mappings and clipboard options. If a volume name differs from its Windows share name, save a mapping for that volume.

## Build and run

Use macOS 13 or later with Xcode and Swift 5.9 or later. From the repository root, run

```sh
./scripts/build-app.sh
open Transmute.app
```

The script builds a release app for the current Mac and signs it with an available Xcode `Apple Development` identity (or `SIGN_IDENTITY` if set), falling back to an ad-hoc signature when none is installed.

## Tests

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## Local verification

Build Transmute and run the Swift tests locally with `mise run verify` (no macOS GitHub Actions runner is used). Use full Xcode on macOS. Set `DEVELOPER_DIR` if Xcode is installed outside `/Applications/Xcode.app`. To enable the pre-push hook on a fresh clone, link `.git/hooks/pre-push` to `../../.githooks/pre-push`.
