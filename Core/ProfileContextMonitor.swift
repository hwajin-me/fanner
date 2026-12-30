import Combine
import CoreLocation
import CoreWLAN
import Foundation

/// Called on the main queue from the existing polling cycle. No independent timer,
/// network scan or continuous GPS session. Only explicit user actions request permission.
final class ProfileContextMonitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var value = ProfileContext()
    @Published private(set) var denied = false
    @Published private(set) var locating = false
    @Published private(set) var failed = false
    enum NetworkState { case idle, checking, unavailable }
    @Published private(set) var networkState = NetworkState.idle
    var changed: () -> Void = {}

    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.delegate = self
        return manager
    }()
    private var lastNetwork = Date.distantPast
    private var networkSample = Date.distantPast
    private var lastPlace = Date.distantPast
    private var networkRequest: UUID?
    private var pendingPlace = false
    private var pendingNetwork = false

    #if DEBUG
    func simulateDeniedAccess() {
        denied = true
        simulatesDenial = true
    }
    private var simulatesDenial = false
    #endif

    var authorized: Bool {
        #if DEBUG
        if simulatesDenial { return false }
        #endif
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return true
        default: return false
        }
    }

    func request(network: Bool, place: Bool) {
        #if DEBUG
        guard !simulatesDenial else { return }
        #endif
        pendingNetwork = network
        pendingPlace = place
        failed = false
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            applyAuthorization()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        applyAuthorization()
    }

    private func applyAuthorization() {
        guard manager.authorizationStatus != .notDetermined else { denied = false; reset(); return }
        denied = !authorized
        if denied { reset() }
        else {
            if pendingNetwork { networkState = .checking; readNetwork() }
            if pendingPlace { readPlace() }
        }
        pendingNetwork = false
        pendingPlace = false
    }

    func reset() {
        if locating { manager.stopUpdatingLocation() }
        locating = false
        networkRequest = nil
        networkState = .idle
        lastNetwork = .distantPast
        lastPlace = .distantPast
        publish(.init())
    }

    private func publish(_ sample: ProfileContext) {
        var next = sample
        next.device = MacIdentity.current
        guard value != next else { return }
        value = next
        changed()
    }

    func refresh(profiles: [FanProfile], automatic: Bool) {
        guard automatic else { return }
        // Profiles of other Macs need no Wi-Fi name or location of this one.
        func usedHere(_ profile: FanProfile) -> Bool {
            profile.isEnabled && !profile.isDefault && profile.conditions.isAvailable(on: MacIdentity.current)
        }
        let network = profiles.contains { usedHere($0) && $0.conditions.ssid != nil }
        let place = profiles.contains { usedHere($0) && $0.conditions.place != nil }
        guard network || place, authorized else { return }
        publish(current)
        if network && abs(lastNetwork.timeIntervalSinceNow) >= 15 { readNetwork() }
        if place && abs(lastPlace.timeIntervalSinceNow) >= 120 { readPlace() }
    }

    var current: ProfileContext {
        var fresh = value
        fresh.device = MacIdentity.current
        if abs(networkSample.timeIntervalSinceNow) > 30 { fresh.ssid = nil }
        if let fix = fresh.location, abs(fix.timestamp.timeIntervalSinceNow) > 180 { fresh.location = nil }
        return fresh
    }

    private func readNetwork() {
        guard networkRequest == nil else { return }
        let id = UUID()
        networkRequest = id
        lastNetwork = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ssid = CWWiFiClient.shared().interface()?.ssid()
            DispatchQueue.main.async {
                guard let self, self.networkRequest == id else { return }
                self.networkRequest = nil
                self.networkSample = self.lastNetwork
                if self.networkState != .idle { self.networkState = ssid == nil ? .unavailable : .idle }
                self.publish(.init(ssid: ssid, location: self.current.location))
            }
        }
    }

    private func readPlace() {
        guard !locating else { return }
        locating = true
        lastPlace = Date()
        manager.requestLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard locating, authorized else { return }
        locating = false
        let fix = locations.last.flatMap { location in
            abs(location.timestamp.timeIntervalSinceNow) <= 60 && (0...5000).contains(location.horizontalAccuracy)
                ? location : nil
        }
        failed = fix == nil
        publish(.init(ssid: current.ssid, location: fix))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard locating else { return }
        locating = false
        failed = true
        publish(.init(ssid: current.ssid, location: nil))
    }
}
