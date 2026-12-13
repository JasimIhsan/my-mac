import SwiftUI

/// A section's title and tabs, with the chosen page below.
struct SectionScaffold<Tabs: View, Content: View>: View {
    let title: String
    @ViewBuilder var tabs: () -> Tabs
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Text(title).font(Theme.largeTitle)
                Spacer()
                tabs()
            }
            .padding(.horizontal, Theme.margin).padding(.top, 16).padding(.bottom, 12)
            Rectangle().fill(Theme.stroke).frame(height: 1)
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct CleanupSection: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        SectionScaffold(title: navigator.item.title) {
            if navigator.item == .junk {
                TabPills(items: [.init(value: CleanupTab.junk, title: "To Clean"),
                                 .init(value: CleanupTab.history, title: CleanupTab.history.title)],
                         selection: $navigator.cleanupTab)
            }
        } content: {
            switch navigator.cleanupTab {
            case .junk: junk
            case .storage: StorageView(storage: model.storage)
            case .files: FilesView(model: model.files)
            case .history: HistoryView()
            }
        }
    }

    @ViewBuilder private var junk: some View {
        if let id = navigator.category {
            VStack(spacing: 0) {
                if id == Navigator.allItems {
                    AllItemsView()
                } else if let cleaner = model.cleaner(id) {
                    CategoryDetailView(cleaner: cleaner).id(id)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { CleanBar() }
        } else {
            JunkFilesView()
        }
    }
}

struct AppsSection: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        SectionScaffold(title: navigator.item.title) {
            EmptyView()
        } content: {
            switch navigator.appsTab {
            case .uninstall: UninstallerView(model: model.uninstaller)
            case .updates: UpdatesView(model: model.updates)
            }
        }
    }
}

struct MonitorSection: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        SectionScaffold(title: navigator.item.title) {
            if navigator.item == .activity {
                TabPills(items: [ActivityPage.overview, .processes, .history].map { .init(value: $0, title: $0.title) },
                         selection: $navigator.activityPage)
            }
        } content: {
            switch navigator.activityPage {
            case .overview: ActivityOverviewView(model: model.activity)
            case .processes: ProcessesView(model: model.activity)
            case .ports: PortsView(model: model.activity)
            case .history: ActivityHistoryView(model: model.activity)
            case .battery: PowerView(model: model.power)
            }
        }
    }
}

struct DeveloperSection: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        SectionScaffold(title: navigator.item.title) {
            EmptyView()
        } content: {
            switch navigator.developerTab {
            case .services: ServicesView(model: model.services)
            case .git: GitAccountsView(git: model.git)
            case .utilities: DevToolsView(model: model.devTools)
            }
        }
    }
}
