import Foundation

nonisolated struct ProtectedApp: Codable, Identifiable, Hashable, Sendable {
    var bundleIdentifier: String
    var name: String
    var path: String
    var isEnabled = true
    var dateAdded = Date()

    var lockStyle: LockStyle?

    var customRules: LockRules?

    var autoQuit: Delay = .never

    var id: String { bundleIdentifier }

    init(bundleIdentifier: String, name: String, path: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.path = path
    }

    private enum CodingKeys: String, CodingKey {
        case bundleIdentifier, name, path, isEnabled, dateAdded, lockStyle, customRules, autoQuit
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        name = c.value(.name, default: bundleIdentifier)
        path = c.value(.path, default: "")
        isEnabled = c.value(.isEnabled, default: true)
        dateAdded = c.value(.dateAdded, default: Date())
        lockStyle = c.value(.lockStyle, default: nil)
        customRules = c.value(.customRules, default: nil)
        autoQuit = c.value(.autoQuit, default: .never)
    }
}
