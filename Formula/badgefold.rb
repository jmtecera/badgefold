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
  url "https://github.com/jmtecera/badgefold/releases/download/v0.8.0/badgefold-0.8.0.zip"
  sha256 "7cf5b721445efd3cfd95ffd5547b40e474be6eaf3d6a00a9ac4e07a33143f0ba"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.8.0"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "91e791605a758ea4895e3dd62d9be5a7ee664519e28b49a356883cc0e0ed3965"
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
      Type badgefold to open the window. Turn on Hide App Control Badge.

      Older settings are restored once, when you change the switch.
      For the terminal menu, run badgefold --tui.

      Run badgefold show before brew uninstall badgefold.
    EOS
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "badgefold hide", shell_output("#{bin}/badgefold --help")
    refute_predicate libexec/"BadgeFold.app/Contents/Helpers", :exist?
  end
end
