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
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.6.3/badgefold-0.6.3.zip"
  sha256 "6ade689fde18088700c2d0dc40a3972671c3908e2a5b88fcca45deb3a1c58e26"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.6.3"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "4d86fd671f17904a091c859fa723534025c0a5c6de9e8bb7068ed9c7e5e14e3d"
  end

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

      If you use Reapply after unlock, open BadgeFold after upgrading. If Update
      appears next to that switch, click it. From Terminal, run badgefold status
      and follow its steps.

      If you enable the login helper, run badgefold icon stop before brew uninstall badgefold.
    EOS
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "icon restore", shell_output("#{bin}/badgefold --help")
    assert_path_exists libexec/"BadgeFold.app/Contents/Helpers/BadgeFold Helper.app/Contents/MacOS/BadgeFoldHelper"
  end
end
