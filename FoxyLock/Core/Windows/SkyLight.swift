import AppKit

enum SkyLight {
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

    static let connection = function("SLSMainConnectionID", as: (@convention(c) () -> Int32).self)?()

    static func function<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let library else { return nil }
        return dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }
}

enum WindowOrder {
    private typealias SetLevel = @convention(c) (Int32, UInt32, Int32) -> Int32
    private typealias Order = @convention(c) (Int32, UInt32, Int32, UInt32) -> Int32

    private static let setLevel = SkyLight.function("SLSSetWindowLevel", as: SetLevel.self)
    private static let order = SkyLight.function("SLSOrderWindow", as: Order.self)
    private static let above: Int32 = 1

    static func bringForward(_ window: Int, to level: Int) {
        guard let connection = SkyLight.connection, let setLevel, let order, let id = UInt32(exactly: window),
              setLevel(connection, id, Int32(level)) == 0 else { return }
        _ = order(connection, id, above, 0)
    }

    static func place(_ window: Int, _ mode: NSWindow.OrderingMode, _ other: Int) {
        guard let connection = SkyLight.connection, let order, let id = UInt32(exactly: window),
              let otherID = UInt32(exactly: other) else { return }
        _ = order(connection, id, Int32(mode.rawValue), otherID)
    }
}

enum WindowClip {
    private typealias NewRegion = @convention(c) (UnsafePointer<CGRect>, Int32, UnsafeMutablePointer<Unmanaged<CFTypeRef>?>) -> Int32
    private typealias NewTransaction = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private typealias SetClip = @convention(c) (CFTypeRef, UInt32, CFTypeRef?) -> Void
    private typealias Commit = @convention(c) (CFTypeRef, Int32) -> Int32

    private static let newRegion = SkyLight.function("CGSNewRegionWithRectList", as: NewRegion.self)
    private static let newTransaction = SkyLight.function("SLSTransactionCreate", as: NewTransaction.self)
    private static let setClip = SkyLight.function("SLSTransactionSetWindowGlobalClipShape", as: SetClip.self)
    private static let commit = SkyLight.function("SLSTransactionCommit", as: Commit.self)

    static func set(_ clips: [Int: [CGRect]?]) {
        guard let connection = SkyLight.connection, let newRegion, let setClip, let commit,
              let transaction = newTransaction?(connection)?.takeRetainedValue() else { return }
        for (window, rects) in clips {
            guard let id = UInt32(exactly: window) else { continue }
            var region: Unmanaged<CFTypeRef>?
            if let rects, newRegion(rects, Int32(rects.count), &region) != 0 { continue }
            setClip(transaction, id, region?.takeRetainedValue())
        }
        _ = commit(transaction, 0)
    }
}

enum ScreenUpdates {
    private typealias Change = @convention(c) (Int32) -> Int32

    private static let disable = SkyLight.function("SLSDisableUpdate", as: Change.self)
    private static let reenable = SkyLight.function("SLSReenableUpdate", as: Change.self)
    private static let longestPause: TimeInterval = 0.25
    private static var pausedAt: Date?

    static func pause() -> Bool {
        guard pausedAt == nil, let connection = SkyLight.connection, let disable, reenable != nil,
              disable(connection) == 0 else { return false }
        let start = Date()
        pausedAt = start
        DispatchQueue.main.asyncAfter(deadline: .now() + longestPause) {
            MainActor.assumeIsolated {
                if pausedAt == start { resume() }
            }
        }
        return true
    }

    static func resume() {
        guard pausedAt != nil, let connection = SkyLight.connection, let reenable else { return }
        pausedAt = nil
        _ = reenable(connection)
    }
}
