import Combine
import Foundation

/// A rolling log of locks, unlocks and failed attempts, kept on this Mac only.
final class ActivityLog: ObservableObject {
    static let shared = ActivityLog()

    @Published private(set) var events: [ActivityEvent] = []

    private static let limit = 2_000
    private let fileURL: URL
    private var saveWork: DispatchWorkItem?

    init(directory: URL = AppPaths.supportDirectory) {
        fileURL = directory.appendingPathComponent("activity.json")
        if let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([ActivityEvent].self, from: data) {
            events = stored
        }
    }

    func record(_ event: ActivityEvent) {
        guard SettingsStore.shared.settings.keepActivityLog else { return }
        events.insert(event, at: 0)
        if events.count > Self.limit {
            events.removeLast(events.count - Self.limit)
        }
        scheduleSave()
    }

    /// Rewrites the newest event about an app when it is a lock whose detail
    /// still reads `old`, for a reason that only became clear a moment later.
    func amendLatest(for bundleIdentifier: String, detail old: String, to new: String) {
        guard let index = events.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }),
              events[index].kind == .locked, events[index].detail == old else { return }
        events[index].detail = new
        scheduleSave()
    }

    func clear() {
        events.removeAll()
        scheduleSave()
    }

    var failedAttemptsToday: Int {
        let start = Calendar.current.startOfDay(for: Date())
        return events.prefix { $0.date >= start }.filter { $0.kind == .failedAttempt }.count
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = events
        let url = fileURL
        let work = DispatchWorkItem {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    /// Writes any pending change right away (used when quitting).
    func flush() {
        guard let work = saveWork else { return }
        work.cancel()
        saveWork = nil
        if let data = try? JSONEncoder().encode(events) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
