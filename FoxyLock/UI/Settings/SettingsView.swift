import SwiftUI

extension SettingsPane {
    var title: String {
        switch self {
        case .general: "General"
        case .apps: "Apps"
        case .locking: "Locking"
        case .unlocking: "Unlocking"
        case .appearance: "Appearance"
        case .shortcuts: "Shortcuts"
        case .watch: "Apple Watch"
        case .activity: "Activity"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .apps: "square.grid.2x2.fill"
        case .locking: "lock.fill"
        case .unlocking: "touchid"
        case .appearance: "circle.lefthalf.filled"
        case .shortcuts: "command"
        case .watch: "applewatch"
        case .activity: "clock.arrow.circlepath"
        case .about: "info"
        }
    }

    var color: Color {
        switch self {
        case .general: .gray
        case .apps: .blue
        case .locking: .orange
        case .unlocking: .pink
        case .appearance: .indigo
        case .shortcuts: .purple
        case .watch: .green
        case .activity: .teal
        case .about: .gray
        }
    }

    static let sidebarGroups: [[SettingsPane]] = [
        [.general, .apps],
        [.locking, .unlocking, .watch],
        [.appearance, .shortcuts],
        [.activity, .about],
    ]
}

/// The Settings window, laid out like System Settings.
struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selection) {
                ForEach(Array(SettingsPane.sidebarGroups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { pane in
                            Label {
                                Text(pane.title)
                            } icon: {
                                SettingsIcon(symbol: pane.symbol, color: pane.color)
                            }
                            .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            let pane = navigation.selection ?? .general
            detail(for: pane)
                .navigationTitle(pane.title)
                .id(pane)
        }
        // Always there, as in System Settings, so the toolbar and the window
        // buttons don't move when a pane brings buttons of its own.
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    navigation.goBack()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .help("Back")
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!navigation.canGoBack)
                Button {
                    navigation.goForward()
                } label: {
                    Label("Forward", systemImage: "chevron.right")
                }
                .help("Forward")
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!navigation.canGoForward)
            }
        }
        .frame(minWidth: 700, minHeight: 480)
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralPane()
        case .apps: AppsPane(navigation: navigation)
        case .locking: LockingPane()
        case .unlocking: UnlockingPane()
        case .appearance: AppearancePane()
        case .shortcuts: ShortcutsPane()
        case .watch: WatchPane()
        case .activity: ActivityPane()
        case .about: AboutPane()
        }
    }
}
