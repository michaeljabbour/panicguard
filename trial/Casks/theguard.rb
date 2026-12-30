cask "theguard" do
  version "0.6.1"
  sha256 "aff13e0f4d58815847bbddab933ee89f6c4d64af69b660adac47c655686d9305"

  url "https://github.com/michaeljabbour/theguard/releases/download/v#{version}/TheGuard-#{version}.dmg",
      verified: "github.com/michaeljabbour/theguard/"
  name "TheGuard"
  desc "Shows what uses memory, who is watching and what AI agents are doing"
  homepage "https://michaeljabbour.github.io/theguard/"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sonoma

  app "TheGuard.app"

  # Asked to quit, it resumes every app it paused. TERM does the same if the terminal isn't allowed to ask.
  uninstall quit:   "io.github.michaeljabbour.theguard",
            signal: ["TERM", "io.github.michaeljabbour.theguard"]

  zap trash: [
    "~/.theguard-health",
    "~/Library/Application Support/TheGuard",
    "~/Library/Caches/io.github.michaeljabbour.theguard",
    "~/Library/HTTPStorages/io.github.michaeljabbour.theguard",
    "~/Library/Preferences/io.github.michaeljabbour.theguard.plist",
    "~/Library/Saved Application State/io.github.michaeljabbour.theguard.savedState",
  ]

  caveats <<~EOS
    If you connect AI agents to TheGuard, disconnect them in its settings
    before you uninstall it. Otherwise they keep looking for the app.
  EOS
end
