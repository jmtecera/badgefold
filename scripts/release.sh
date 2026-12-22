#!/bin/bash
# Stage a tested bottle and the matching formula. Never commit or upload.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
repo=jmtecera/badgefold
tap=jmtecera/tools
formula=$tap/badgefold
version=$(sed -n 's/^let version = "\([^"]*\)"$/\1/p' Sources/badgefold.swift)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
if [[ -n "${RELEASE_TAG:-}" && "$RELEASE_TAG" != "v$version" ]]; then
    echo "Tag $RELEASE_TAG does not match BadgeFold $version." >&2
    exit 1
fi
if [[ $(uname -m) != arm64 || $(sw_vers -productVersion) != 27.* ]]; then
    echo 'Build the arm64_golden_gate bottle on an Apple silicon Mac running macOS 27.' >&2
    exit 1
fi
base="https://github.com/$repo/releases/download/v$version"
source="badgefold-$version.zip"
sh scripts/source.sh
source_sha=$(cut -d ' ' -f1 "dist/$source.sha256")

# The build and the clean pour both use an isolated, disposable Homebrew.
# Its prefix goes in the receipt, so keep it outside personal directories.
work=$(mktemp -d /Users/Shared/.badgefold-release.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_DEVELOPER=1
export HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_AUTOREMOVE=1 HOMEBREW_NO_ENV_HINTS=1
# GitHub's build machine can be older than the macOS that BadgeFold needs.
export HOMEBREW_BADGEFOLD_RELEASE_BUILD=1
original=$(brew --repository)
prefix="$work/brew"
git clone --quiet --shared "$original" "$prefix"
for dir in portable-ruby bundle; do
    vendor=Library/Homebrew/vendor/$dir
    if [[ -d "$original/$vendor" ]]; then
        mkdir -p "$prefix/$vendor"
        cp -R "$original/$vendor/." "$prefix/$vendor/"
    fi
done
export PATH="$prefix/bin:$PATH" XDG_CONFIG_HOME="$work/config"
export HOMEBREW_CACHE="$work/cache" HOMEBREW_TEMP="$work/tmp" HOMEBREW_LOGS="$work/logs"
mkdir -p "$prefix/Cellar" "$XDG_CONFIG_HOME" "$HOMEBREW_CACHE" "$HOMEBREW_TEMP" "$HOMEBREW_LOGS"
[[ $(command -v brew) == "$prefix/bin/brew" && $(brew --prefix) == "$prefix" &&
   $(brew --repository) == "$prefix" && $(brew --cache) == "$work/cache" &&
   $(brew --cellar) == "$prefix/Cellar" ]] || { echo "Homebrew is not isolated." >&2; exit 1; }
tapdir=$(brew --repository "$tap")
[[ "$tapdir" == "$prefix/Library/Taps/jmtecera/homebrew-tools" && ! -e "$tapdir" ]]
mkdir -p "$tapdir/Formula" "$work/bottles" "$work/stage/Formula"
git init -q -b main "$tapdir"
git -C "$tapdir" remote add origin "https://github.com/$repo.git"
recipe="$tapdir/Formula/badgefold.rb"
cat > "$recipe" <<RUBY
# Homebrew only compares major versions. BadgeFold can't run on 27.0 to 27.2.
# Only scripts/release.sh sets the variable, to build and test on an older 27.x.
class BadgefoldMacosRequirement < Requirement
  fatal true
  satisfy(build_env: false) do
    MacOS.full_version >= "27.3" || ENV.key?("HOMEBREW_BADGEFOLD_RELEASE_BUILD")
  end

  def message
    "BadgeFold needs macOS 27.3 or later. Update in System Settings > General > Software Update."
  end
end

class Badgefold < Formula
  desc "Manage the macOS menu bar app control indicator"
  homepage "https://github.com/$repo"
  url "$base/$source"
  sha256 "$source_sha"
  license "MIT"

  depends_on arch: :arm64
  depends_on macos: :golden_gate
  depends_on BadgefoldMacosRequirement

  def install
    system "make"
    libexec.install ".build/BadgeFold.app"
    bin.install_symlink libexec/"BadgeFold.app/Contents/MacOS/badgefold"
  end

  def caveats
    <<~EOS
      To open BadgeFold, run badgefold --gui.

      If you use Reapply after unlock, run badgefold status after upgrading.
      If it recommends a helper update, turn Reapply after unlock off and back on
      in the updated app, or run badgefold icon stop and then badgefold icon keep --prompt.

      If you enable the login helper, run badgefold icon stop before brew uninstall badgefold.
    EOS
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "icon restore", shell_output("#{bin}/badgefold --help")
    assert_path_exists libexec/"BadgeFold.app/Contents/Helpers/BadgeFold Helper.app/Contents/MacOS/BadgeFoldHelper"
  end
end
RUBY

# The GitHub release does not exist yet. Seed only the private download
# cache so Homebrew checks the same published URLs, filenames and hashes.
seed_cache() {
    local location
    location=$(brew --cache "$1" "$formula")
    [[ "$location" == "$work/cache/downloads/"* && "$location" == *"--${2##*/}" ]]
    mkdir -p "$(dirname "$location")"
    cp "$2" "$location"
}

brew trust --formula "$formula"
seed_cache --build-from-source "$root/dist/$source"
brew install --build-bottle "$formula"
brew test "$formula"
keg="$prefix/Cellar/badgefold/$version"
sh scripts/package-app.sh verify "$keg/libexec/BadgeFold.app"
cd "$work/bottles"
brew bottle --json --no-rebuild --root-url="$base" "$formula"
brew bottle --merge --write --no-commit ./*.bottle.json

# brew bottle writes two dashes locally but requests one in a release URL.
# Use Homebrew's metadata for both names. The JSON stays on the builder.
bottle=$(python3 - ./*.bottle.json "$formula" "$version" <<'PY'
import hashlib, json, pathlib, sys, tarfile
data = json.loads(pathlib.Path(sys.argv[1]).read_text())[sys.argv[2]]["bottle"]
artifact = data["tags"]["arm64_golden_gate"]
name = f"badgefold-{sys.argv[3]}.arm64_golden_gate.bottle.tar.gz"
if artifact["filename"] != name or artifact.get("cellar", data.get("cellar")) != "any_skip_relocation":
    raise SystemExit("Unexpected bottle name or non-relocatable bottle")
path = pathlib.Path(artifact["local_filename"])
if path.name != str(path) or hashlib.sha256(path.read_bytes()).hexdigest() != artifact["sha256"]:
    raise SystemExit("Invalid Homebrew bottle metadata")
with tarfile.open(path, "r:gz") as archive:
    for member in archive:
        if member.isfile() and str(pathlib.Path.home()).encode() in archive.extractfile(member).read():
            raise SystemExit(f"Personal home path in {member.name}")
path.rename(name)
print(name)
PY
)

[[ $(brew --cellar) == "$prefix/Cellar" && -f "$keg/INSTALL_RECEIPT.json" ]]
brew uninstall "$formula"
brew trust --formula "$formula"
seed_cache --force-bottle "$work/bottles/$bottle"
# Use the normal user command, without --force-bottle. Reject a source fallback.
brew install badgefold
receipt="$keg/INSTALL_RECEIPT.json"
[[ $(plutil -extract poured_from_bottle raw "$receipt") == true ]]
brew test "$formula"
[[ $("$prefix/bin/badgefold" --version) == "$version" ]]
(cd "$root" && sh scripts/package-app.sh verify "$keg/libexec/BadgeFold.app")
echo "PASS brew installed BadgeFold $version from the bottle"

cp "$recipe" "$work/stage/Formula/badgefold.rb"
cp "$root/dist/$source" "$bottle" "$work/stage/"
cd "$work/stage"
shasum -a 256 "$source" "$bottle" > SHA256SUMS
shasum -c SHA256SUMS
if [[ -e "$root/dist/release" ]]; then
    mkdir -p "$root/.build"
    previous=$(mktemp -d "$root/.build/previous-release.XXXXXX")
    mv "$root/dist/release" "$previous/"
fi
mv "$work/stage" "$root/dist/release"
echo "Review dist/release/Formula/badgefold.rb and its matching assets."
