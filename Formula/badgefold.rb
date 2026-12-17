class Badgefold < Formula
  desc "Manage the macOS menu bar app control indicator"
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.5.2/badgefold-0.5.2.zip"
  sha256 "e43a14c7ac7a51b56a8b2fd2607e2a06ae58e747dcdb6a9f655dde96a0c70074"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.5.2"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "68881c4f2416cbee5af2f9e3256cbf10d985aa4f034cdf5fef70310008c0f454"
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
