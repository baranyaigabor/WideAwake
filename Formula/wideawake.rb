# Homebrew formula for the `wideawake` command line tool.
#
# Install with:
#   brew tap baranyaigabor/wideawake https://github.com/baranyaigabor/WideAwake.git
#   brew install wideawake
#
# The formula builds only the CLI, using the root Package.swift. The CLI talks to
# the running WideAwake menu bar app, which is installed separately
# (see BUILD_AND_SIGN.md, section 4).
#
# To release a new version, update `revision` and `version` below.
class Wideawake < Formula
  desc "Command-line control for the WideAwake keep-awake menu bar app"
  homepage "https://github.com/baranyaigabor/WideAwake"
  url "https://github.com/baranyaigabor/WideAwake.git",
      revision: "d34cbacdfd375c3886105eee099302dcf2d2c264"
  version "1.0.0"
  license "MIT"
  head "https://github.com/baranyaigabor/WideAwake.git", branch: "main"

  depends_on xcode: ["15.3", :build]
  depends_on macos: :ventura

  def install
    system "swift", "build", "--disable-sandbox", "--configuration", "release"
    bin.install ".build/release/wideawake"
  end

  test do
    assert_match "USAGE: wideawake", shell_output("#{bin}/wideawake --help")
  end
end
