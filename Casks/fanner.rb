cask "fanner" do
  version "2.7.0"
  # Version and checksum are updated by the release workflow.
  sha256 "85dcb9de22395bff130c3d5e5cf17c2675ac1f7851df6cd296029c2fe961ba1e"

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
