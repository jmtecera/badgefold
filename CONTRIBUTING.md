# Contributing to BadgeFold

For bug reports, include your macOS build, BadgeFold version, switch or command used, and what stayed visible. Redact personal paths and app names. Keep preference files and the undo record private.

## Development

On an Apple silicon Mac with macOS 27.3 or later, install Apple's Command Line Tools for the Swift compiler and Make. There are no Swift package dependencies. Open Terminal in the extracted source directory.

```sh
make
make test
make test-terminal
make test-stable
make test-ui
.build/badgefold --tui
.build/badgefold --gui
```

Use `make install` for the native window in `~/Applications/BadgeFold.app` and a link in `~/.local/bin`. Turn off **Reapply after unlock** before running `make uninstall`. If you use the Homebrew formula, run the build directly to avoid shadowing it.

The test suites use temporary settings. The terminal suite uses Python 3 and a pseudoterminal to check navigation, resizing, terminal cleanup and launch options. The GUI suite checks the window size, helper status and updates, access reviews, cancellation and switch changes. It needs a desktop session. Run `make test-picker` explicitly to verify file preselection in a logged-in desktop session. It opens two dialogs on temporary items and cancels them.

`make test-stable` checks the signed helper against a disposable Homebrew Cellar and support directory. It covers upgrade, replacing an older helper, cleanup, reinstallation, tampered files and removal without registering a login item. For a live process check, `make test-helper` loads and unloads a temporary job against synthetic preferences in a logged-in macOS session.

**Test the first run in a new macOS user account.** macOS remembers earlier approvals for your terminal and for BadgeFold, so in your own account a change can work without the dialogs that everyone else sees.

The build signs the embedded `BadgeFold Helper.app` in `BadgeFold.app/Contents/Helpers/` before signing the main app. The helper has its own version in `Helper/Info.plist` and `HelperStore.revision`. Update both when changing the helper. Keep its installation path and launch agent label (`com.github.jmtecera.badgefold.helper.reapply`) stable. The per-user directory contains `helper-session.json` for the opt-in and `helper.sha256` for verification. Keep these files private.

Keep the terminal menu as the interactive default and the Eclipse window available through `--gui` and Finder. Check that each interface reflects changes from the other after a refresh. Keep the blue count separate from the small icon and its optional login helper.

Only **Return** or **P** on a terminal review that announces the dialog, an explicit confirmation in the window or `--prompt` may open a macOS picker. If access is lost after a review that didn’t announce one, fail instead of opening it. Scope every approval to one file. macOS approves the helper separately, so never assume it can open a file because BadgeFold or Terminal can. The helper may remember the Control Center file but must never request or monitor its parent folder. Cover bookmark renewal, migration from older folder approvals and loss of access. If access expires, pause and offer **Renew access**. Update the [guide](docs/guide.md) for any new commands or controls.

## Building a bottle

Use an Apple silicon Mac running macOS 27, with Homebrew 7, Python 3 and Swift installed. The build targets macOS 27.0 so GitHub's hosted Mac can test the executable. The app checks for 27.3 before touching live preferences, and the formula refuses to install on anything older. The release script lifts the formula’s check so an older 27.x host can still build and test the bottle.

- `make release` runs the tests and builds the source ZIP and bottle in an isolated Homebrew prefix. The script uses a private directory under `/Users/Shared` to keep personal paths out of the package. Homebrew may download metadata and its own build dependencies.
- `make archive` creates `dist/badgefold.zip`, a separate snapshot of the complete project for review. It includes the workflow and formula.
- `make bundle` optionally exports Git history from a clean, committed main branch. Only share it if the entire history is intended for publication.

The formula's source ZIP includes both apps’ metadata and the helper's launch agent. It excludes the formula to keep the source digest independent of the bottle digest. The release script builds and tests the formula, creates the bottle, then reinstalls it by short name. It checks that Homebrew poured the bottle and verifies both app signatures. This check does not constitute Apple notarization.

## Publishing a release

1. Bump the version in `Sources/badgefold.swift`. Run the **Homebrew bottle** workflow manually for an unpublished rehearsal. Download the `badgefold-release` artifact and review its formula, source ZIP, bottle and checksums.
2. Push a matching `vX.Y.Z` tag when ready. The workflow rebuilds on GitHub's [Apple silicon runner](https://github.com/actions/runner-images#available-images) and creates a **draft** GitHub release. It does not publish the release or change a branch.
3. Download the artifact from the **tag run**. Run `shasum -a 256 -c SHA256SUMS` in its directory. Check the draft contains those exact archives and checksums. Each run can produce a different bottle digest.
4. Publish the reviewed draft. Copy the matching `Formula/badgefold.rb` from that same artifact to the tap's default branch in a reviewed change. If releasing manually, take both archives, `SHA256SUMS` and the matching formula from a single `dist/release` directory. Never mix build outputs.
5. Verify the published paths with a fresh Homebrew installation following the README. Check that Homebrew reports a bottle pour, then run `brew test jmtecera/tools/badgefold` and `badgefold --version`.

An installed bottle avoids local compilation. The private cache test cannot verify public asset availability or another Mac's security policy. Verify first-run behavior on a separate Mac before claiming compatibility.
