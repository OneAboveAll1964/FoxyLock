import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Picks apps to protect: suggestions first, then every app on this Mac.
struct AppPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SettingsStore.shared
    @State private var apps: [InstalledApp] = []
    @State private var isLoading = true
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var extra: [InstalledApp] = []

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Add Apps")
                    .font(.title2.weight(.semibold))
                Text("Choose the apps that should ask for Touch ID or a password to open.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 20)
            .padding(.horizontal, 24)

            SearchField(text: $query, prompt: "Search Apps")
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

            Divider()

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !suggested.isEmpty {
                        Section("Suggested") {
                            ForEach(suggested) { row(for: $0) }
                        }
                    }
                    Section(query.isEmpty ? "All Apps" : "Results") {
                        ForEach(others) { row(for: $0) }
                    }
                }
                .listStyle(.inset)
                .overlay {
                    if suggested.isEmpty && others.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }

            Divider()

            HStack {
                Button("Other App…", action: chooseInFinder)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(addTitle, action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 480, height: 600)
        .task { await load() }
    }

    private var addTitle: String {
        selected.count > 1 ? "Add \(selected.count) Apps" : "Add"
    }

    private var allApps: [InstalledApp] {
        var seen = Set<String>()
        return (extra + apps).filter { seen.insert($0.bundleID).inserted }
    }

    private var filtered: [InstalledApp] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return allApps }
        return allApps.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.bundleID.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var suggested: [InstalledApp] {
        guard query.isEmpty else { return [] }
        let byID = Dictionary(allApps.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        return SuggestedApps.bundleIDs.compactMap { byID[$0] }.filter { !store.isAdded($0.bundleID) }
    }

    private var others: [InstalledApp] {
        let suggestedIDs = Set(suggested.map(\.bundleID))
        return filtered.filter { !suggestedIDs.contains($0.bundleID) }
    }

    private func row(for app: InstalledApp) -> some View {
        let added = store.isAdded(app.bundleID)
        return Toggle(isOn: Binding {
            added || selected.contains(app.bundleID)
        } set: { on in
            if on { selected.insert(app.bundleID) } else { selected.remove(app.bundleID) }
        }) {
            HStack(spacing: 8) {
                AppIconView(bundleID: app.bundleID, path: app.path, size: 24)
                Text(app.name)
                Spacer()
                if added {
                    Text("Added").foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(added)
    }

    private func load() async {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> InstalledApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, let url = app.bundleURL else {
                return nil
            }
            return InstalledApp(bundleID: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                path: url.path)
        }
        apps = await Task.detached(priority: .userInitiated) { InstalledApps.scan(running: running) }.value
        isLoading = false
    }

    private func chooseInFinder() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        panel.message = "Choose apps to protect with FoxyLock."
        guard panel.runModal() == .OK else { return }
        var refused: [String] = []
        for url in panel.urls {
            guard let app = InstalledApps.app(at: url) else { continue }
            guard Safety.canLock(app.bundleID) else {
                refused.append(app.name)
                continue
            }
            if !extra.contains(app) { extra.insert(app, at: 0) }
            if !store.isAdded(app.bundleID) { selected.insert(app.bundleID) }
        }
        if !refused.isEmpty {
            let alert = NSAlert()
            alert.messageText = refused.count == 1 ? "\(refused[0]) can't be locked" : "Some apps can't be locked"
            alert.informativeText = "FoxyLock never locks itself or the system tools you'd need to get back into your Mac, such as System Settings, Terminal and Activity Monitor."
            alert.runModal()
        }
    }

    private func add() {
        for app in allApps where selected.contains(app.bundleID) {
            _ = store.addApp(bundleIdentifier: app.bundleID, name: app.name, path: app.path)
        }
        dismiss()
    }
}

/// A rounded search field like the one in System Settings.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onAppear { focused = true }
    }
}
