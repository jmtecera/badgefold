# Contributing to BadgeFold

For bug reports, include your macOS build, terminal, BadgeFold version, keys or command used, and what stayed visible. Redact personal paths and app names. Keep preference files and the undo record private.

## Development

On an Apple silicon Mac with macOS 27.3 or later, install Apple's Command Line Tools for the Swift compiler and Make. There are no Swift package dependencies. Open Terminal in the extracted source directory.

```sh
make
make test
make test-terminal
.build/badgefold
```

Use `make install` for a per-user copy in `~/.local/bin` and `make uninstall` to remove it. If you already use the Homebrew formula, run `./.build/badgefold` directly instead to avoid shadowing it.

Both test suites use temporary settings. The terminal suite needs Python 3 and checks keyboard navigation, resizing, color, interrupts and terminal cleanup. Run `make test-picker` explicitly to verify file preselection in a logged-in desktop session. It opens two dialogs on temporary items and cancels them.

Keep the optional icon change separate from the count. Only **P** or `--prompt` may open a macOS picker. Update the [guide](docs/guide.md) for any new commands or keys.

## Building a bottle

Use an Apple silicon Mac running macOS 27, with Homebrew 7, Python 3 and Swift installed. The build targets macOS 27.0 so GitHub's hosted Mac can test the executable. The app checks for 27.3 before touching live preferences.

- `make release` runs the tests and builds the source ZIP and bottle in an isolated Homebrew prefix. The script uses a private directory under `/Users/Shared` to keep personal paths out of the package. Homebrew may download metadata and its own build dependencies.
- `make archive` creates `dist/badgefold.zip`, a separate snapshot of the complete project for review. It includes the workflow and formula.
- `make bundle` optionally exports Git history from a clean, committed main branch. Only share it if the entire history is intended for publication.

For a release, the formula's source ZIP contains the Makefile, Swift sources, license and tests. It excludes the formula so the source digest is independent of the bottle digest. The release script preloads these exact assets in a private download cache. It builds with `brew install --build-bottle`, tests the build, runs `brew bottle`, then uninstalls and reinstalls by short name. It checks that Homebrew actually poured the bottle, runs the formula tests and checks the local code signature. The signature check does not constitute Apple notarization.

## Publishing a release

1. Bump the version in `Sources/badgefold.swift`. Run the **Homebrew bottle** workflow manually for an unpublished rehearsal. Download the `badgefold-release` artifact and review its formula, source ZIP, bottle and checksums.
2. Push a matching `vX.Y.Z` tag when ready. The workflow rebuilds on GitHub's [Apple silicon runner](https://github.com/actions/runner-images#available-images) and creates a **draft** GitHub release. It does not publish the release or change a branch.
3. Download the artifact from the **tag run**. Run `shasum -a 256 -c SHA256SUMS` in its directory. Check the draft contains those exact archives and checksums. Each run can produce a different bottle digest.
4. Publish the reviewed draft. Copy the matching `Formula/badgefold.rb` from that same artifact to the tap's default branch in a reviewed change. If releasing manually, take both archives, `SHA256SUMS` and the matching formula from a single `dist/release` directory. Never mix build outputs.
5. Verify the published paths with a fresh Homebrew installation following the README. Check that Homebrew reports a bottle pour, then run `brew test jmtecera/tools/badgefold` and `badgefold --version`.

An installed bottle avoids local compilation. The private cache test cannot verify public asset availability or another Mac's security policy. Verify first-run behavior on a separate Mac before claiming compatibility.
