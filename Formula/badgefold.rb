class Badgefold < Formula
  desc "Manage the macOS menu bar app control indicator"
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.6.0/badgefold-0.6.0.zip"
  sha256 "b2b62ac14719fca2ac71ca9873094d5d64bd412efd87d676cb0486843fb67f01"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.6.0"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "7ce94d9c5e53413b143c425ce6dfadf5213cc59df7373d5cc51e74b3e500dfaf"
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
      If you enable the login helper, run badgefold icon stop before brew uninstall badgefold.
    EOS
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "icon restore", shell_output("#{bin}/badgefold --help")
    assert_path_exists libexec/"BadgeFold.app/Contents/Helpers/BadgeFold Helper.app/Contents/MacOS/BadgeFoldHelper"
  end
end
