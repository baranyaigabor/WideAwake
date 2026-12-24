# Homebrew formula for the `wideawake` command line tool.
#
# Install with:
#   brew tap baranyaigabor/wideawake https://github.com/baranyaigabor/WideAwake.git
#   brew install --HEAD baranyaigabor/wideawake/wideawake
#
# The formula builds only the CLI (the `WideAwakeCLI` target). The CLI talks to
# the running WideAwake menu bar app through ~/Library/Application Support/WideAwake/control.sock,
# so the app itself must be installed separately (see BUILD_AND_SIGN.md, section 4).
class Wideawake < Formula
  desc "Command-line control for WideAwake, a keep-awake menu bar app for macOS"
  homepage "https://github.com/baranyaigabor/WideAwake"
  head "https://github.com/baranyaigabor/WideAwake.git", branch: "main"

  depends_on xcode: ["15.0", :build]
  depends_on "xcodegen" => :build
  depends_on macos: :ventura

  def install
    system "xcodegen", "generate", "--spec", "project.yml"

    xcodebuild "-project", "WideAwake.xcodeproj",
               "-target", "WideAwakeCLI",
               "-configuration", "Release",
               "SYMROOT=#{buildpath}/build",
               "CODE_SIGNING_ALLOWED=NO",
               "CODE_SIGN_IDENTITY=-",
               "build"

    bin.install "build/Release/wideawake"
  end

  test do
    assert_match "USAGE: wideawake", shell_output("#{bin}/wideawake --help")
  end
end
