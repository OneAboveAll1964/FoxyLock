import Foundation

nonisolated struct Delay: Codable, Hashable, Comparable, Sendable {
    var seconds: Int

    static let never = Delay(seconds: -1)
    static let immediately = Delay(seconds: 0)

    static func seconds(_ value: Int) -> Delay { Delay(seconds: value) }
    static func minutes(_ value: Int) -> Delay { Delay(seconds: value * 60) }
    static func hours(_ value: Int) -> Delay { Delay(seconds: value * 3600) }

    var isNever: Bool { seconds < 0 }
    var isImmediate: Bool { seconds == 0 }

    var interval: TimeInterval? { isNever ? nil : TimeInterval(seconds) }

    init(seconds: Int) {
        self.seconds = seconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        seconds = (try? container.decode(Int.self)) ?? -1
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(seconds)
    }

    static func < (lhs: Delay, rhs: Delay) -> Bool {
        switch (lhs.isNever, rhs.isNever) {
        case (true, true): return false
        case (true, false): return false
        case (false, true): return true
        case (false, false): return lhs.seconds < rhs.seconds
        }
    }

    func label(zero: String = "Immediately", never: String = "Never") -> String {
        if isNever { return never }
        if isImmediate { return zero }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        return formatter.string(from: TimeInterval(seconds)) ?? "\(seconds) s"
    }
}

nonisolated extension Delay {
    static let switchAwayChoices: [Delay] = [
        .never, .immediately, .seconds(30), .minutes(1), .minutes(2), .minutes(5),
        .minutes(10), .minutes(15), .minutes(30), .hours(1),
    ]

    static let idleChoices: [Delay] = [
        .never, .minutes(1), .minutes(2), .minutes(3), .minutes(5), .minutes(10),
        .minutes(15), .minutes(30), .hours(1),
    ]

    static let unlockLimitChoices: [Delay] = [
        .never, .minutes(5), .minutes(15), .minutes(30), .hours(1), .hours(2),
        .hours(4), .hours(8),
    ]

    static let autoQuitChoices: [Delay] = [
        .never, .immediately, .minutes(1), .minutes(5), .minutes(15), .minutes(30), .hours(1),
    ]

    static func choices(_ choices: [Delay], including current: Delay) -> [Delay] {
        choices.contains(current) ? choices : (choices + [current]).sorted()
    }
}

nonisolated extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? defaultValue
    }
}
