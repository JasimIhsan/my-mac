import SwiftUI

/// The areas of the app. Each one owns a few pages.
enum AppSection: String, CaseIterable, Identifiable {
    case home, cleanup, apps, monitor, developer, awake
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .cleanup: return "Clean Up"
        case .apps: return "Apps"
        case .monitor: return "Monitor"
        case .developer: return "Developer"
        case .awake: return "Keep Awake"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .cleanup: return "sparkles"
        case .apps: return "square.grid.2x2"
        case .monitor: return "waveform.path.ecg"
        case .developer: return "chevron.left.forwardslash.chevron.right"
        case .awake: return "cup.and.saucer"
        }
    }
}

enum CleanupTab: String, CaseIterable {
    case junk, storage, files, history

    var title: String {
        switch self {
        case .junk: return "Junk Files"
        case .storage: return "Disk Space"
        case .files: return "Large Files"
        case .history: return "History"
        }
    }
}

enum AppsTab: String, CaseIterable {
    case uninstall, updates

    var title: String { self == .uninstall ? "Uninstall" : "Updates" }
}

enum ActivityPage: String, CaseIterable, Hashable {
    case overview, processes, ports, history, battery

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .processes: return "Running Apps"
        case .ports: return "Ports"
        case .history: return "History"
        case .battery: return "Battery & Heat"
        }
    }
}

enum DeveloperTab: String, CaseIterable {
    case services, git, utilities

    var title: String {
        switch self {
        case .services: return "Services"
        case .git: return "Git Accounts"
        case .utilities: return "Utilities"
        }
    }
}

/// A row in the sidebar: one thing you'd come to the app to do.
enum SidebarItem: String, CaseIterable, Identifiable {
    case home
    case junk, storage, files
    case uninstall, updates
    case activity, battery, awake
    case services, ports, git, utilities
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .junk: return "Junk Files"
        case .storage: return "Disk Space"
        case .files: return "Large Files"
        case .uninstall: return "Uninstall Apps"
        case .updates: return "Tool Updates"
        case .activity: return "Activity"
        case .battery: return "Battery & Heat"
        case .awake: return "Keep Awake"
        case .services: return "Services"
        case .ports: return "Ports"
        case .git: return "Git Accounts"
        case .utilities: return "Utilities"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .junk: return "sparkles"
        case .storage: return "internaldrive"
        case .files: return "doc.text.magnifyingglass"
        case .uninstall: return "xmark.app"
        case .updates: return "arrow.up.circle"
        case .activity: return "waveform.path.ecg"
        case .battery: return "thermometer.medium"
        case .awake: return "cup.and.saucer"
        case .services: return "server.rack"
        case .ports: return "network"
        case .git: return "person.crop.circle"
        case .utilities: return "wrench.and.screwdriver"
        }
    }

    var destination: Destination {
        switch self {
        case .home: return .section(.home)
        case .junk: return .cleanup(.junk)
        case .storage: return .cleanup(.storage)
        case .files: return .cleanup(.files)
        case .uninstall: return .apps(.uninstall)
        case .updates: return .apps(.updates)
        case .activity: return .monitor(.overview)
        case .battery: return .monitor(.battery)
        case .awake: return .section(.awake)
        case .services: return .developer(.services)
        case .ports: return .monitor(.ports)
        case .git: return .developer(.git)
        case .utilities: return .developer(.utilities)
        }
    }
}

/// The sidebar's headings, top to bottom. Home sits above them without one.
struct SidebarGroup: Identifiable {
    let title: String?
    let items: [SidebarItem]
    var id: String { title ?? "" }

    static let all = [
        SidebarGroup(title: nil, items: [.home]),
        SidebarGroup(title: "Clean Up", items: [.junk, .storage, .files]),
        SidebarGroup(title: "Apps", items: [.uninstall, .updates]),
        SidebarGroup(title: "This Mac", items: [.activity, .battery, .awake]),
        SidebarGroup(title: "Developer", items: [.services, .ports, .git, .utilities]),
    ]
}

/// Anywhere a button or the menu bar can take you.
enum Destination {
    case section(AppSection)
    /// The junk categories; with an ID, that category's items. `Navigator.allItems` lists everything.
    case junk(String?)
    case cleanup(CleanupTab)
    case apps(AppsTab)
    case monitor(ActivityPage)
    case developer(DeveloperTab)
}

/// Where you are in the window. Each section remembers the page you left it on.
@MainActor
final class Navigator: ObservableObject {
    static let allItems = "all"

    @Published var section = AppSection.home
    @Published var cleanupTab = CleanupTab.junk
    /// The open junk category, or nil for the list of categories.
    @Published var category: String?
    @Published var appsTab = AppsTab.uninstall
    @Published var activityPage = ActivityPage.overview
    @Published var developerTab = DeveloperTab.services

    func go(_ destination: Destination) {
        switch destination {
        case .section(let target):
            section = target
        case .junk(let id):
            section = .cleanup
            cleanupTab = .junk
            category = id
        case .cleanup(let tab):
            section = .cleanup
            cleanupTab = tab
        case .apps(let tab):
            section = .apps
            appsTab = tab
        case .monitor(let page):
            section = .monitor
            activityPage = page
        case .developer(let tab):
            section = .developer
            developerTab = tab
        }
    }

    /// The sidebar row for the page that's showing.
    var item: SidebarItem {
        switch section {
        case .home: return .home
        case .awake: return .awake
        case .cleanup:
            switch cleanupTab {
            case .junk, .history: return .junk
            case .storage: return .storage
            case .files: return .files
            }
        case .apps: return appsTab == .uninstall ? .uninstall : .updates
        case .monitor:
            switch activityPage {
            case .overview, .processes, .history: return .activity
            case .ports: return .ports
            case .battery: return .battery
            }
        case .developer:
            switch developerTab {
            case .services: return .services
            case .git: return .git
            case .utilities: return .utilities
            }
        }
    }

    /// A sidebar click. Clicking Junk Files while you're on it goes back to the list of categories.
    func select(_ target: SidebarItem) {
        if item == target, target == .junk { category = nil }
        go(target.destination)
    }
}
