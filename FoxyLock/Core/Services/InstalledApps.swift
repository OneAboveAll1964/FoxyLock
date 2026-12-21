import AppKit

/// An app found on this Mac.
nonisolated struct InstalledApp: Identifiable, Hashable, Sendable {
    let bundleID: String
    let name: String
    let path: String
    var id: String { bundleID }
}

/// Finds the apps in the Applications folders, plus any app that is running.
nonisolated enum InstalledApps {
    static func scan(running: [InstalledApp]) -> [InstalledApp] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/Applications/Utilities",
            home + "/Applications",
            "/System/Library/CoreServices/Applications",
        ]
        var found: [String: InstalledApp] = [:]
        for root in roots {
            for url in appBundles(in: URL(fileURLWithPath: root, isDirectory: true)) {
                guard let app = app(at: url), found[app.bundleID] == nil else { continue }
                found[app.bundleID] = app
            }
        }
        for app in running where found[app.bundleID] == nil {
            found[app.bundleID] = app
        }
        return found.values
            .filter { Safety.canLock($0.bundleID) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `.app` bundles in a folder and in its subfolders one level down, such
    /// as the folders some suites install into.
    private static func appBundles(in folder: URL) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for item in items {
            if item.pathExtension == "app" {
                result.append(item)
            } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                let nested = (try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles])) ?? []
                result.append(contentsOf: nested.filter { $0.pathExtension == "app" })
            }
        }
        return result
    }

    static func app(at url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let info = bundle.localizedInfoDictionary ?? [:]
        let base = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (base["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? (base["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(bundleID: id, name: name, path: url.path)
    }
}
