#!/bin/sh
# Package the complete review tree, including the release tooling, without any Git history.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
mkdir -p dist
stage=$(mktemp -d "$root/dist/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
for f in .gitignore .github/actionlint.yaml .github/workflows/bottle.yml \
  README.md LICENSE CONTRIBUTING.md Makefile Sources/*.swift Sources/Info.plist \
  Helper/Info.plist Helper/com.github.jmtecera.badgefold.helper.reapply.plist Tests/*.swift Tests/Terminal.py \
  Formula/badgefold.rb scripts/archive.sh scripts/bundle.sh scripts/source.sh scripts/release.sh \
  scripts/package-app.sh docs/guide.md docs/assets/badgefold.png docs/assets/badgefold.svg \
  docs/assets/menu-bar.svg docs/assets/setup.png docs/assets/terminal.png docs/assets/window.png; do
    test -f "$f" && test ! -L "$f" || { echo "Missing or unexpected file: $f" >&2; exit 1; }
    mkdir -p "$stage/badgefold/$(dirname "$f")"
    cp "$f" "$stage/badgefold/$f"
done
(cd "$stage" && COPYFILE_DISABLE=1 zip -q -X -r badgefold.zip badgefold)
mv "$stage/badgefold.zip" dist/badgefold.zip
(cd dist && shasum -a 256 badgefold.zip > badgefold.zip.sha256 && shasum -c badgefold.zip.sha256)
