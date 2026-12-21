import SwiftUI
import UniformTypeIdentifiers

struct ActivityPane: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var log = ActivityLog.shared
    @State private var filter: Filter = .all
    @State private var confirmingClear = false

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case unlocks = "Unlocks"
        case locks = "Locks"
        case failed = "Failed Attempts"
        var id: String { rawValue }

        func includes(_ kind: ActivityEvent.Kind) -> Bool {
            switch self {
            case .all: return true
            case .unlocks: return kind == .unlocked
            case .locks: return kind == .locked
            case .failed: return kind == .failedAttempt || kind == .quitBlocked
            }
        }
    }

    private static let shownLimit = 300

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $store.settings.keepActivityLog) {
                    Text("Keep an activity log")
                    Text("Records locks, unlocks and failed attempts on this Mac only.")
                }
                if store.settings.keepActivityLog {
                    LabeledContent("Today") {
                        HStack(spacing: 14) {
                            summary(count: todayCount(.unlocked), label: "unlocks", color: .green)
                            summary(count: log.failedAttemptsToday, label: "failed", color: log.failedAttemptsToday > 0 ? .red : .secondary)
                        }
                    }
                }
            }

            if store.settings.keepActivityLog {
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                let events = filtered
                if events.isEmpty {
                    Section {
                        ContentUnavailableView("No Activity", systemImage: "clock",
                                               description: Text("Locks, unlocks and failed attempts appear here."))
                    }
                } else {
                    ForEach(groupedByDay(events), id: \.day) { group in
                        Section(group.title) {
                            ForEach(group.events) { ActivityRow(event: $0) }
                        }
                    }
                    if totalMatching > Self.shownLimit {
                        Section {
                            Text("Showing the latest \(Self.shownLimit) of \(totalMatching) events. Export the log to see them all.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    export()
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .help("Export the Activity Log")
                .disabled(log.events.isEmpty)
                Button {
                    confirmingClear = true
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .help("Clear the Activity Log")
                .disabled(log.events.isEmpty)
            }
        }
        .confirmationDialog("Clear the activity log?", isPresented: $confirmingClear) {
            Button("Clear Log", role: .destructive) { log.clear() }
        } message: {
            Text("All \(log.events.count) recorded events will be deleted. This can't be undone.")
        }
    }

    private var totalMatching: Int {
        log.events.reduce(0) { $0 + (filter.includes($1.kind) ? 1 : 0) }
    }

    private var filtered: [ActivityEvent] {
        Array(log.events.lazy.reversed().filter { filter.includes($0.kind) }.prefix(Self.shownLimit))
    }

    private func todayCount(_ kind: ActivityEvent.Kind) -> Int {
        let start = Calendar.current.startOfDay(for: Date())
        return log.events.reduce(0) { $0 + ($1.kind == kind && $1.date >= start ? 1 : 0) }
    }

    private func summary(count: Int, label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text("\(count)").fontWeight(.semibold).foregroundStyle(color)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private struct DayGroup {
        let day: Date
        let title: String
        let events: [ActivityEvent]
    }

    private func groupedByDay(_ events: [ActivityEvent]) -> [DayGroup] {
        let calendar = Calendar.current
        var groups: [DayGroup] = []
        var current: [ActivityEvent] = []
        var currentDay: Date?
        for event in events {
            let day = calendar.startOfDay(for: event.date)
            if day != currentDay, let previous = currentDay {
                groups.append(DayGroup(day: previous, title: Self.title(for: previous), events: current))
                current = []
            }
            currentDay = day
            current.append(event)
        }
        if let day = currentDay {
            groups.append(DayGroup(day: day, title: Self.title(for: day), events: current))
        }
        return groups
    }

    private static func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "FoxyLock Activity \(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var lines = ["Date,Event,App,Bundle ID,Details"]
        let formatter = ISO8601DateFormatter()
        for event in log.events {
            let fields = [formatter.string(from: event.date), event.title, event.appName ?? "",
                          event.bundleIdentifier ?? "", event.detail ?? ""]
            lines.append(fields.map(Self.csvField).joined(separator: ","))
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    nonisolated private static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private struct ActivityRow: View {
    let event: ActivityEvent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: event.symbol)
                .font(.system(size: 14))
                .foregroundStyle(color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(event.date.formatted(date: .omitted, time: .standard))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var color: Color {
        switch event.kind {
        case .unlocked: return .green
        case .locked: return .orange
        case .failedAttempt, .quitBlocked: return .red
        case .paused: return .yellow
        case .protectionOff: return .secondary
        default: return .accentColor
        }
    }
}
