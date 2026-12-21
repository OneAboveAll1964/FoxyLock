import SwiftUI

struct AboutPane: View {
    @ObservedObject private var accessibility = AccessibilityStatus.shared

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                    Text("FoxyLock")
                        .font(.title.weight(.semibold))
                    Text("Version \(Self.version)")
                        .foregroundStyle(.secondary)
                    Text("Locks your apps with Touch ID, your Apple Watch or a password.")
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            Section {
                PrivacyRow(symbol: "wifi.slash", title: "Works offline",
                           detail: "FoxyLock makes no network connections and has no updater, accounts or analytics.")
                PrivacyRow(symbol: "lock.doc", title: "Stays on this Mac",
                           detail: "Settings, the activity log and the password hash never leave your Mac.")
                PrivacyRow(symbol: "eye.slash", title: "Sees no content",
                           detail: "FoxyLock reads only where windows are, never what's in them, so it needs no Screen Recording access.")
            } header: {
                Text("Privacy")
            }

            Section {
                LabeledContent {
                    if accessibility.isTrusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Allow…") {
                            AccessibilityAccess.request()
                        }
                    }
                } label: {
                    Text("Accessibility")
                    Text("Optional. Lets you close, hide, zoom and move locked windows, and covers a window the moment it opens or moves.")
                }
            } header: {
                Text("Permissions")
            } footer: {
                if !accessibility.isTrusted {
                    Text("Already switched on in System Settings? That switch can belong to an older copy of FoxyLock: click Allow, then switch FoxyLock on. If it still shows Allow, remove FoxyLock from that list with the − button and click Allow again.")
                }
            }

            Section {
                LabeledContent("Made by") {
                    Link("OneAboveAll1964", destination: Self.authorURL)
                }
                Text("FoxyLock is open source under the MIT License.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { accessibility.check() }
    }

    static let authorURL = URL(string: "https://github.com/OneAboveAll1964")!

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

private struct PrivacyRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
