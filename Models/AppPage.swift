import Foundation

/// The pages of the main window.
enum AppPage: String, CaseIterable, Identifiable {
    case dashboard, rules, menuBar, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return L10n.text("Dashboard")
        case .rules: return L10n.text("Profiles & Rules")
        case .menuBar: return L10n.text("Menu Bar")
        case .settings: return L10n.text("Settings")
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.50percent"
        case .rules: return "point.topleft.down.curvedto.point.bottomright.up"
        case .menuBar: return "menubar.rectangle"
        case .settings: return "gearshape"
        }
    }
}
