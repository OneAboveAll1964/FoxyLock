import AppKit

final class MissionControlWatcher {
    static let shared = MissionControlWatcher()

    var onChange: ((Bool) -> Void)?

    private(set) var isShowing = false

    private var probe: NSWindow?
    private var timer: Timer?

    private init() {}

    func setActive(_ active: Bool) {
        if active {
            guard timer == nil else { return }
            makeProbe()
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            timer.tolerance = 0.002
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            probe?.orderOut(nil)
            probe = nil
            if isShowing {
                isShowing = false
                onChange?(false)
            }
        }
    }

    func checkNow() {
        let entries = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        let showing = entries.contains(where: Self.isOverview)
        if showing { setActive(true) }
        guard showing != isShowing else { return }
        isShowing = showing
        Log.windows.info("Window overview \(showing ? "opened" : "closed", privacy: .public)")
        onChange?(showing)
    }

    private func makeProbe() {
        guard probe == nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: 18)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0.01
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.canHide = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.orderFrontRegardless()
        probe = window
    }

    private func check() {
        guard let probe else { return }
        if !probe.isVisible { probe.orderFrontRegardless() }
        let entries = (CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], CGWindowID(probe.windowNumber))
            as? [[String: Any]]) ?? []
        let showing = entries.contains(where: Self.isOverview)
        guard showing != isShowing else { return }
        isShowing = showing
        Log.windows.info("Window overview \(showing ? "opened" : "closed", privacy: .public)")
        onChange?(showing)
    }

    nonisolated private static func isOverview(_ entry: [String: Any]) -> Bool {
        guard let owner = entry[kCGWindowOwnerName as String] as? String else { return false }
        let layer = entry[kCGWindowLayer as String] as? Int ?? 0
        let shieldLevels: Range<Int>
        switch owner {
        case "WindowManager": shieldLevels = 18..<24
        case "Dock": shieldLevels = 18..<dockLevel
        default: return false
        }
        guard shieldLevels.contains(layer),
              let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return false }
        return NSScreen.screens.contains { screen in
            bounds.width >= screen.frame.width * 0.9 && bounds.height >= screen.frame.height * 0.9
        }
    }

    nonisolated private static let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
}
