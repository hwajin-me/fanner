import AppKit
import Combine
import CryptoKit
import Foundation
import Security

@MainActor final class UpdateController: ObservableObject {
    #if DEBUG
    static func preview(_ value: State) -> UpdateController {
        let service = UpdateController()
        service.state = value
        return service
    }
    #endif

    static let shared = UpdateController()

    enum State {
        case idle, checking, upToDate, available(AppRelease), downloading, installing, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published var checksAutomatically: Bool {
        didSet {
            UserDefaults.standard.set(checksAutomatically, forKey: "checksForUpdates")
            if checksAutomatically { startAutomaticChecks() }
            else { scheduler?.invalidate(); scheduler = nil }
        }
    }

    /// Runs right before the installed app is replaced with the bundle at the given URL.
    /// Returns false to cancel.
    var willReplaceApp: (URL) -> Bool = { _ in true }

    private let lastCheckKey = "lastUpdateCheck"
    private var scheduler: NSBackgroundActivityScheduler?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpAdditionalHeaders = ["User-Agent": "Fanner"]
        return URLSession(configuration: config)
    }()

    private init() {
        checksAutomatically = UserDefaults.standard.object(forKey: "checksForUpdates") as? Bool ?? true
    }

    func startAutomaticChecks() {
        guard checksAutomatically, scheduler == nil else { return }
        if Date().timeIntervalSince(UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast) > 24 * 60 * 60 {
            Task { await check() }
        }
        let activity = NSBackgroundActivityScheduler(identifier: "us.myong.Fanner.update-check")
        activity.interval = 24 * 60 * 60
        activity.repeats = true
        activity.schedule { completion in
            Task { @MainActor in
                if self.checksAutomatically { await self.check() }
                completion(.finished)
            }
        }
        scheduler = activity
    }

    func check() async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking
        do {
            var request = URLRequest(url: AppUpdate.latestReleaseURL)
            request.setValue("Fanner", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw UpdateFailure.invalidResponse }
            let release: AppRelease
            switch response.statusCode {
            case 200:
                release = try AppUpdate.parse(data)
            case 403, 404, 429:
                let (cask, result) = try await session.data(from: AppUpdate.caskURL)
                guard (result as? HTTPURLResponse)?.statusCode == 200,
                      result.url == AppUpdate.caskURL, let fallback = AppUpdate.caskRelease(cask)
                else { throw UpdateFailure.invalidResponse }
                release = fallback
            default:
                throw UpdateFailure.invalidResponse
            }
            guard !release.draft, !release.prerelease, release.dmgAsset != nil else {
                throw UpdateFailure.invalidResponse
            }
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            state = AppUpdate.isNewer(release.tagName, than: current) ? .available(release) : .upToDate
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)
        } catch {
            state = .failed(L10n.format("Update check failed: %@", error.localizedDescription))
        }
    }

    func openReleasePage() {
        let url = URL(string: "https://github.com/\(AppUpdate.repository)/releases?q=fanner-v")!
        NSWorkspace.shared.open(url)
    }

    func install() async {
        guard case let .available(release) = state, let asset = release.dmgAsset else { return }
        guard let ownTeam = CodeSignature.runningTeamID(), let identifier = Bundle.main.bundleIdentifier else {
            openReleasePage()
            return
        }
        let installed = Bundle.main.bundleURL
        let parent = installed.deletingLastPathComponent()
        guard installed.pathExtension == "app", !installed.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: parent.path),
              (try? parent.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == false else {
            state = .failed(L10n.text("Move the app to a writable Applications folder before updating."))
            return
        }
        state = .downloading
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let staging = parent.appendingPathComponent(".Fanner-update-\(UUID().uuidString)", isDirectory: true)
        let mount = temporary.appendingPathComponent("mount", isDirectory: true)
        var mounted = false
        do {
            try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: mount, withIntermediateDirectories: false)
            var request = URLRequest(url: asset.downloadURL)
            request.setValue("Fanner", forHTTPHeaderField: "User-Agent")
            let (download, response) = try await session.download(for: request, delegate: UpdateRedirectGuard())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  UpdateRedirectGuard.allows(http.url) else { throw UpdateFailure.invalidResponse }
            let dmg = temporary.appendingPathComponent("update.dmg")
            try fm.moveItem(at: download, to: dmg)
            // Required: the signature check below is the trust anchor, and the checksum
            // also catches a damaged or swapped download before anything is mounted.
            guard let expected = asset.sha256 else { throw UpdateFailure.invalidDigest }
            let actual = try await Self.inBackground { try Self.sha256(of: dmg) }
            guard actual == expected else { throw UpdateFailure.digestMismatch }
            state = .installing
            do {
                try await Self.command("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, dmg.path])
                mounted = true
            } catch {
                try? await Self.command("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
                throw error
            }
            let source = mount.appendingPathComponent("Fanner.app", isDirectory: true)
            guard fm.fileExists(atPath: source.path) else { throw UpdateFailure.missingApp }
            guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw UpdateFailure.invalidSignature }
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let replacement = staging.appendingPathComponent(installed.lastPathComponent, isDirectory: true)
            try await Self.inBackground {
                try FileManager.default.copyItem(at: source, to: replacement)
                guard CodeSignature.isValid(replacement, identifier: identifier, teamID: ownTeam) else { throw UpdateFailure.invalidSignature }
            }
            let version = Bundle(url: replacement)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            let runningVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            guard AppUpdate.isNewer(version, than: runningVersion) else { throw UpdateFailure.oldVersion }
            // The new bundled helper needs authorization again: setuid is not carried over by replacement.
            try await Self.command("/usr/bin/hdiutil", ["detach", mount.path])
            mounted = false
            // The new version may need another helper, which is not authorized yet.
            guard willReplaceApp(replacement) else { throw UpdateFailure.fansNotReleased }
            _ = try fm.replaceItemAt(installed, withItemAt: replacement, options: .usingNewMetadataOnly)
            try? fm.removeItem(at: staging)
            try? fm.removeItem(at: temporary)
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 1; done; /usr/bin/open \"$2\"", "update-relaunch", "\(ProcessInfo.processInfo.processIdentifier)", installed.path]
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            try helper.run()
            AppQuit.quit()
            // Reached only when the quit was cancelled. A later quit must not reopen the app.
            helper.terminate()
        } catch {
            if mounted { try? await Self.command("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
            try? fm.removeItem(at: staging)
            try? fm.removeItem(at: temporary)
            state = .failed(L10n.format("Update installation failed: %@", error.localizedDescription))
        }
    }

    /// Hashing, copying and verifying take long enough to freeze the interface.
    private nonisolated static func inBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .utility, operation: work).value
    }

    private nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func command(_ executable: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = arguments
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 { continuation.resume() }
                    else { continuation.resume(throwing: UpdateFailure.diskImage) }
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

private enum UpdateFailure: LocalizedError {
    case invalidResponse, invalidDigest, digestMismatch, missingApp, oldVersion, invalidSignature, diskImage, fansNotReleased

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return L10n.text("The update server returned an invalid response.")
        case .invalidDigest: return L10n.text("The update has an invalid checksum.")
        case .digestMismatch: return L10n.text("The update checksum did not match.")
        case .missingApp: return L10n.text("The disk image does not contain Fanner.app.")
        case .oldVersion: return L10n.text("The downloaded app is not newer than this version.")
        case .invalidSignature: return L10n.text("The update signature does not match this app.")
        case .diskImage: return L10n.text("The update disk image could not be mounted or ejected.")
        case .fansNotReleased: return L10n.text("The fans could not be returned to macOS. Try again.")
        }
    }
}


private final class UpdateRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, let host = url.host else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com",
                "github-releases.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.allows(request.url) ? request : nil)
    }
}
