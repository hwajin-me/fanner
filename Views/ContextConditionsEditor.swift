import SwiftUI
import CoreLocation

struct ContextConditionsEditor: View {
    @Binding var conditions: FanProfile.Conditions
    @ObservedObject var monitor: ProfileContextMonitor
    @State private var draft = ""
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Wi-Fi network", systemImage: "wifi")
                Spacer()
                if let ssid = conditions.ssid {
                    Text(verbatim: ssid).lineLimit(1).truncationMode(.middle)
                }
                Button(conditions.ssid == nil ? LocalizedStringKey("Add network") : "Edit") {
                    draft = conditions.ssid ?? ""
                    editing = true
                }
                if conditions.ssid != nil {
                    Button("Remove") { editing = false; conditions.ssid = nil }
                }
            }
            if editing {
                HStack {
                    TextField("SSID", text: $draft).textFieldStyle(.roundedBorder)
                    Button("Cancel") { editing = false }
                    Button("Save") {
                        conditions.ssid = draft
                        editing = false
                    }.disabled(!FanProfile.Conditions.validSSID(draft))
                }
            }
            HStack {
                Label("Location", systemImage: "mappin.and.ellipse")
                Spacer()
                if let place = conditions.place {
                    Text(verbatim: String(format: "%.4f, %.4f", place.latitude, place.longitude))
                        .monospacedDigit().font(.caption)
                    Picker("Radius", selection: Binding(get: { conditions.place?.radius ?? 500 },
                                                        set: { conditions.place?.radius = $0 })) {
                        ForEach(Array(Set([100, 250, 500, 1000, 2000, 5000, place.radius])).sorted(), id: \.self) { r in
                            Text(verbatim: "\(r) m").tag(r)
                        }
                    }.labelsHidden().fixedSize()
                    Button("Remove") { conditions.place = nil }
                }
            }
            HStack {
                Button("Check Wi-Fi") { monitor.request(network: true, place: false) }
                if monitor.networkState == .checking {
                    Text("Checking Wi-Fi…").foregroundStyle(.secondary)
                } else if let name = monitor.current.ssid, FanProfile.Conditions.validSSID(name) {
                    Button("Use \(name)") { conditions.ssid = name; editing = false }
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 160).help(name)
                }
                Spacer()
                Button("Find my location") { monitor.request(network: false, place: true) }
                    .disabled(monitor.locating)
                if monitor.locating {
                    ProgressView().controlSize(.small)
                } else if let fix = monitor.value.location, abs(fix.timestamp.timeIntervalSinceNow) <= 60 {
                    Button("Save this place") {
                        guard abs(fix.timestamp.timeIntervalSinceNow) <= 60 else { return }
                        conditions.place = .init(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                                 radius: [500, 1000, 2000, 5000].first { Double($0) >= fix.horizontalAccuracy } ?? 5000)
                    }
                }
            }
            if monitor.denied {
                Text("Allow location access in System Settings → Privacy & Security → Location Services.")
            } else if monitor.networkState == .unavailable {
                Text("Wi-Fi network unavailable")
            } else if monitor.failed {
                Text("Location unavailable. Try again.")
            }
            Text("With sync on, saved Wi-Fi names and coordinates are readable in iCloud Drive’s Fan Control/Settings.json.")
                .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.small)
    }
}

struct LocationAccessNotice: View {
    @ObservedObject var monitor: ProfileContextMonitor

    var body: some View {
        if !monitor.authorized {
            VStack(alignment: .leading, spacing: 8) {
                Label("Wi-Fi and location conditions need location access on this Mac.", systemImage: "location.slash")
                if monitor.denied {
                    Text("Allow location access in System Settings → Privacy & Security → Location Services.")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Allow location access") { monitor.request(network: false, place: false) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
}

#if DEBUG
@available(macOS 14.0, *)
#Preview("Battery conditions") {
    @Previewable @State var conditions = FanProfile.Conditions(power: .battery)
    FannerPreview { model in
        ContextConditionsEditor(conditions: $conditions, monitor: model.contextMonitor)
    }.padding().frame(width: 580).allowsHitTesting(false)
}

#endif

#if DEBUG
#Preview("Location permission") {
    FannerPreview { model in LocationAccessNotice(monitor: model.contextMonitor).padding() }
        .allowsHitTesting(false)
}
#endif
