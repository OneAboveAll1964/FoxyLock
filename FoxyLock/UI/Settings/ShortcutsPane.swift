import SwiftUI

struct ShortcutsPane: View {
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    LabeledContent {
                        ShortcutRecorder(action: action)
                    } label: {
                        Label {
                            Text(action.title)
                            Text(action.detail)
                        } icon: {
                            SettingsIcon(symbol: action.symbol, color: action.color, size: 22)
                        }
                    }
                }
            } header: {
                Text("Keyboard Shortcuts")
            } footer: {
                Text("Shortcuts work in every app, even when FoxyLock's menu isn't open. Click a shortcut and press new keys to change it; press Delete to remove it.")
            }

            Section {
                LabeledContent("Restore the default shortcuts") {
                    Button("Restore Defaults") { store.settings.shortcuts = [:] }
                        .disabled(store.settings.shortcuts.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension ShortcutAction {
    var detail: String {
        switch self {
        case .lockAll: return "Locks every unlocked app at once."
        case .lockCurrentApp: return "Locks the app you're using, if it's protected."
        case .togglePause: return "Pauses protection, or resumes it when paused."
        case .showMenu: return "Opens FoxyLock's menu, even when the notch or a full menu bar hides the fox."
        case .openSettings: return "Opens this window."
        }
    }

    var symbol: String {
        switch self {
        case .lockAll: return "lock.fill"
        case .lockCurrentApp: return "macwindow"
        case .togglePause: return "pause.fill"
        case .showMenu: return "menubar.rectangle"
        case .openSettings: return "gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .lockAll: return .orange
        case .lockCurrentApp: return .blue
        case .togglePause: return .yellow
        case .showMenu: return .indigo
        case .openSettings: return .gray
        }
    }
}
