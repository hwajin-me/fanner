import SwiftUI

/// Version, update check and installation, shown on the settings page.
struct UpdateSection: View {
    @ObservedObject private var updates = UpdateController.shared

    var body: some View {
        Section {
            LabeledContent("Version") {
                Text(verbatim: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
            }
            Toggle(isOn: $updates.checksAutomatically) {
                Text("Check for updates automatically")
                Text("Asks GitHub once a day for a newer version.")
            }
            HStack {
                status
                Spacer()
                action
            }
        } header: {
            Text("Updates")
        }
    }

    @ViewBuilder
    private var status: some View {
        switch updates.state {
        case .idle: EmptyView()
        case .checking: progress("Checking for updates…")
        case .upToDate:
            Text("Fanner is up to date.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .available(let release):
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.format("Version %@ is available.", release.tagName))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Fanner restarts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .downloading: progress("Downloading…")
        case .installing: progress("Installing…")
        case .failed(let message):
            Text(message)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(title).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch updates.state {
        case .checking, .downloading, .installing:
            EmptyView()
        case .available:
            Button("Release Notes") { updates.openReleasePage() }
                .fixedSize()
            Button("Install Update") { Task { await updates.install() } }
                .glassButton(prominent: true)
                .fixedSize()
        case .idle, .upToDate, .failed:
            Button("Check Now") { Task { await updates.check() } }
                .fixedSize()
        }
    }
}

#if DEBUG
private extension UpdateSection {
    init(preview value: UpdateController.State) {
        _updates = ObservedObject(wrappedValue: .preview(value))
    }
}

#Preview("Checking") {
    Form { UpdateSection(preview: .checking) }
        .formStyle(.grouped).frame(width: 560, height: 240).allowsHitTesting(false)
}

#Preview("Current") {
    Form { UpdateSection(preview: .upToDate) }
        .formStyle(.grouped).frame(width: 560, height: 240).allowsHitTesting(false)
}

#Preview("Offline") {
    Form { UpdateSection(preview: .failed("Network unavailable")) }
        .formStyle(.grouped).frame(width: 560, height: 240).allowsHitTesting(false)
}
#endif
