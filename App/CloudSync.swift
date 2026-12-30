import AppKit
import Combine
import os

/// Keeps the shared settings in `iCloud Drive/Fan Control/Settings.json`. The folder keeps
/// the app's former name, since renaming it would separate Macs with older versions. A plain file needs
/// no iCloud entitlement, and people can see, copy or delete it.
final class CloudSync: NSObject, ObservableObject, NSFilePresenter {
    #if DEBUG
    static func preview(_ value: Status) -> CloudSync {
        let service = CloudSync()
        service.isEnabled = true
        service.status = value
        return service
    }
    #endif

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
    private var baseCache = SettingsSnapshot.BaseCache() // only on queue
    private var cancellation = Progress(totalUnitCount: 1)
    private struct Remote {
        let snapshot: SettingsSnapshot
        let modified: Date
        let data: Data
    }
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
        offered = nil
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
        cancellation.cancel()
        cancellation = Progress(totalUnitCount: 1)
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

    private func resolve(_ remote: Remote?) {
        let input = SettingsSnapshot.Input(defaults: defaults)
        let previous = lastLocal
        let changed = defaults.object(forKey: Key.localChange) as? Date
        let base = defaults.data(forKey: Key.base)
        let now = Date()
        queue.async { [weak self, session] in
            guard let self else { return }
            let local = SettingsSnapshot(input: input)
            let localWasEdited = local != previous
            let localChange = localWasEdited ? now : changed
            let action = SettingsSnapshot.action(
                local: local, localChange: localChange, remote: remote?.snapshot,
                remoteChange: remote?.modified, base: self.baseCache.load(base)
            )
            DispatchQueue.main.async {
                guard session == self.session else { return }
                // Never apply a decision to settings edited while the queue was busy.
                guard input == SettingsSnapshot.Input(defaults: self.defaults) else { self.retry(); return }
                if localWasEdited {
                    self.lastLocal = local
                    self.defaults.set(now, forKey: Key.localChange)
                }
                switch action {
                case .nothing, .apply:
                    guard let remote else { self.retry(); return }
                    if action == .apply {
                        remote.snapshot.apply(to: self.defaults)
                        self.didApplySettings()
                        self.lastLocal = SettingsSnapshot(defaults: self.defaults)
                    }
                    if base != remote.data { self.defaults.set(remote.data, forKey: Key.base) }
                    self.finish(.synced(Date()))
                case .upload:
                    self.write(local, modified: localChange ?? now, expected: remote?.data)
                }
            }
        }
    }

    private func retry() {
        isSyncing = false
        needsAnotherPass = false
        sync()
    }

    private func finish(_ result: Status) {
        isSyncing = false
        status = result
        if needsAnotherPass {
            needsAnotherPass = false
            sync()
        }
    }

    private func storeBase(_ snapshot: SettingsSnapshot) {
        defaults.set(try? snapshot.encode(modified: Date()), forKey: Key.base)
    }

    // MARK: - File access

    /// Calls back on the main thread, with nil if iCloud has no settings yet. Reading waits
    /// for a download if needed, so it never runs on the main thread.
    private func read(_ completion: @escaping (Result<Remote?, Error>) -> Void) {
        queue.async { [weak self] in
            self?.exchangeMacNames()
            let result = Result { () throws -> Remote? in
                let files = FileManager.default
                guard files.fileExists(atPath: Self.drive.path) else { throw CloudSyncFailure.unavailable }
                // Before macOS 14, a file that is not downloaded has only a hidden stand-in.
                let standIn = Self.folder.appendingPathComponent(".Settings.json.icloud")
                guard files.fileExists(atPath: Self.file.path) || files.fileExists(atPath: standIn.path) else { return nil }
                var coordinationError: NSError?
                var contents: Result<Data?, Error>?
                NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: Self.file, error: &coordinationError) { url in
                    contents = Result { try SettingsFile.read(at: url) }
                }
                if let coordinationError { throw coordinationError }
                do {
                    guard let contents else { throw CloudSyncFailure.unreadable }
                    guard let data = try contents.get() else { return nil }
                    let decoded = try SettingsSnapshot.decode(data)
                    return Remote(snapshot: decoded.snapshot, modified: decoded.modified, data: data)
                } catch SettingsFile.Failure.tooLarge {
                    throw CloudSyncFailure.tooLarge
                } catch SettingsSnapshot.Failure.newerVersion {
                    throw CloudSyncFailure.newerVersion
                } catch {
                    throw CloudSyncFailure.unreadable
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func write(_ snapshot: SettingsSnapshot, modified: Date, expected: Data?) {
        queue.async { [weak self, session, cancellation] in
            guard !cancellation.isCancelled else { return }
            let result = Result { () throws -> Data in
                let data = try snapshot.encode(modified: modified)
                guard data.count <= SettingsFile.limit else { throw SettingsFile.Failure.tooLarge }
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                var coordinationError: NSError?
                var writeResult: Result<Void, Error>?
                NSFileCoordinator(filePresenter: self).coordinate(
                    writingItemAt: Self.file, options: .forReplacing, error: &coordinationError
                ) { url in
                    // A different Mac may have changed the file since read(). Compare the
                    // original bytes and replace under the same exclusive coordination.
                    writeResult = Result {
                        try SettingsFile.replace(at: url, expected: expected, with: data, cancellation: cancellation)
                    }
                }
                if let coordinationError { throw coordinationError }
                guard let writeResult else { throw CloudSyncFailure.unreadable }
                try writeResult.get()
                return data
            }
            DispatchQueue.main.async {
                guard let self, session == self.session else { return }
                switch result {
                case .success(let data):
                    self.defaults.set(data, forKey: Key.base)
                    self.finish(.synced(Date()))
                case .failure(SettingsFile.Failure.changed), .failure(SettingsFile.Failure.placeholder):
                    // A coordinated read can download a newly arrived placeholder.
                    self.retry()
                case .failure(SettingsFile.Failure.unreadable):
                    self.finish(.failed(CloudSyncFailure.unreadable.localizedDescription))
                case .failure(SettingsFile.Failure.tooLarge):
                    self.finish(.failed(CloudSyncFailure.tooLarge.localizedDescription))
                case .failure(let error):
                    self.finish(.failed(error.localizedDescription))
                }
            }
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
    case unavailable, unreadable, newerVersion, tooLarge

    var errorDescription: String? {
        switch self {
        case .tooLarge: return L10n.text("Settings exceed the 1 MB iCloud sync limit. Reduce the number of profiles or rules.")
        case .unavailable: return L10n.text("iCloud Drive is turned off on this Mac.")
        case .unreadable: return L10n.text("The settings in iCloud Drive could not be read.")
        case .newerVersion: return L10n.text("Another Mac uses a newer version. Update Fanner on this Mac.")
        }
    }
}
