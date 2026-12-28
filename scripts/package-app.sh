#!/bin/sh
# The native window and command-line subcommands share one signed executable.
set -eu

fail() { printf '%s\n' "$*" >&2; exit 1; }

identifier=com.github.jmtecera.badgefold
binary=BadgeFold.app/Contents/MacOS/badgefold

# Check the same layout for a local build, an installed copy and the bottle.
verify_package() {
    [ -x "$1/Contents/MacOS/badgefold" ] && [ -s "$1/Contents/Resources/BadgeFold.icns" ] ||
        fail "Incomplete BadgeFold app."
    [ ! -e "$1/Contents/Helpers" ] && [ ! -e "$1/Contents/Library/LaunchAgents" ] &&
        [ ! -e "$1/Contents/Library/LoginItems" ] || fail "Unexpected background component."
    [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" = "$identifier" ] ||
        fail "Unexpected bundle identifier."
    /usr/bin/codesign --verify --strict "$1"
}

if [ "${1:-}" = verify ]; then
    [ -n "${2:-}" ] || fail "Specify a BadgeFold.app to verify."
    verify_package "$2"
    exit 0
fi

if [ "${1:-}" = build ]; then
    work=$(mktemp -d .build/package.XXXXXXXX)
    trap 'rm -rf "$work"' EXIT
    app="$work/BadgeFold.app"
    icons="$work/BadgeFold.iconset"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
    install -m 644 LICENSE NOTICES.txt "$app/Contents/Resources/"
    install -m 755 .build/badgefold-bin "$work/$binary"
    info="$app/Contents/Info.plist"
    cp Sources/Info.plist "$info"
    version=$(sed -n 's/^let version = "\([^"]*\)"$/\1/p' Sources/Common.swift)
    [ -n "$version" ] || fail "Missing BadgeFold version"
    for key in CFBundleShortVersionString CFBundleVersion; do
        /usr/bin/plutil -replace "$key" -string "$version" "$info"
    done
    for size in 16 32 128 256 512; do
        base="$icons/icon_${size}x${size}"
        /usr/bin/sips -z "$size" "$size" docs/assets/badgefold.png --out "$base.png" >/dev/null
        retina=$((size * 2))
        /usr/bin/sips -z "$retina" "$retina" docs/assets/badgefold.png --out "$base@2x.png" >/dev/null
    done
    /usr/bin/iconutil -c icns "$icons" -o "$app/Contents/Resources/BadgeFold.icns"
    /usr/bin/codesign --force --sign - --timestamp=none "$app"
    verify_package "$app"
    # Replace only the build outputs, after signing succeeds.
    if [ -e .build/BadgeFold.app ]; then mv .build/BadgeFold.app "$work/old.app"; fi
    mv "$app" .build/BadgeFold.app
    ln -sfn "$binary" .build/badgefold
    exit 0
fi

case "${1:-}" in
    install|uninstall) [ -n "${2:-}" ] || fail "Specify an installation prefix." ;;
    *) fail "Usage: sh scripts/package-app.sh build | verify APP | install PREFIX | uninstall PREFIX" ;;
esac
prefix=${2%/}
[ -n "$prefix" ] || fail "Specify a non-root installation prefix."
cli="$prefix/bin/badgefold"
if [ "$prefix" = "$HOME/.local" ]; then
    apps="$HOME/Applications"
    link="../../Applications/$binary"
else
    apps="$prefix/Applications"
    link="../Applications/$binary"
fi
app="$apps/BadgeFold.app"
legacy=""

check_bundle() {
    [ ! -L "$1" ] || fail "Unexpected link at $1. Leaving it alone."
    if [ -e "$1" ]; then
        info="$1/Contents/Info.plist"
        [ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$info")" = "$identifier" ] &&
            [ "$(/usr/bin/plutil -extract CFBundleExecutable raw "$info")" = badgefold ] &&
            /usr/bin/codesign --verify --strict "$1" ||
            fail "Unexpected app at $1. Leaving it alone."
    fi
}

[ ! -L "$apps" ] || fail "Unexpected applications directory link at $apps."
[ ! -L "$prefix/bin" ] || fail "Unexpected link at $prefix/bin."
check_bundle "$app"

# A prior standalone binary must look like BadgeFold. Never execute an
# unknown existing file to decide whether it is safe to replace.
if [ -L "$cli" ]; then
    case "$(readlink "$cli")" in
        "$link") ;;
        "../libexec/badgefold/$binary")
            legacy="$prefix/libexec/badgefold/BadgeFold.app"
            [ ! -L "$prefix/libexec" ] && [ ! -L "$prefix/libexec/badgefold" ] || fail "Unexpected link in the legacy install."
            check_bundle "$legacy" ;;
        *) fail "Unrelated link at $cli. Leaving it alone." ;;
    esac
elif [ -e "$cli" ]; then
    if ! { [ -f "$cli" ] && [ -x "$cli" ] &&
           /usr/bin/file -b "$cli" | grep -q 'Mach-O' &&
           LC_ALL=C grep -aqF 'APIUsageLiveActivityHiddenClients' "$cli" &&
           LC_ALL=C grep -aqF 'com.apple.accessibility.AXVisualSupportAgent' "$cli"; }; then
        fail "Unrecognized executable at $cli. Leaving it alone."
    fi
fi

if [ "$1" = uninstall ]; then
    if [ "$prefix" = "$HOME/.local" ]; then
        support="$HOME/Library/Application Support/BadgeFold"
        if [ -e "$support/menu-bar.bookmark" ] || [ -e "$support/restore.json" ]; then
            echo "If you want to restore the badge, run badgefold show before removing the app." >&2
        fi
    fi
    rm -f "$cli"
    if [ -d "$app" ]; then rm -rf "$app"; fi
    if [ -n "$legacy" ]; then rm -rf "$legacy"; fi
    exit 0
fi

mkdir -p "$apps" "$prefix/bin"
work=$(mktemp -d "$apps/.badgefold-install.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp -Rp .build/BadgeFold.app "$work/BadgeFold.app"
verify_package "$work/BadgeFold.app"
ln -s "$link" "$work/badgefold"
if [ -d "$app" ]; then mv "$app" "$work/old.app"; fi
if ! mv "$work/BadgeFold.app" "$app" || ! mv -f "$work/badgefold" "$cli"; then
    if [ -d "$work/old.app" ]; then
        trap - EXIT
        if [ -d "$app" ]; then mv "$app" "$work/BadgeFold.app"; fi
        mv "$work/old.app" "$app"
        rm -rf "$work"
    fi
    fail "Could not install BadgeFold."
fi
if [ -n "$legacy" ]; then rm -rf "$legacy"; fi
echo "Installed $app and $cli"
if [ "$(command -v badgefold || true)" != "$cli" ]; then
    echo "To use this copy in your shell, run export PATH=\"$prefix/bin:\$PATH\""
fi
