cask "aitokenbar" do
  version "1.17"
  sha256 :no_check

  url "https://github.com/serefkaynak/AITokenBar/releases/download/v#{version}/AITokenBar.dmg"
  name "AI Token Bar"
  desc "Menu bar rings for Claude, ChatGPT and other AI token usage and limits"
  homepage "https://github.com/serefkaynak/AITokenBar"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sonoma

  app "AITokenBar.app"

  # The app is not notarized by Apple; without this macOS refuses the first launch.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/AITokenBar.app"]
  end

  uninstall quit: "local.aitokenbar"

  zap trash: [
    "~/Library/Application Support/AITokenBar",
    "~/Library/Preferences/local.aitokenbar.plist",
  ]
end
