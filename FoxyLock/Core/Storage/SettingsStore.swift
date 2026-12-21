import AppKit
import Combine

/// Holds the user's settings and protected apps and saves every change.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var settings: AppSettings {
        didSet { if settings != oldValue { save(settings, key: Key.settings) } }
    }

    @Published var apps: [ProtectedApp] {
        didSet { if apps != oldValue { save(apps, key: Key.apps) } }
    }

    private enum Key {
        static let settings = "settings.v2"
        static let apps = "protectedApps.v2"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = Self.load(AppSettings.self, key: Key.settings, from: defaults) ?? AppSettings()
        apps = Self.load([ProtectedApp].self, key: Key.apps, from: defaults) ?? []
    }

    // MARK: Lookup

    func app(_ bundleID: String) -> ProtectedApp? {
        apps.first { $0.bundleIdentifier == bundleID }
    }

    func rules(for bundleID: String) -> LockRules {
        app(bundleID)?.customRules ?? settings.defaultRules
    }

    func lockStyle(for bundleID: String) -> LockStyle {
        app(bundleID)?.lockStyle ?? settings.defaultLockStyle
    }

    func isAdded(_ bundleID: String) -> Bool {
        app(bundleID) != nil
    }

    // MARK: Changes

    @discardableResult
    func addApp(bundleIdentifier: String, name: String, path: String) -> Bool {
        guard !isAdded(bundleIdentifier), Safety.canLock(bundleIdentifier) else { return false }
        apps.append(ProtectedApp(bundleIdentifier: bundleIdentifier, name: name, path: path))
        apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        ActivityLog.shared.record(.init(kind: .appAdded, appName: name, bundleIdentifier: bundleIdentifier))
        return true
    }

    func removeApp(_ bundleID: String) {
        guard let app = app(bundleID) else { return }
        apps.removeAll { $0.bundleIdentifier == bundleID }
        ActivityLog.shared.record(.init(kind: .appRemoved, appName: app.name, bundleIdentifier: bundleID))
    }

    func updateApp(_ bundleID: String, _ change: (inout ProtectedApp) -> Void) {
        guard let index = apps.firstIndex(where: { $0.bundleIdentifier == bundleID }) else { return }
        var app = apps[index]
        change(&app)
        apps[index] = app
    }

    // MARK: Persistence

    private func save<T: Encodable>(_ value: T, key: String) {
        do {
            defaults.set(try JSONEncoder().encode(value), forKey: key)
        } catch {
            Log.app.error("Could not save \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            Log.app.error("Could not read \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
            defaults.set(data, forKey: key + ".unreadable")
            return nil
        }
    }
}
