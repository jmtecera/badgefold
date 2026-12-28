# Contributing to BadgeFold

For bug reports, include the macOS build, BadgeFold version, what the window said and which indicator remained. Keep app lists, paths, preference files and bookmarks private.

## Development

Use an Apple silicon Mac with macOS 27.3 or newer and Apple’s Command Line Tools. No external packages are required.

```sh
make
open .build/BadgeFold.app
```

A plain `.build/badgefold` at a local shell prompt opens the same window. Try `.build/badgefold --tui` for the optional terminal menu. Keep older installed copies closed during testing.

## Design

- One native switch controls the menu bar setting. The main app quits on window close. No login item or background service is packaged or registered.
- `Engine` coordinates one directory bookmark and serializes user changes. A read or preview must never present a permission request. Get all approvals before editing settings.
- `MenuBar` checks the preference service and the saved file. Preserve unrelated entries. Refuse unfamiliar data or a concurrent change.
- `Legacy` uses the earlier undo record to restore the Control Center icon during migration. Keep the Live Activity app list read-only, even for upgrades. Never request access to it or execute an old helper.
- `Refresh` verifies the current account and system executable paths before a menu bar refresh. Do not invoke a live refresh in automated tests.
- The desktop preview uses a downsampled local system wallpaper with a fallback, system symbols, a clock and battery state. Keep it independent of screen capture, personal wallpaper and screen-reading permissions.

## Tests

```sh
make test
make test-terminal
make test-package
make test-ui
make test-picker
```

The first three targets cover preference updates, file validation, rollback, migration, shell dispatch, a Python pseudoterminal, signing and installation under a temporary prefix. The last two require a logged-in Mac desktop. They exercise a hidden window and real transparent Open panels on temporary files. They only cancel.

Use isolated, randomly named directories for preference fixtures. Never construct a synthetic writable domain ending in a system Library/Preferences path. macOS can canonicalize that path to a real domain. Engine tests inject their own fake refresh operation and avoid real login services.

Before a release, test a new account and an upgrade with an older undo record. Confirm a successful manual grant, cancellation at each step, preservation of manual mutes, hiding on unlock, display sleep and restart, and complete restoration. Verify menu bar, Control Center and volume controls after refresh. File-readback tests cannot prove that macOS drew the expected result.

## Building a bottle

Use an Apple silicon Mac running macOS 27, with Homebrew 7, Python 3 and Swift installed. The build targets macOS 27.0 so GitHub's hosted Mac can test the executable. The app checks for 27.3 before touching live preferences, and the formula refuses to install on anything older. The release script lifts the formula’s check so an older 27.x host can still build and test the bottle.

- `make release` runs the tests and builds the source ZIP and bottle in an isolated Homebrew prefix. The script uses a private directory under `/Users/Shared` to keep personal paths out of the package. Homebrew may download metadata and its own build dependencies.
- `make archive` creates `dist/badgefold.zip`, a separate snapshot of the complete project for review. It includes the workflow and formula.
- `make bundle` optionally exports Git history from a clean, committed main branch. Only share it if the entire history is intended for publication.

The formula's source ZIP includes the app’s metadata and notices. It excludes the formula to keep the source digest independent of the bottle digest. The release script builds and tests the formula, creates the bottle, then reinstalls it by short name. It checks that Homebrew poured the bottle and verifies the app signature. This check does not constitute Apple notarization.

## Publishing a release

1. Bump the version in `Sources/Common.swift` and `Sources/Info.plist` and update the current Homebrew version and instructions in the README when the formula changes. Run the **Homebrew bottle** workflow manually for an unpublished rehearsal. Download the `badgefold-release` artifact and review its formula, source ZIP, bottle and checksums.
2. Push a matching `vX.Y.Z` tag when ready. The workflow rebuilds on GitHub's [Apple silicon runner](https://github.com/actions/runner-images#available-images) and creates a **draft** GitHub release. It does not publish the release or change a branch.
3. Download the artifact from the **tag run**. Run `shasum -a 256 -c SHA256SUMS` in its directory. Check the draft contains those exact archives and checksums. Each run can produce a different bottle digest.
4. Publish the reviewed draft. Copy the matching `Formula/badgefold.rb` from that same artifact to the tap's default branch in a reviewed change. If releasing manually, take both archives, `SHA256SUMS` and the matching formula from a single `dist/release` directory. Never mix build outputs.
5. Verify the published paths with a fresh Homebrew installation following the README. Check that Homebrew reports a bottle pour, then run `brew test jmtecera/tools/badgefold` and `badgefold --version`.

An installed bottle avoids local compilation. The private cache test cannot verify public asset availability or another Mac's security policy. Verify first-run behavior on a separate Mac before claiming compatibility.
