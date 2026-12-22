import ApplicationServices
import SwiftUI

struct AppearancePane: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var accessibility = AccessibilityStatus.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section {
                CoverPreview(material: store.settings.coverMaterial,
                             backdrop: backdrop,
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
                if store.settings.showWindowControls && !accessibility.isTrusted {
                    LabeledContent("Needs Accessibility access") {
                        Button("Allow…") { AccessibilityAccess.request() }
                    }
                }
            } footer: {
                Text("Close, hide or zoom a locked window from its lock screen, or drag the lock screen by its top edge to move the window. The app stays locked.")
            }
        }
        .formStyle(.grouped)
        .onAppear { accessibility.check() }
    }

    private var sample: (id: String, name: String, icon: NSImage) {
        let whatsApp: Set<String> = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
        let apps = store.apps.sorted { whatsApp.contains($0.bundleIdentifier) && !whatsApp.contains($1.bundleIdentifier) }
        if let app = apps.first { return (app.bundleIdentifier, app.name, AppIcons.icon(for: app)) }
        for id in ["net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return (id, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                        NSWorkspace.shared.icon(forFile: url.path))
            }
        }
        return ("sample", "Messages", NSWorkspace.shared.icon(for: .application))
    }

    private var backdrop: NSImage? {
        let settings = store.settings
        guard settings.coverMaterial != .solid else { return nil }
        let isDark = settings.coverMaterial == .dark || colorScheme == .dark
        let image = CoverBackdrop.image(for: sample.id, icon: settings.coverShowsAppIcon ? sample.icon : nil, dark: isDark)
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    private var materialSummary: String {
        switch store.settings.coverMaterial {
        case .frosted: return "The app's own colors, softly blurred. Light in Light Mode and dark in Dark Mode, and nothing of the window shows through."
        case .dark: return "The app's own colors on a dark background, in every appearance."
        case .solid: return "A plain background without the app's colors."
        }
    }
}

private struct CoverPreview: View {
    let material: CoverMaterial
    let backdrop: NSImage?
    let showsIcon: Bool
    let showsName: Bool
    let sample: (id: String, name: String, icon: NSImage)
    @Environment(\.colorScheme) private var colorScheme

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
            if let backdrop {
                Image(nsImage: backdrop).resizable()
            } else {
                Color(nsColor: .windowBackgroundColor)
            }

            VStack(spacing: 7) {
                if showsIcon {
                    LockedAppIcon(icon: sample.icon, size: 40)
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
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }
}
