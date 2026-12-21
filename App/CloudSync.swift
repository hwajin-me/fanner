import AppKit
import Combine
import os

/// Keeps the shared settings in `iCloud Drive/Fan Control/Settings.json`. The folder keeps
/// the app's former name, since renaming it would separate Macs with older versions. A plain file needs
/// no iCloud entitlement, and people can see, copy or delete it.
final class CloudSync: NSObject, ObservableObject, NSFilePresenter {
    static let shared = CloudSync()

    enum Status: Equatable { case idle, syncing, synced(Date), failed(String) }
    enum Source { case cloud, thisMac }

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: Key.enabled)
    @Published private(set) var status = Status.idle
    /// iCloud already has other settings, and the user has to pick one side.
    @Published var needsChoice = false

    /// Called on the main thread after settings of another Mac were stored.
    var didApplySettings: () -> Void = {}
    /// Writes settings that so far exist only in memory.
    var prepare: () -> Void = {}

    private enum Key {
        static let enabled = "iCloudSyncEnabled"
        static let base = "iCloudSyncBase"
        static let localChange = "iCloudSyncLocalChange"
    }

    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "Fanner.cloud", qos: .utility)
    private var observers = Set<AnyCancellable>()
    private var lastLocal: SettingsSnapshot?
    private var isSyncing = false
    private var needsAnotherPass = false
    /// Raised when synchronization is switched, so that answers to older requests are ignored.
    private var session = 0
    /// What iCloud had when the user was asked to choose.
    private var offered: SettingsSnapshot?

    private static let drive = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    private static let folder = drive.appendingPathComponent("Fan Control", isDirectory: true)
    private static let file = folder.appendingPathComponent("Settings.json")
    private static let log = Logger(subsystem: "us.myong.Fanner", category: "sync")
    private static let macsFolder = folder.appendingPathComponent("Macs", isDirectory: true)

    // MARK: - Switching on and off

    func start() {
        if isEnabled { activate() }
    }

    func enable() {
        guard !isEnabled else { return }
        status = .syncing
        session += 1
        prepare()
        read { [weak self, session] result in
            guard let self, session == self.session else { return }
            switch result {
            case .failure(let error): self.status = .failed(error.localizedDescription)
            case .success(let remote):
                if let remote, remote.snapshot != SettingsSnapshot(defaults: self.defaults) {
                    self.status = .idle
                    self.offered = remote.snapshot
                    self.needsChoice = true
                } else {
                    self.finishEnabling(with: .thisMac)
                }
            }
        }
    }

    /// The side that is not chosen counts as unchanged, so the other one replaces it.
    func finishEnabling(with source: Source) {
        needsChoice = false
        switch source {
        case .cloud: storeBase(SettingsSnapshot(defaults: defaults))
        case .thisMac:
            defaults.removeObject(forKey: Key.base)
            if let offered { storeBase(offered) }
            defaults.set(Date(), forKey: Key.localChange)
        }
        offered = nil
        isEnabled = true
        defaults.set(true, forKey: Key.enabled)
        activate()
    }

    /// Leaves the file for the other Macs.
    func disable() {
        session += 1
        isSyncing = false
        needsAnotherPass = false
        needsChoice = false
        isEnabled = false
        defaults.set(false, forKey: Key.enabled)
        NSFileCoordinator.removeFilePresenter(self)
        observers.removeAll()
        status = .idle
    }

    private func activate() {
        lastLocal = SettingsSnapshot(defaults: defaults)
        queue.async { [weak self] in
            // Changes are only reported for a folder that exists when the presenter is added.
            if FileManager.default.fileExists(atPath: Self.drive.path) {
                try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            }
            DispatchQueue.main.async {
                guard let self, self.isEnabled else { return }
                NSFileCoordinator.removeFilePresenter(self)
                NSFileCoordinator.addFilePresenter(self)
            }
        }
        // Sent for every stored value, so `localSettingsMayHaveChanged` compares first. The
        // delay collects the many changes of a dragged slider or curve point.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.localSettingsMayHaveChanged() }
            .store(in: &observers)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sync() }
            .store(in: &observers)
        sync()
    }

    private func localSettingsMayHaveChanged() {
        let local = SettingsSnapshot(defaults: defaults)
        guard isEnabled, local != lastLocal else { return }
        lastLocal = local
        defaults.set(Date(), forKey: Key.localChange)
        sync()
    }

    // MARK: - Synchronizing

    func sync() {
        guard isEnabled else { return }
        guard !isSyncing else { needsAnotherPass = true; return }
        isSyncing = true
        if case .synced = status {} else { status = .syncing }
        read { [weak self, session] result in
            guard let self, session == self.session else { return }
            switch result {
            case .failure(let error): self.finish(.failed(error.localizedDescription))
            case .success(let remote): self.resolve(remote)
            }
        }
    }

    private func resolve(_ remote: (snapshot: SettingsSnapshot, modified: Date)?) {
        let local = SettingsSnapshot(defaults: defaults)
        let localChange = local == lastLocal ? defaults.object(forKey: Key.localChange) as? Date : Date()
        switch SettingsSnapshot.action(
            local: local, localChange: localChange,
            remote: remote?.snapshot, remoteChange: remote?.modified, base: storedBase
        ) {
        case .nothing:
            storeBase(local)
            finish(.synced(Date()))
        case .apply:
            // Not reached: without a remote document the action is upload. Finishing keeps
            // later passes from waiting on this one.
            guard let remote else { finish(.synced(Date())); return }
            remote.snapshot.apply(to: defaults)
            didApplySettings()
            // Loading can repair values; that is not a change by the user.
            lastLocal = SettingsSnapshot(defaults: defaults)
            storeBase(remote.snapshot)
            finish(.synced(Date()))
        case .upload:
            write(local, modified: localChange ?? Date()) { [weak self, session] error in
                guard let self, session == self.session else { return }
                if let error {
                    self.finish(.failed(error.localizedDescription))
                } else {
                    self.storeBase(local)
                    self.finish(.synced(Date()))
                }
            }
        }
    }

    private func finish(_ result: Status) {
        isSyncing = false
        status = result
        if needsAnotherPass {
            needsAnotherPass = false
            sync()
        }
    }

    private var storedBase: SettingsSnapshot? {
        defaults.data(forKey: Key.base).flatMap { try? SettingsSnapshot.decode($0).snapshot }
    }

    private func storeBase(_ snapshot: SettingsSnapshot) {
        guard snapshot != storedBase else { return }
        defaults.set(try? snapshot.encode(modified: Date()), forKey: Key.base)
    }

    // MARK: - File access

    /// Calls back on the main thread, with nil if iCloud has no settings yet. Reading waits
    /// for a download if needed, so it never runs on the main thread.
    private func read(_ completion: @escaping (Result<(snapshot: SettingsSnapshot, modified: Date)?, Error>) -> Void) {
        queue.async { [weak self] in
            self?.exchangeMacNames()
            let result = Result { () throws -> (snapshot: SettingsSnapshot, modified: Date)? in
                let files = FileManager.default
                guard files.fileExists(atPath: Self.drive.path) else { throw CloudSyncFailure.unavailable }
                // Before macOS 14, a file that is not downloaded has only a hidden stand-in.
                let standIn = Self.folder.appendingPathComponent(".Settings.json.icloud")
                guard files.fileExists(atPath: Self.file.path) || files.fileExists(atPath: standIn.path) else { return nil }
                var coordinationError: NSError?
                var contents: Result<Data, Error>?
                NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: Self.file, error: &coordinationError) { url in
                    contents = Result {
                        // Settings are a few kilobytes. Only a regular file is read, and no
                        // more than the limit, whatever its size claimed a moment before.
                        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                        else { throw CloudSyncFailure.unreadable }
                        let limit = 1_000_000
                        let handle = try FileHandle(forReadingFrom: url)
                        defer { try? handle.close() }
                        let data = try handle.read(upToCount: limit + 1) ?? Data()
                        guard data.count <= limit else { throw CloudSyncFailure.unreadable }
                        return data
                    }
                }
                if let coordinationError { throw coordinationError }
                guard let data = try contents?.get() else { return nil }
                do {
                    return try SettingsSnapshot.decode(data)
                } catch SettingsSnapshot.Failure.newerVersion {
                    throw CloudSyncFailure.newerVersion
                } catch {
                    throw CloudSyncFailure.unreadable
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func write(_ snapshot: SettingsSnapshot, modified: Date, completion: @escaping (Error?) -> Void) {
        queue.async { [weak self] in
            var failure: Error?
            do {
                let data = try snapshot.encode(modified: modified)
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                var coordinationError: NSError?
                NSFileCoordinator(filePresenter: self).coordinate(
                    writingItemAt: Self.file, options: .forReplacing, error: &coordinationError
                ) { url in
                    do { try data.write(to: url, options: .atomic) } catch { failure = error }
                }
                failure = failure ?? coordinationError
            } catch {
                failure = error
            }
            DispatchQueue.main.async { completion(failure) }
        }
    }

    // MARK: - Names of the Macs

    /// Every Mac writes its own name to `Macs/<identifier>.json` and reads those of the others,
    /// so that a profile for one Mac can show which one. A file per Mac cannot conflict, unlike
    /// an entry in the shared settings, where the later change wins. Only on `queue`.
    private func exchangeMacNames() {
        let files = FileManager.default
        guard files.fileExists(atPath: Self.drive.path) else { return }
        try? files.createDirectory(at: Self.macsFolder, withIntermediateDirectories: true)
        let own = MacIdentity.current
        var names: [String: String] = [:]
        // Macs with a file, whether or not it could be read now.
        var listed = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]
        let entries = ((try? files.contentsOfDirectory(at: Self.macsFolder, includingPropertiesForKeys: keys)) ?? [])
            // This Mac's own file first, so that a crowded folder cannot push it past the limit.
            .sorted { ($0.lastPathComponent == own + ".json" ? "" : $0.lastPathComponent)
                < ($1.lastPathComponent == own + ".json" ? "" : $1.lastPathComponent) }
        for url in entries where url.pathExtension == "json" {
            let id = url.deletingPathExtension().lastPathComponent
            guard FanProfile.Conditions.validDevice(id), listed.count < 64 else { continue }
            listed.insert(id)
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            if let status = values.ubiquitousItemDownloadingStatus, status != .current {
                // Read on a later pass instead of waiting for the download here.
                try? files.startDownloadingUbiquitousItem(at: url)
                continue
            }
            if let name = readMacName(at: url) { names[id] = name }
        }
        let name = MacIdentity.refreshName()
        if names[own] != name, let data = try? JSONSerialization.data(withJSONObject: ["name": name], options: .sortedKeys) {
            var coordinationError: NSError?
            NSFileCoordinator(filePresenter: self).coordinate(
                writingItemAt: Self.macsFolder.appendingPathComponent(own + ".json"), options: .forReplacing,
                error: &coordinationError
            ) { url in
                do { try data.write(to: url, options: .atomic) } catch {
                    Self.log.error("This Mac's name could not be stored: \(error.localizedDescription, privacy: .public)")
                }
            }
            if let coordinationError {
                Self.log.error("This Mac's name could not be stored: \(coordinationError.localizedDescription, privacy: .public)")
            }
        }
        names[own] = nil
        listed.remove(own)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // A file that is still downloading keeps the name read before; a Mac whose
            // file is gone is forgotten.
            let stored = MacIdentity.knownMacs(in: self.defaults).filter { $0.key != own }
            let merged = stored.filter { listed.contains($0.key) }.merging(names) { _, new in new }
            guard merged != stored else { return }
            MacIdentity.storeKnownMacs(merged, in: self.defaults)
        }
    }

    private func readMacName(at url: URL) -> String? {
        var name: String?
        NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: url, error: nil) { url in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 4097), data.count <= 4096,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let value = object["name"] as? String, MacIdentity.validName(value) else { return }
            name = value
        }
        return name
    }

    // MARK: - NSFilePresenter

    let presentedItemOperationQueue = OperationQueue.main
    var presentedItemURL: URL? { Self.folder }
    func presentedSubitemDidChange(at url: URL) {
        // Not for the temporary files of an atomic write or for `.DS_Store`.
        if url.lastPathComponent.contains("Settings.json") || url.deletingLastPathComponent().lastPathComponent == "Macs" {
            sync()
        }
    }
}

private enum CloudSyncFailure: LocalizedError {
    case unavailable, unreadable, newerVersion

    var errorDescription: String? {
        switch self {
        case .unavailable: return L10n.text("iCloud Drive is turned off on this Mac.")
        case .unreadable: return L10n.text("The settings in iCloud Drive could not be read.")
        case .newerVersion: return L10n.text("Another Mac uses a newer version. Update Fanner on this Mac.")
        }
    }
}
