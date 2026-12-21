import AppKit
import Combine

/// The global keyboard shortcuts, kept in step with Settings. They work in
/// every app and need no permission.
final class Shortcuts: ObservableObject {
    static let shared = Shortcuts()

    /// Shortcuts that macOS or another app already uses, so they can't work.
    @Published private(set) var unavailable: Set<ShortcutAction> = []

    private var handlers: [ShortcutAction: () -> Void] = [:]
    private var cancellable: AnyCancellable?
    private var isSuspended = false

    private init() {}

    func start(handlers: [ShortcutAction: () -> Void]) {
        self.handlers = handlers
        cancellable = SettingsStore.shared.$settings
            .map(\.shortcuts)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.registerAll() }
    }

    /// Quiets every shortcut while you record a new one, so pressing a
    /// combination that's already in use records it instead of running it.
    func suspend() {
        isSuspended = true
        HotKeyCenter.shared.unregisterAll()
    }

    func resume() {
        isSuspended = false
        registerAll()
    }

    /// Whether `combo` is free for `action`: not used by another FoxyLock
    /// shortcut, macOS or another app.
    func conflict(for combo: KeyCombo, action: ShortcutAction) -> String? {
        let settings = SettingsStore.shared.settings
        if let other = ShortcutAction.allCases.first(where: { $0 != action && settings.shortcut(for: $0) == combo }) {
            return "Already used for “\(other.title)”."
        }
        if !HotKeyCenter.shared.isAvailable(combo) {
            return "macOS or another app already uses this shortcut."
        }
        return nil
    }

    private func registerAll() {
        guard !isSuspended else { return }
        HotKeyCenter.shared.unregisterAll()
        let settings = SettingsStore.shared.settings
        var failed = Set<ShortcutAction>()
        for action in ShortcutAction.allCases {
            guard let combo = settings.shortcut(for: action), let handler = handlers[action] else { continue }
            let registered = HotKeyCenter.shared.register(combo) {
                Log.app.info("Shortcut \(action.rawValue, privacy: .public) pressed")
                handler()
            }
            if !registered {
                failed.insert(action)
                Log.app.error("Shortcut \(combo.displayString, privacy: .public) is taken")
            }
        }
        if failed != unavailable { unavailable = failed }
    }
}
