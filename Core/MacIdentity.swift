import CryptoKit
import Foundation
import IOKit
import SystemConfiguration

/// Tells Macs that share settings through iCloud apart, so that a profile can belong to
/// one of them.
enum MacIdentity {
    /// Names of the Macs that sync, by identifier. Kept on each Mac and filled from the
    /// files that every Mac writes for itself; never part of the shared settings.
    static let knownMacsKey = "knownMacs"
    private static let fallbackKey = "macIdentityFallback"

    /// Derived from the hardware UUID, so that preferences copied to a new Mac do not bring
    /// the old identifier along. Hashed, since the hardware UUID itself is never shared.
    static let current: String = {
        if let uuid = platformUUID() {
            let digest = SHA256.hash(data: Data("us.myong.Fanner.mac:\(uuid)".utf8))
            return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        // Without a hardware UUID, a random identifier kept on this Mac.
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: fallbackKey), FanProfile.Conditions.validDevice(stored) { return stored }
        let random = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        defaults.set(random, forKey: fallbackKey)
        return random
    }()

    private static let nameLock = NSLock()
    nonisolated(unsafe) private static var cachedName: String?

    /// The computer name from Sharing settings. Cached, since views ask for it on every
    /// drawing; `refreshName` reads it again.
    static var currentName: String {
        nameLock.lock()
        defer { nameLock.unlock() }
        if let cachedName { return cachedName }
        let name = readName()
        cachedName = name
        return name
    }

    @discardableResult
    static func refreshName() -> String {
        let name = readName()
        nameLock.lock()
        cachedName = name
        nameLock.unlock()
        return name
    }

    private static func readName() -> String {
        let name = (SCDynamicStoreCopyComputerName(nil, nil) as String?)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return validName(name) ? name : "Mac"
    }

    static func validName(_ name: String) -> Bool {
        (1...64).contains(name.count) && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// This Mac and the other Macs that sync, by identifier.
    static func knownMacs(in defaults: UserDefaults = .standard) -> [String: String] {
        let stored = defaults.dictionary(forKey: knownMacsKey) as? [String: String] ?? [:]
        var macs = stored.filter {
            FanProfile.Conditions.validDevice($0.key) && validName($0.value)
        }
        macs[current] = currentName
        return macs
    }

    /// The name to show for a Mac, or nil when this Mac has not heard of it.
    static func name(of id: String, in defaults: UserDefaults = .standard) -> String? {
        knownMacs(in: defaults)[id]
    }

    private static func platformUUID() -> String? {
        let service = IOServiceGetMatchingService(0, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)
        guard let uuid = value?.takeRetainedValue() as? String, !uuid.isEmpty else { return nil }
        return uuid
    }
}
