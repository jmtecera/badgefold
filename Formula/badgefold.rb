class Badgefold < Formula
  desc "Manage the macOS menu bar app control indicator"
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.5.3/badgefold-0.5.3.zip"
  sha256 "8f5288c8efee3a54692140207dec2cc564186693b9b70e88153c2f547cf897e9"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.5.3"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "cdd3e4556700073943489274eac81c24d010424bb11b368dacf0e3c1a78507e8"
  end

  depends_on arch: :arm64
  depends_on macos: :golden_gate

  def install
    system "make"
    libexec.install ".build/BadgeFold.app"
    bin.install_symlink libexec/"BadgeFold.app/Contents/MacOS/badgefold"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "icon restore", shell_output("#{bin}/badgefold --help")
  end
end
