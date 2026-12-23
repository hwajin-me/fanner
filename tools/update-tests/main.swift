// Run from repository root:
// swiftc tools/update-tests/main.swift Core/AppUpdate.swift -o .build/update-tests && .build/update-tests
import Foundation

var failures = 0
func check(_ value: Bool, _ label: String) {
    print(value ? "ok   \(label)" : "FAIL \(label)")
    if !value { failures += 1 }
}
let json = #"{"tag_name":"v2.10.1","html_url":"https://github.com/hwajin-me/homebrew-tap/releases/tag/fanner-v2.10.1","body":null,"draft":false,"prerelease":false,"assets":[{"name":"notes.zip","browser_download_url":"https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2.10.1/notes.zip","digest":null},{"name":"Fanner.dmg","browser_download_url":"https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2.10.1/Fanner.dmg","digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}"#
let release = try AppUpdate.parse(Data(json.utf8))
check(release.tagName == "v2.10.1" && !release.draft && !release.prerelease, "release metadata")
check(release.htmlURL.absoluteString.contains("/releases/tag/"), "release page")
let flagged = try AppUpdate.parse(Data(json.replacingOccurrences(of: "\"draft\":false,\"prerelease\":false", with: "\"draft\":true,\"prerelease\":true").utf8))
check(flagged.draft && flagged.prerelease, "draft and prerelease flags")
let noDMG = try AppUpdate.parse(Data(json.replacingOccurrences(of: "Fanner.dmg", with: "Fan.Control.zip").utf8))
check(noDMG.dmgAsset == nil, "no DMG available")
check(release.dmgAsset?.name == "Fanner.dmg" && release.dmgAsset?.sha256 == String(repeating: "a", count: 64), "DMG and digest")
check(AppUpdate.isNewer("v2.10.1", than: "2.9"), "numeric version ordering")
check(!AppUpdate.isNewer("2.1", than: "2.1.0") && AppUpdate.isNewer("2.1.1", than: "2.1"), "missing parts are zero")
check(!AppUpdate.isNewer("2.1-beta", than: "2.0") && !AppUpdate.isNewer("2.1", than: "invalid"), "unparsable never newer")
let cask = """
cask "fanner" do
  version "2.10.1"
  sha256 "\(String(repeating: "a", count: 64))"
end
"""
check(AppUpdate.caskRelease(Data(cask.utf8))?.tagName == "v2.10.1", "cask version")
let fallback = AppUpdate.caskRelease(Data(cask.utf8))
check(fallback?.dmgAsset?.sha256 != nil, "cask release with validated checksum")
check(fallback?.dmgAsset?.downloadURL.lastPathComponent == "Fanner.dmg", "fixed Fanner asset")
for bad in [cask.replacingOccurrences(of: "sha256 \"", with: "sha256 \"!"),
            cask.replacingOccurrences(of: "version \"", with: "version \"../"), cask + "\n" + cask] {
    check(AppUpdate.caskRelease(Data(bad.utf8)) == nil, "reject malformed cask metadata")
}
let good = release.dmgAsset!.downloadURL
check(AppUpdate.isTrustedDownloadURL(good), "release download URL")
for invalid in ["http://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg", "https://github.com.evil.test/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg", "https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2/../file.dmg", "https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2%2ffile.dmg", "https://github.com/other/repo/releases/download/fanner-v2/file.dmg", "https://user@github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg", "https://github.com:443/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg", "https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg?query=1", "https://github.com/hwajin-me/homebrew-tap/releases/download/fanner-v2/file.dmg#fragment"] {
    check(!AppUpdate.isTrustedDownloadURL(URL(string: invalid)!), "reject \(invalid)")
}
print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
