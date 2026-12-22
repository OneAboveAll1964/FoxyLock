import CoreGraphics
import Foundation

enum Desktops {
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopyDesktops = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias MoveWindows = @convention(c) (Int32, CFArray, UInt64) -> Void
    private typealias IsOrderedIn = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias GetType = @convention(c) (Int32, UInt64) -> Int32
    private typealias GetBounds = @convention(c) (Int32, CGWindowID, UnsafeMutablePointer<CGRect>) -> Int32

    private struct WindowServer {
        let connection: Int32
        let copyDisplays: CopyDisplays
        let copyDesktops: CopyDesktops
        let moveWindows: MoveWindows
        let isOrderedIn: IsOrderedIn
        let type: GetType

        init?() {
            guard let connection = SkyLight.connection,
                  let copyDisplays = SkyLight.function("SLSCopyManagedDisplaySpaces", as: CopyDisplays.self),
                  let copyDesktops = SkyLight.function("SLSCopySpacesForWindows", as: CopyDesktops.self),
                  let moveWindows = SkyLight.function("SLSMoveWindowsToManagedSpace", as: MoveWindows.self),
                  let isOrderedIn = SkyLight.function("SLSWindowIsOrderedIn", as: IsOrderedIn.self),
                  let type = SkyLight.function("SLSSpaceGetType", as: GetType.self) else { return nil }
            self.connection = connection
            self.copyDisplays = copyDisplays
            self.copyDesktops = copyDesktops
            self.moveWindows = moveWindows
            self.isOrderedIn = isOrderedIn
            self.type = type
        }
    }

    private static let server = WindowServer()
    private static let getBounds = SkyLight.function("SLSGetWindowBounds", as: GetBounds.self)
    private static let everyKind: Int32 = 7
    private static let fullScreenType: Int32 = 4

    static var isAvailable: Bool { server != nil }

    static var showing: Set<UInt64> {
        guard let server, let displays = server.copyDisplays(server.connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(displays.compactMap { display in
            ((display["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
        })
    }

    static func all(holding window: CGWindowID) -> [UInt64] {
        guard let server else { return [] }
        let desktops = server.copyDesktops(server.connection, everyKind, [window] as CFArray)?.takeRetainedValue()
        return (desktops as? [NSNumber] ?? []).map(\.uint64Value)
    }

    static func one(holding window: CGWindowID) -> UInt64? {
        let desktops = all(holding: window)
        guard desktops.count > 1 else { return desktops.first }
        let showing = showing
        return desktops.first(where: showing.contains) ?? desktops.first
    }

    static func hidden(holding window: CGWindowID) -> UInt64? {
        guard let desktop = one(holding: window) else { return nil }
        let showing = showing
        return showing.isEmpty || showing.contains(desktop) ? nil : desktop
    }

    static func isOrderedIn(_ window: CGWindowID) -> Bool {
        guard let server else { return false }
        var answer: UInt8 = 0
        return server.isOrderedIn(server.connection, window, &answer) == 0 && answer != 0
    }

    static func frame(of window: CGWindowID) -> CGRect? {
        guard let connection = SkyLight.connection, let getBounds else { return nil }
        var frame = CGRect.zero
        return getBounds(connection, window, &frame) == 0 && !frame.isEmpty ? frame : nil
    }

    static func isFullScreen(_ desktop: UInt64) -> Bool {
        guard let server else { return false }
        return server.type(server.connection, desktop) == fullScreenType
    }

    static func move(_ window: CGWindowID, to desktop: UInt64) {
        guard let server else { return }
        server.moveWindows(server.connection, [window] as CFArray, desktop)
    }
}
