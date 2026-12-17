class Badgefold < Formula
  desc "Control the macOS menu bar activity badge from Terminal"
  homepage "https://github.com/jmtecera/badgefold"
  url "https://github.com/jmtecera/badgefold/releases/download/v0.3.0/badgefold-0.3.0.zip"
  sha256 "758d0ab9ddf450dd96ca9a097d1440a072e0d9177b636510272a475bbce5a5b3"
  license "MIT"

  bottle do
    root_url "https://github.com/jmtecera/badgefold/releases/download/v0.3.0"
    sha256 cellar: :any_skip_relocation, arm64_golden_gate: "93b5d0d1de9e6b3de2f907df749796afbded3292bd495cd4f067a2d98d6f2443"
  end

  depends_on arch: :arm64
  depends_on macos: :golden_gate

  def install
    system "make"
    bin.install ".build/badgefold"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/badgefold --version").strip
    assert_match "icon restore", shell_output("#{bin}/badgefold --help")
  end
end
