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
  url "https://github.com/jmtecera/badgefold/releases/download/v0.6.2/badgefold-0.6.2.zip"
  sha256 "e94ef0f9fa359a22241e7a309b5f31bdf0f658a8f726c10a4a7537c875b3aa4c"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.6.2"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "99f8bc3e6441dea40af29ea9faaca050ac2c12710cc948400a9f1d0900d0db0f"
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
