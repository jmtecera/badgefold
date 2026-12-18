class Badgefold < Formula
  desc "Manage the macOS menu bar app control indicator"
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.6.1/badgefold-0.6.1.zip"
  sha256 "d699f07921aaeea48361bbc76b9cd55a0e47fceca1756b0a3f2b26b2d83f009c"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.6.1"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "7516308102d76f2289702269035c9da9a70e7ad1f7245ce3c952d6b9ca1ae425"
  end

  depends_on arch: :arm64
  depends_on macos: :golden_gate

  def install
    system "make"
    libexec.install ".build/BadgeFold.app"
    bin.install_symlink libexec/"BadgeFold.app/Contents/MacOS/badgefold"
  end

  def caveats
    <<~EOS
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
