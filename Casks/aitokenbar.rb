cask "aitokenbar" do
  version "1.34"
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

  uninstall quit: "local.aitokenbar"

  zap trash: [
    "~/Library/Application Support/AITokenBar",
    "~/Library/Preferences/local.aitokenbar.plist",
  ]
end
