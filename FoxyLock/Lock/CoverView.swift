import SwiftUI

/// How much of the lock screen fits on one cover.
final class CoverLayout: ObservableObject {
    enum Kind: Equatable {
        /// Icon, title, Touch ID button and password field.
        case full
        /// Icon and name only, for small windows.
        case compact
        /// Just a lock, for tiny windows.
        case badge
        /// Blur only (extra screens in Cover Screen style).
        case blank
    }

    @Published var kind: Kind

    init(kind: Kind = .full) {
        self.kind = kind
    }

    func update(for size: CGSize) {
        let new: Kind
        if size.width >= 300 && size.height >= 300 {
            new = .full
        } else if size.width >= 110 && size.height >= 90 {
            new = .compact
        } else {
            new = .badge
        }
        if new != kind { kind = new }
    }
}

/// The SwiftUI content of a cover.
struct CoverView: View {
    @ObservedObject var model: UnlockModel
    @ObservedObject var layout: CoverLayout
    @ObservedObject var store = SettingsStore.shared

    var body: some View {
        ZStack {
            Color.clear
            switch layout.kind {
            case .full:
                UnlockCard(model: model,
                           showsIcon: store.settings.coverShowsAppIcon,
                           showsName: store.settings.coverShowsAppName)
            case .compact:
                CompactLock(model: model,
                            showsIcon: store.settings.coverShowsAppIcon,
                            showsName: store.settings.coverShowsAppName)
            case .badge:
                Image(systemName: "lock.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
            case .blank:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - Full lock screen

private struct UnlockCard: View {
    @ObservedObject var model: UnlockModel
    let showsIcon: Bool
    let showsName: Bool
    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if showsIcon {
                LockedAppIcon(icon: model.icon, size: 84)
                    .padding(.bottom, 18)
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 18)
            }

            Text(showsName ? "\(model.appName) is locked" : "Locked")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Text(caption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)

            VStack(spacing: 12) {
                if model.showsBiometricButton {
                    Button {
                        model.unlockWithBiometrics()
                    } label: {
                        Label(model.biometricTitle, systemImage: model.biometricSymbol)
                            .frame(minWidth: 206)
                    }
                    .controlSize(.large)
                    .prominentStyle()
                    .disabled(model.isPrompting || model.isBlocked)
                }
                if model.showsPasswordField {
                    PasswordField(model: model, focused: $passwordFocused)
                }
            }
            .padding(.top, 22)

            Text(model.message ?? " ")
                .font(.callout)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(minHeight: 36, alignment: .top)
                .padding(.top, 10)
                .opacity(model.message == nil ? 0 : 1)
        }
        .frame(maxWidth: 340)
        .padding(.horizontal, 24)
        .modifier(ShakeEffect(progress: CGFloat(model.failureCount)))
        .animation(.linear(duration: 0.42), value: model.failureCount)
        .onAppear(perform: focusField)
        .onChange(of: model.focusRequest) { focusField() }
    }

    private var caption: String {
        if model.failedAttempts > 0 {
            return model.failedAttempts == 1 ? "1 failed attempt" : "\(model.failedAttempts) failed attempts"
        }
        return model.reason?.coverCaption ?? "Unlock to continue"
    }

    private func focusField() {
        guard model.showsPasswordField else { return }
        DispatchQueue.main.async { passwordFocused = true }
    }
}

private struct PasswordField: View {
    @ObservedObject var model: UnlockModel
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 4) {
            SecureField("Enter Password", text: $model.password)
                .textFieldStyle(.plain)
                .focused(focused)
                .onSubmit { model.submitPassword() }
                .disabled(model.isChecking || model.isBlocked)

            ZStack {
                if model.isChecking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        model.submitPassword()
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 19))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.password.isEmpty || model.isBlocked)
                    .opacity(model.password.isEmpty ? 0.35 : 1)
                    .help("Unlock")
                }
            }
            .frame(width: 22, height: 22)
        }
        .padding(.leading, 13)
        .padding(.trailing, 5)
        .frame(width: 240, height: 32)
        .background(Capsule().fill(.quaternary))
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
    }
}

// MARK: - Small windows

private struct CompactLock: View {
    @ObservedObject var model: UnlockModel
    let showsIcon: Bool
    let showsName: Bool

    var body: some View {
        VStack(spacing: 6) {
            if showsIcon {
                LockedAppIcon(icon: model.icon, size: 36)
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(showsName ? model.appName : "Locked")
                .font(.headline)
                .lineLimit(1)
            if showsName {
                Text("Locked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
    }
}

// MARK: - Pieces

/// An app icon with a small lock badge.
struct LockedAppIcon: View {
    let icon: NSImage
    var size: CGFloat

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.16), radius: size * 0.06, y: size * 0.03)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .background(Circle().fill(Color.black.opacity(0.72)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: max(1, size * 0.018)))
                    .offset(x: size * 0.05, y: size * 0.05)
            }
    }
}

/// Shakes horizontally once each time `progress` grows by one.
struct ShakeEffect: GeometryEffect {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(progress * .pi * 6), y: 0))
    }
}

extension View {
    /// The prominent button style of the running macOS version.
    @ViewBuilder
    func prominentStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

extension LockReason {
    /// A short line for the lock screen.
    var coverCaption: String {
        switch self {
        case .launched: return "Locked since it opened"
        case .quit: return "Locked since it reopened"
        case .windowsClosed: return "Locked when its windows closed"
        case .hidden: return "Locked when it was hidden"
        case .switchedAway: return "Locked after you switched away"
        case .idle: return "Locked after a period of inactivity"
        case .unlockExpired: return "Locked when the unlock time ran out"
        case .sleep: return "Locked when your Mac went to sleep"
        case .screenLocked: return "Locked when the screen locked"
        case .userSwitched: return "Locked when you switched users"
        case .watchLeft: return "Locked when your Apple Watch moved away"
        case .lockAll: return "Locked with Lock All"
        case .lockApp: return "Locked by you"
        case .protectionResumed: return "Locked when protection turned back on"
        case .started: return "Locked when FoxyLock started"
        case .added: return "Locked when you added it to FoxyLock"
        }
    }
}
