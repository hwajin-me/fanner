cask "fanner" do
  version "2.5.1"
  # Version and checksum are updated by the release workflow.
  sha256 "1e5f86be13fb5d95e21c314475b6280031cfaa7589d4964316950f97abac31f7"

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
