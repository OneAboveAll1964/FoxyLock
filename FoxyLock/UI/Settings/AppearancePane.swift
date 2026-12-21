import ApplicationServices
import SwiftUI

struct AppearancePane: View {
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                CoverPreview(material: store.settings.coverMaterial,
                             showsIcon: store.settings.coverShowsAppIcon,
                             showsName: store.settings.coverShowsAppName,
                             sample: sample)
                    .frame(height: 210)
                    .listRowInsets(EdgeInsets())
                Picker("Background", selection: $store.settings.coverMaterial) {
                    ForEach(CoverMaterial.allCases) { material in
                        Text(material.title).tag(material)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Lock Screen")
            } footer: {
                Text(materialSummary)
            }

            Section {
                Toggle("Show the app's icon", isOn: $store.settings.coverShowsAppIcon)
                Toggle("Show the app's name", isOn: $store.settings.coverShowsAppName)
            } footer: {
                Text("Hide both so people nearby can't tell which app is locked.")
            }

            Section {
                Toggle("Show window buttons", isOn: $store.settings.showWindowControls)
                if store.settings.showWindowControls && !hasAccessibility {
                    LabeledContent("Needs Accessibility access") {
                        Button("Allow…") { AccessibilityAccess.request() }
                    }
                }
            } footer: {
                Text("Close, hide or zoom a locked window from its lock screen, or drag the lock screen by its top edge to move the window. The app stays locked.")
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            hasAccessibility = AXIsProcessTrusted()
        }
    }

    @State private var hasAccessibility = AXIsProcessTrusted()

    /// The app shown in the preview: a protected app, WhatsApp first.
    private var sample: (name: String, icon: NSImage) {
        let whatsApp: Set<String> = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
        let apps = store.apps.sorted { whatsApp.contains($0.bundleIdentifier) && !whatsApp.contains($1.bundleIdentifier) }
        if let app = apps.first { return (app.name, AppIcons.icon(for: app)) }
        for id in ["net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                        NSWorkspace.shared.icon(forFile: url.path))
            }
        }
        return ("Messages", NSWorkspace.shared.icon(for: .application))
    }

    private var materialSummary: String {
        switch store.settings.coverMaterial {
        case .frosted: return "A light blur in Light Mode and a dark one in Dark Mode. The window's content can't be read through it."
        case .dark: return "A dark blur in every appearance."
        case .solid: return "A plain background with nothing showing through."
        }
    }
}

/// A small mock of a locked window with the chosen background.
private struct CoverPreview: View {
    let material: CoverMaterial
    let showsIcon: Bool
    let showsName: Bool
    let sample: (name: String, icon: NSImage)

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.31), Color(red: 0.85, green: 0.33, blue: 0.42),
                                    Color(red: 0.45, green: 0.32, blue: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            window
                .frame(width: 320, height: 172)
        }
    }

    private var window: some View {
        ZStack {
            // The locked window's content, as if seen through the cover.
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 8) {
                        Circle().fill(Color.green.opacity(0.7)).frame(width: 18, height: 18)
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.35))
                            .frame(width: CGFloat(110 + (row * 37) % 90), height: 7)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))

            background

            VStack(spacing: 7) {
                if showsIcon {
                    ZStack(alignment: .bottomTrailing) {
                        Image(nsImage: sample.icon)
                            .resizable()
                            .frame(width: 38, height: 38)
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.orange, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }
                if showsName {
                    Text("\(sample.name) is locked")
                        .font(.system(size: 12, weight: .semibold))
                }
                HStack(spacing: 6) {
                    Image(systemName: "touchid")
                        .font(.system(size: 15))
                        .foregroundStyle(.pink)
                    Capsule()
                        .fill(.quaternary)
                        .frame(width: 110, height: 20)
                        .overlay(alignment: .leading) {
                            Text("Enter Password")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 9)
                        }
                }
            }
            .environment(\.colorScheme, material == .dark ? .dark : colorScheme)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    private var background: some View {
        switch material {
        case .frosted:
            Rectangle().fill(.thickMaterial)
        case .dark:
            Rectangle().fill(.ultraThickMaterial).environment(\.colorScheme, .dark)
        case .solid:
            Rectangle().fill(Color(nsColor: .windowBackgroundColor))
        }
    }
}
