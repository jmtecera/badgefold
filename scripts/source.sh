#!/bin/sh
# Reproducible formula input. Keep the generated formula out of its own digest.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
umask 022
version=$(sed -n 's/^let version = "\([^"]*\)"$/\1/p' Sources/badgefold.swift)
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || exit 1
name="badgefold-$version"
mkdir -p dist
work=$(mktemp -d "$root/dist/.source.XXXXXX")
trap 'rm -rf "$work"' EXIT
for file in LICENSE Makefile Sources/*.swift Sources/Info.plist \
  Helper/Info.plist Helper/com.github.jmtecera.badgefold.helper.reapply.plist Tests/*.swift Tests/Terminal.py \
  scripts/package-app.sh docs/assets/badgefold.png; do
    test -f "$file" && test ! -L "$file" || exit 1
    dest="$work/$name/$file"
    mkdir -p "$(dirname "$dest")"
    cp "$file" "$dest"
    chmod 644 "$dest"
    touch -t 200001010000 "$dest"
done
# Store entries verbatim to avoid platform-dependent compression differences.
(cd "$work" && find "$name" -type f | sort | zip -q -X -0 "$name.zip" -@)
mv "$work/$name.zip" dist/
(cd dist && shasum -a 256 "$name.zip" > "$name.zip.sha256")
