#!/bin/sh
# Exercise the signed package and installer without launching the app or using
# the real user's Applications, command directory or saved access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "$PWD/.build/package-tests.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export HOME="$work/Temporary Home"
mkdir "$HOME"
bundle=.build/BadgeFold.app
binary=BadgeFold.app/Contents/MacOS/badgefold

package() { sh scripts/package-app.sh "$@"; }
reject() {
    expected=$1
    shift
    if package "$@" >"$work/output" 2>&1; then
        echo "FAIL unexpectedly accepted $*" >&2
        exit 1
    fi
    grep -Fq "$expected" "$work/output" || { cat "$work/output" >&2; exit 1; }
}

package verify "$bundle"
version=$(sed -n 's/^let version = "\([^"]*\)"$/\1/p' Sources/Common.swift)
for key in CFBundleVersion CFBundleShortVersionString; do
    [ "$(plutil -extract "$key" raw "$bundle/Contents/Info.plist")" = "$version" ]
done
[ "$(plutil -extract CFBundleExecutable raw "$bundle/Contents/Info.plist")" = badgefold ]
[ "$(readlink .build/badgefold)" = "$binary" ]
[ "$(find "$bundle" -type f -perm -100)" = ".build/$binary" ]
echo "PASS signed standalone app has one executable and the right version"

copy="$work/BadgeFold.app"
cp -Rp "$bundle" "$copy"
for component in Helpers Library/LaunchAgents Library/LoginItems; do
    mkdir -p "$copy/Contents/$component"
    reject "Unexpected background component" verify "$copy"
    rmdir "$copy/Contents/$component"
    echo "PASS package rejects $component"
done

prefix="$work/Test Prefix"
app="$prefix/Applications/BadgeFold.app"
cli="$prefix/bin/badgefold"
for attempt in install reinstall; do
    package install "$prefix/" >/dev/null
    package verify "$app"
    [ "$(readlink "$cli")" = "../Applications/$binary" ]
    cmp "$cli" ".build/$binary"
    echo "PASS $attempt creates a working relative command link"
done
touch "$prefix/bin/other"
package uninstall "$prefix"
[ ! -L "$cli" ] && [ ! -e "$app" ] && [ -f "$prefix/bin/other" ] || exit 1
echo "PASS uninstall removes only BadgeFold"

support="$HOME/Library/Application Support/BadgeFold"
mkdir -p "$support"
echo fixture >"$support/menu-bar.bookmark"
package install "$HOME/.local" >/dev/null
package verify "$HOME/Applications/BadgeFold.app"
[ "$(readlink "$HOME/.local/bin/badgefold")" = "../../Applications/$binary" ]
cmp "$HOME/.local/bin/badgefold" ".build/$binary"
package uninstall "$HOME/.local" 2>"$work/output"
grep -Fq "badgefold show" "$work/output"
[ "$(cat "$support/menu-bar.bookmark")" = fixture ]
echo "PASS per-user uninstall warns about restore and preserves the saved grant"

refuse_both() {
    reject "$1" install "$prefix"
    reject "$1" uninstall "$prefix"
}
mkdir -p "$app/Contents"
cp "$bundle/Contents/Info.plist" "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string org.example.other "$app/Contents/Info.plist"
refuse_both "Unexpected app"
[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = org.example.other ]
mv "$app" "$work/other.app"
echo "PASS install and uninstall preserve an unrelated app"

ln -s "$work/other.app" "$app"
refuse_both "Unexpected link"
[ "$(readlink "$app")" = "$work/other.app" ]
unlink "$app"
echo "PASS install and uninstall refuse a linked app"

ln -s other "$cli"
refuse_both "Unrelated link"
[ "$(readlink "$cli")" = other ] && [ -f "$prefix/bin/other" ] || exit 1
unlink "$cli"
echo "PASS install and uninstall preserve unrelated command links"

mv "$prefix/bin" "$work/elsewhere"
ln -s "$work/elsewhere" "$prefix/bin"
refuse_both "Unexpected link at $prefix/bin"
[ "$(readlink "$prefix/bin")" = "$work/elsewhere" ] && [ ! -L "$work/elsewhere/badgefold" ] || exit 1
unlink "$prefix/bin"
mv "$work/elsewhere" "$prefix/bin"
echo "PASS install and uninstall refuse a redirected command directory"

ln -s "../libexec/badgefold/$binary" "$cli"
mkdir -p "$work/legacy/badgefold"
cp -Rp "$bundle" "$work/legacy/badgefold/BadgeFold.app"
for path in libexec libexec/badgefold; do
    mkdir -p "$(dirname "$prefix/$path")"
    target="$work/legacy"
    if [ "$path" = libexec/badgefold ]; then target="$target/badgefold"; fi
    ln -s "$target" "$prefix/$path"
    refuse_both "Unexpected link in the legacy install"
    [ "$(readlink "$prefix/$path")" = "$target" ]
    cmp "$cli" ".build/$binary"
    unlink "$prefix/$path"
    echo "PASS install and uninstall refuse a redirected $path directory"
done
mv "$work/legacy/badgefold" "$prefix/libexec/badgefold"
package install "$prefix" >/dev/null
[ ! -e "$prefix/libexec/badgefold/BadgeFold.app" ] && [ "$(readlink "$cli")" = "../Applications/$binary" ] || exit 1
package verify "$app"
package uninstall "$prefix"
echo "PASS a genuine legacy install moves to the standalone layout"

rmdir "$prefix/Applications"
ln -s "$work" "$prefix/Applications"
refuse_both "Unexpected applications directory link"
[ "$(readlink "$prefix/Applications")" = "$work" ]
package verify "$copy"
echo "PASS install and uninstall refuse a redirected Applications folder"
