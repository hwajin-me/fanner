import CryptoKit
import Darwin
import Foundation
import Security

/// Fan commands of the privileged helper. Completions run on the main queue. Tests use a
/// recording stand-in, so that they never change a real fan.
protocol FanHelper: AnyObject {
    func set(fan: Int, mode: Int, speed: Int?, completion: @escaping (Bool) -> Void)
    func reset(completion: @escaping (Bool) -> Void)
    /// Blocks; it must not wait for the main queue.
    func resetAllSync(timeout: TimeInterval) -> Bool
    func waitUntilIdle(timeout: TimeInterval) -> Bool
    func cancelPending()
}

/// Serializes helper writes so an older command cannot finish after a newer reset.
final class HelperClient: FanHelper, @unchecked Sendable {
    /// The helper inside the app. macOS protects installed apps from changes, even by
    /// root, so it cannot get its privileges there and is copied to `path`.
    static var bundledPath: String { Bundle.main.bundlePath + "/Contents/MacOS/smc-helper" }

    /// Raise the number at the end when `Helper` or `Core/SMC.swift` changes how fans are
    /// controlled. The app then asks for authorization again; other updates keep it.
    static let path = "\(directory)/\(name).7"
    private static let directory = "/Library/PrivilegedHelperTools"
    private static let name = "us.myong.Fanner.smc-helper"

    /// Shell command, to be run as root, that installs the bundled helper. Root checks its
    /// own copy before giving it privileges, since the user can change the original.
    /// In a build signed by a team, the helper must carry the same signature, so that a
    /// changed app bundle cannot get root privileges with the user's password.
    static func installCommand() throws -> String {
        let source = try Data(contentsOf: URL(fileURLWithPath: bundledPath))
        if let team = CodeSignature.runningTeamID() {
            // The bytes read above are checked, not the file, which can still change.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: folder) }
            let copy = folder.appendingPathComponent("smc-helper")
            try source.write(to: copy)
            guard CodeSignature.isValid(copy, identifier: "smc-helper", teamID: team) else {
                throw CodeSignature.Failure.invalid
            }
        }
        let digest = SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined()
        let quoted = "'" + bundledPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return [
            "set -e; umask 077",
            "/bin/mkdir -p -m 755 \(directory)",
            // A copy left behind by an install that was stopped before its move.
            "for stale in \(directory)/\(name).new.*; do if [ -f \"$stale\" ]; then /bin/chmod 0755 \"$stale\"; /bin/rm -f \"$stale\"; fi; done",
            "new=$(/usr/bin/mktemp \(directory)/\(name).new.XXXXXX)",
            "trap '/bin/rm -f \"$new\"' EXIT",
            "/bin/cat \(quoted) > \"$new\"",
            "test \"$(/usr/bin/shasum -a 256 < \"$new\" | /usr/bin/cut -c1-64)\" = \(digest)",
            "/usr/sbin/chown root:wheel \"$new\"",
            "/bin/chmod 4755 \"$new\"",
            // Includes helpers of other versions, which must not keep their privileges. The
            // mode belongs to the file, not the name, so this also covers hard links to it
            // that someone made elsewhere; removing the name alone would not.
            "previous=\(directory)/\(name).previous",
            "strip() { if [ -f \"$1\" ]; then /bin/chmod 0755 \"$1\"; /bin/rm -f \"$1\"; fi; }",
            // Left behind by an install that stopped.
            "strip \"$previous\"",
            "for old in \(directory)/\(name).[0-9]*; do if [ \"$old\" != \(path) ]; then strip \"$old\"; fi; done",
            // The current helper keeps working until the new one replaces it. A second name
            // keeps its file reachable, so that its privileges can still be removed after.
            "if [ -f \(path) ]; then /bin/ln -f \(path) \"$previous\"; fi",
            "/bin/mv -f \"$new\" \(path)",
            "strip \"$previous\""
        ].joined(separator: "; ")
    }

    static var isAuthorized: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? NSNumber,
              let owner = attributes[.ownerAccountID] as? NSNumber else { return false }
        return permissions.intValue & 0o4023 == 0o4001 && owner.intValue == 0
            && attributes[.type] as? FileAttributeType == .typeRegular
    }

    private struct Command {
        var fan: Int?
        var arguments: [String]
        var deadline: Date?
        var completion: (Bool) -> Void
    }
    private let queue = DispatchQueue(label: "fan-control.helper", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: [Command] = []
    private var draining = false
    private var running: Process?
    /// When a command last failed. Its completion may still wait for the main thread.
    private var lastFailure: Date?

    func set(fan: Int, mode: Int, speed: Int?, completion: @escaping (Bool) -> Void) {
        var arguments = ["set", String(fan), String(mode)]
        if mode == 1, let speed { arguments.append(String(speed)) }
        enqueue(Command(fan: fan, arguments: arguments, completion: { success in DispatchQueue.main.async { completion(success) } }))
    }

    func reset(completion: @escaping (Bool) -> Void) {
        enqueue(Command(arguments: ["reset"], completion: { success in DispatchQueue.main.async { completion(success) } }))
    }

    /// Lets queued and running commands finish, for at most `timeout`. Only off the
    /// helper queue; their completions are not delivered while the main thread waits.
    /// False also when a command failed recently: the fans may be half set.
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let idle = pending.isEmpty && !draining
            let failed = lastFailure.map { Date().timeIntervalSince($0) < 30 } ?? false
            lock.unlock()
            if idle { return !failed }
            usleep(50_000)
        }
        return false
    }

    /// Whether the helper inside `app` is the one installed now, so that it keeps working
    /// without another authorization.
    static func installedHelperMatches(app: URL) -> Bool {
        let bundled = app.appendingPathComponent("Contents/MacOS/smc-helper")
        guard let new = try? Data(contentsOf: bundled), let installed = try? Data(contentsOf: URL(fileURLWithPath: path))
        else { return false }
        return SHA256.hash(data: new) == SHA256.hash(data: installed)
    }

    func cancelPending() {
        lock.lock()
        let stale = pending
        pending.removeAll()
        lock.unlock()
        for item in stale { item.completion(false) }
    }

    private func enqueue(_ command: Command) {
        lock.lock()
        let stale = pending.filter { command.fan == nil || $0.fan == command.fan }
        pending.removeAll { command.fan == nil || $0.fan == command.fan }
        pending.append(command)
        let shouldStart = !draining
        draining = true
        lock.unlock()
        for item in stale { item.completion(false) }
        if shouldStart { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                draining = false
                lock.unlock()
                return
            }
            let command = pending.removeFirst()
            lock.unlock()
            let success = run(command)
            if !success {
                lock.lock()
                lastFailure = Date()
                lock.unlock()
            }
            command.completion(success)
        }
    }

    private func run(_ command: Command) -> Bool {
        // Normal writes may spend several seconds waiting for thermalmonitord.
        // Leave enough time for the handover, but never block every later reset forever.
        if let deadline = command.deadline, deadline <= Date() { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.path)
        process.arguments = command.arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        lock.lock()
        running = process
        do { try process.run() } catch {
            running = nil
            lock.unlock()
            return false
        }
        lock.unlock()
        let timeout = DispatchTime.now() + max(0, command.deadline?.timeIntervalSinceNow ?? 60)
        let finished = exited.wait(timeout: timeout) == .success
        if !finished, process.isRunning {
            process.terminate()
            if exited.wait(timeout: .now() + 0.1) != .success {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
        }
        lock.lock()
        running = nil
        lock.unlock()
        return finished && process.terminationStatus == 0
    }

    /// The main thread cannot wait for a main-queue completion while quitting.
    func resetAllSync(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        let deadline = Date().addingTimeInterval(timeout)
        lock.lock()
        let active = running
        lock.unlock()
        if let active, active.isRunning {
            active.terminate()
            // A command blocked in the SMC may ignore SIGTERM, and the reset waits behind
            // it. Leave the reset most of the deadline.
            let pid = active.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                if active.isRunning { kill(pid, SIGKILL) }
            }
        }
        var success = false
        enqueue(Command(arguments: ["reset"], deadline: deadline) {
            success = $0
            done.signal()
        })
        guard done.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .success else { return false }
        return success
    }
}

/// Checks of code signatures, for the helper and for updates.
enum CodeSignature {
    enum Failure: Error { case invalid }

    /// The team of the running app, or nil for a build that no team signed.
    static func runningTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess else { return nil }
        return (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Whether `url` is signed with a Developer ID or Apple certificate of `teamID`, under `identifier`.
    static func isValid(_ url: URL, identifier: String, teamID: String) -> Bool {
        guard identifier.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              teamID.range(of: #"^[A-Za-z0-9]+$"#, options: .regularExpression) != nil else { return false }
        let requirementText = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        var errors: Unmanaged<CFError>?
        defer { errors?.release() }
        return SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &errors) == errSecSuccess
    }
}
