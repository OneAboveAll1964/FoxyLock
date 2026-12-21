import SwiftUI

struct LockingPane: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var engine = LockEngine.shared

    var body: some View {
        Form {
            Section {
                LockStyleChooser(selection: $store.settings.defaultLockStyle)
            } header: {
                Text("Lock Style")
            } footer: {
                Text(store.settings.defaultLockStyle.summary + " Each app can use its own style in Apps.")
            }

            Section {
                Toggle(isOn: $store.settings.keepLockedAppsHidden) {
                    Text("Hide locked apps in the background")
                    Text("Keeps their windows out of Mission Control, window previews and screen sharing. Their lock screens stay where the windows were.")
                }
            }

            LockRulesSections(rules: $store.settings.defaultRules)

            Section {
                LabeledContent {
                    Button("Lock All Apps") { engine.lockAll() }
                        .disabled(!engine.hasUnlockedApps)
                } label: {
                    Text("Lock every protected app now")
                    Text(lockAllHint)
                }
            } footer: {
                Text("Apps with custom rules in Apps keep their own rules. Quitting a protected app always locks it.")
            }
        }
        .formStyle(.grouped)
    }

    private var lockAllHint: String {
        if let combo = store.settings.shortcut(for: .lockAll) {
            return "Or press \(combo.displayString) anywhere."
        }
        return "Set a shortcut for this in Shortcuts."
    }
}

/// Three illustrated choices, like the appearance choices in System Settings.
struct LockStyleChooser: View {
    @Binding var selection: LockStyle

    var body: some View {
        HStack(spacing: 18) {
            Spacer(minLength: 0)
            ForEach(LockStyle.allCases) { style in
                Button {
                    selection = style
                } label: {
                    VStack(spacing: 7) {
                        LockStyleThumbnail(style: style)
                            .frame(width: 108, height: 70)
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selection == style ? Color.accentColor : .clear, lineWidth: 3)
                                    .padding(-4)
                            }
                        Text(style.title)
                            .font(.callout)
                            .foregroundStyle(selection == style ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == style ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }
}

/// A tiny desktop showing what each lock style does.
private struct LockStyleThumbnail: View {
    let style: LockStyle

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.36, green: 0.55, blue: 0.95), Color(red: 0.62, green: 0.42, blue: 0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                // Another app's window, still usable.
                miniWindow(color: Color(nsColor: .windowBackgroundColor))
                    .frame(width: size.width * 0.42, height: size.height * 0.5)
                    .position(x: size.width * 0.27, y: size.height * 0.4)

                switch style {
                case .windows:
                    lockedWindow
                        .frame(width: size.width * 0.5, height: size.height * 0.58)
                        .position(x: size.width * 0.66, y: size.height * 0.56)
                case .hideApp:
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: size.width * 0.5, height: size.height * 0.58)
                        .position(x: size.width * 0.66, y: size.height * 0.56)
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .position(x: size.width * 0.66, y: size.height * 0.56)
                case .fullScreen:
                    Rectangle().fill(.ultraThinMaterial)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
    }

    private var lockedWindow: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(.regularMaterial)
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
    }

    private func miniWindow(color: Color) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(color)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 2) {
                    Circle().fill(.red.opacity(0.8))
                    Circle().fill(.yellow.opacity(0.8))
                    Circle().fill(.green.opacity(0.8))
                }
                .frame(width: 13, height: 4)
                .padding(3)
            }
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
    }
}
