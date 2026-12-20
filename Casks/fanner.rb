cask "fanner" do
  version "2.4.0"
  # Version and checksum are updated by the release workflow.
  sha256 "afaecd0e8ba34aa827ef69b2b29fcb465fb3c7738aa0a3de5202cabb91a7660d"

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
