cask "fanner" do
  version "2.5.2"
  # Version and checksum are updated by the release workflow.
  sha256 "a216f98d476b736feee5dfaf211ce3b1d92c87fe358d1c9c78fa5b6cd45ecc65"

  url "https://github.com/hwajin-me/fanner/releases/download/v#{version}/Fanner.dmg"
  name "Fanner"
  desc "Fan monitoring and control with curves and profiles"
  homepage "https://github.com/hwajin-me/fanner"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :ventura

  app "Fanner.app"

  uninstall quit: "us.myong.Fanner"

  zap delete: "/Library/PrivilegedHelperTools/us.myong.Fanner.smc-helper.*",
      trash:  [
        "~/Library/Preferences/us.myong.Fanner.plist",
        "~/Library/Saved Application State/us.myong.Fanner.savedState",
      ]
end
