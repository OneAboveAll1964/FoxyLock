import AppKit

/// App icons by bundle ID, loaded once.
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for app: ProtectedApp) -> NSImage {
        icon(bundleID: app.bundleIdentifier, path: app.path)
    }

    /// A copy of the app's icon, safe to resize.
    static func icon(bundleID: String, path: String?) -> NSImage {
        if let cached = cache[bundleID] {
            return (cached.copy() as? NSImage) ?? cached
        }
        let image: NSImage
        if let path, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            image = NSWorkspace.shared.icon(forFile: path)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: .application)
        }
        cache[bundleID] = image
        return (image.copy() as? NSImage) ?? image
    }
}
