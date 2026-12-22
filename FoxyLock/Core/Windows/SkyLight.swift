import Foundation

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
