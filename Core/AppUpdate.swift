import Foundation

enum AppUpdate {
    static let repository = "hwajin-me/homebrew-tap"
    static let latestReleaseURL = URL(string: "https://raw.githubusercontent.com/hwajin-me/homebrew-tap/main/updates/fanner.json")!
    static let caskURL = URL(string: "https://raw.githubusercontent.com/\(repository)/main/Casks/fanner.rb")!

    // Read only the two literal fields in the central tap. Never execute Ruby.
    static func caskRelease(_ data: Data) -> AppRelease? {
        guard data.count <= 16_384, let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines)
        func literal(_ key: String) -> String? {
            let prefix = "  \(key) \""
            let matches = lines.filter { $0.hasPrefix(prefix) }
            guard matches.count == 1, let line = matches.first, line.hasSuffix("\"") else { return nil }
            return String(line.dropFirst(prefix.count).dropLast())
        }
        guard lines.first == "cask \"fanner\" do",
              let version = literal("version"), version.count <= 48,
              version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              let hash = literal("sha256"),
              let page = URL(string: "https://github.com/\(repository)/releases/tag/fanner-v\(version)"),
              let url = URL(string: "https://github.com/\(repository)/releases/download/fanner-v\(version)/Fanner.dmg")
        else { return nil }
        let asset = AppRelease.Asset(name: "Fanner.dmg", downloadURL: url, digest: "sha256:" + hash)
        guard asset.sha256 != nil else { return nil }
        return AppRelease(tagName: "v" + version, htmlURL: page, draft: false, prerelease: false, assets: [asset])
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ value: String) -> [UInt64]? {
            let version = value.hasPrefix("v") ? String(value.dropFirst()) : value
            guard !version.isEmpty else { return nil }
            let segments = version.split(separator: ".", omittingEmptySubsequences: false)
            var result: [UInt64] = []
            for segment in segments {
                guard segment.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt64(segment) else { return nil }
                result.append(number)
            }
            return result
        }
        guard let lhs = parts(candidate), let rhs = parts(current) else { return false }
        for index in 0..<max(lhs.count, rhs.count) {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host == "github.com",
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.fragment == nil else { return false }
        let prefix = "/\(repository)/releases/download/"
        let path = components.percentEncodedPath
        // Reject encoded path separators, dot-segments and ambiguous spellings.
        guard path.hasPrefix(prefix), !path.contains("%"), !path.contains("//"),
              !path.split(separator: "/").contains(".."),
              !path.split(separator: "/").contains("."),
              path.dropFirst(prefix.count).split(separator: "/").count == 2 else { return false }
        return true
    }

    static func parse(_ data: Data) throws -> AppRelease {
        try JSONDecoder().decode(AppRelease.self, from: data)
    }
}

struct AppRelease: Decodable {
    let tagName: String
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    struct Asset: Decodable {
        let name: String
        let downloadURL: URL
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, digest
            case downloadURL = "browser_download_url"
        }

        var sha256: String? {
            guard let digest, digest.hasPrefix("sha256:") else { return nil }
            let hash = String(digest.dropFirst("sha256:".count))
            guard hash.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
            return hash.lowercased()
        }
    }

    enum CodingKeys: String, CodingKey {
        case draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }

    var dmgAsset: Asset? {
        assets.first { $0.name.lowercased().hasSuffix(".dmg") && AppUpdate.isTrustedDownloadURL($0.downloadURL) }
    }
}
