import SwiftUI

struct WatchPane: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var proximity = WatchProximity.shared
    @State private var choosing = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $store.settings.useWatchProximity) {
                    Text("Lock apps when my Apple Watch moves away")
                    Text("Walk away from your Mac wearing your watch, and your protected apps lock behind you.")
                }
            } footer: {
                Text("Moving back never unlocks anything. To unlock with your watch, turn on Apple Watch in Unlocking.")
            }

            if store.settings.useWatchProximity {
                Section {
                    LabeledContent {
                        if store.settings.watchIdentifier == nil {
                            Button("Choose…") { choosing = true }
                        } else {
                            Button("Change…") { choosing = true }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            SettingsIcon(symbol: "applewatch", color: .green, size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(store.settings.watchName ?? "No watch chosen")
                                Text(statusText)
                                    .font(.caption)
                                    .foregroundStyle(statusColor)
                            }
                        }
                    }
                    if case .notAllowed = proximity.status {
                        LabeledContent("FoxyLock needs Bluetooth access to find your watch.") {
                            Button("Open Privacy Settings…") { SystemSettingsLink.bluetoothPrivacy() }
                        }
                        .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Your Apple Watch")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Slider(value: thresholdBinding, in: -90 ... -50, step: 1) {
                            Text("Lock when the watch is")
                        } minimumValueLabel: {
                            Text("Farther")
                        } maximumValueLabel: {
                            Text("Closer")
                        }
                        if case .near(let rssi) = proximity.status {
                            Text("Signal now: \(rssi) dBm, locks below \(store.settings.watchRSSIThreshold) dBm")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Distance")
                } footer: {
                    Text("Bluetooth signal varies with walls and how you wear the watch. If apps lock while you're at your Mac, move the slider toward Farther.")
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $choosing) {
            WatchChooser()
        }
    }

    private var thresholdBinding: Binding<Double> {
        // Left locks only when the watch is far (a weak signal), right as
        // soon as it moves a little.
        Binding {
            Double(store.settings.watchRSSIThreshold)
        } set: { value in
            store.settings.watchRSSIThreshold = Int(value.rounded())
        }
    }

    private var statusText: String {
        switch proximity.status {
        case .off: return "Off"
        case .bluetoothOff: return "Bluetooth is off"
        case .notAllowed: return "Bluetooth access not allowed"
        case .unsupported: return "This Mac doesn't support Bluetooth LE"
        case .notChosen: return "Choose the watch you wear"
        case .searching: return "Looking for your watch…"
        case .near: return "Nearby"
        case .away: return "Away: protected apps were locked"
        }
    }

    private var statusColor: Color {
        switch proximity.status {
        case .near: return .green
        case .away, .bluetoothOff, .notAllowed, .unsupported: return .orange
        default: return .secondary
        }
    }
}

/// Lists nearby Bluetooth devices so you can pick your watch.
private struct WatchChooser: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var proximity = WatchProximity.shared
    @State private var selection: UUID?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                SettingsIcon(symbol: "applewatch", color: .green, size: 44)
                Text("Choose Your Apple Watch")
                    .font(.headline)
                Text("Wear your watch near this Mac. It's usually the strongest signal with “Watch” in its name.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)

            List(proximity.candidates, selection: $selection) { device in
                HStack {
                    Image(systemName: device.looksLikeWatch ? "applewatch" : "dot.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    Text(device.name)
                    Spacer()
                    SignalBars(rssi: device.rssi)
                }
                .tag(device.id)
            }
            .listStyle(.inset)
            .overlay {
                if proximity.candidates.isEmpty {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(waitingText)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Use This Watch") {
                    if let device = proximity.candidates.first(where: { $0.id == selection }) {
                        proximity.choose(device)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
            .padding(16)
        }
        .frame(width: 420, height: 440)
        .onAppear { proximity.beginChoosing() }
        .onDisappear { proximity.endChoosing() }
    }

    private var waitingText: String {
        switch proximity.status {
        case .bluetoothOff: return "Turn on Bluetooth to find your watch."
        case .notAllowed: return "Allow Bluetooth access for FoxyLock in Privacy & Security."
        default: return "Looking for devices…"
        }
    }
}

private struct SignalBars: View {
    let rssi: Int

    var body: some View {
        let level = rssi > -55 ? 4 : rssi > -65 ? 3 : rssi > -75 ? 2 : 1
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1)
                    .fill(bar <= level ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: 3, height: CGFloat(3 + bar * 3))
            }
        }
        .help("\(rssi) dBm")
    }
}
