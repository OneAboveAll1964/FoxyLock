import AppKit
import os

/// Unified logging categories (view with Console.app, subsystem = bundle ID).
nonisolated enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "FoxyLock"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let engine = Logger(subsystem: subsystem, category: "engine")
    static let windows = Logger(subsystem: subsystem, category: "windows")
    static let auth = Logger(subsystem: subsystem, category: "auth")
    static let watch = Logger(subsystem: subsystem, category: "watch")
}

/// Locations on disk.
nonisolated enum AppPaths {
    /// ~/Library/Application Support/<bundle id>, created on first use.
    static let supportDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let url = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "FoxyLock", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }()
}

/// Apps that must never be locked, so the Mac always stays usable.
nonisolated enum Safety {
    static let neverLock: Set<String> = [
        Bundle.main.bundleIdentifier ?? "FoxyLock",
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.systempreferences",
        "com.apple.SystemSettings",
        "com.apple.ActivityMonitor",
        "com.apple.Terminal",
        "com.apple.SystemUIServer",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.Spotlight",
        "com.apple.WindowManager",
        "com.apple.ScreenSaver.Engine",
        "com.apple.SecurityAgent",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.coreservices.uiagent",
        "com.apple.UserNotificationCenter",
        "com.apple.TextInputMenuAgent",
        "com.apple.universalcontrol",
        "com.apple.screencaptureui",
    ]

    static func canLock(_ bundleID: String) -> Bool {
        !neverLock.contains(bundleID)
    }
}

/// Suggestions shown first in the app picker: apps people most often protect.
nonisolated enum SuggestedApps {
    static let bundleIDs: [String] = [
        "net.whatsapp.WhatsApp",
        "desktop.WhatsApp",
        "com.apple.MobileSMS",
        "ru.keepcoder.Telegram",
        "com.tdesktop.Telegram",
        "org.whispersystems.signal-desktop",
        "com.facebook.archon.developerID",
        "com.hnc.Discord",
        "com.tinyspeck.slackmacgap",
        "com.apple.Photos",
        "com.apple.Notes",
        "com.apple.mail",
        "com.apple.Passwords",
        "com.apple.iCal",
        "com.apple.AddressBook",
        "com.microsoft.Outlook",
        "com.apple.Safari",
        "com.google.Chrome",
    ]
}

extension NSRunningApplication {
    /// A display name that never comes back empty.
    var displayName: String {
        localizedName ?? bundleIdentifier ?? "App"
    }
}

extension Date {
    /// "3:45 PM" today, "Tomorrow, 9:00 AM" or a short date further away.
    var shortRelativeDescription: String {
        let calendar = Calendar.current
        let time = formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(self) { return time }
        if calendar.isDateInTomorrow(self) { return "Tomorrow, \(time)" }
        return formatted(date: .abbreviated, time: .shortened)
    }
}

/// Which app macOS holds responsible for a process. Helpers that draw
/// windows for an app (Open and Save dialogs, Quick Look, share sheets) run
/// in processes of their own but are the responsibility of that app.
nonisolated enum ProcessResponsibility {
    private typealias Lookup = @convention(c) (pid_t) -> pid_t

    private static let lookup: Lookup? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: Lookup.self)
    }()

    static func responsiblePID(for pid: pid_t) -> pid_t? {
        guard let lookup else { return nil }
        let result = lookup(pid)
        return result > 0 ? result : nil
    }
}
