import Foundation

public struct BeaconIdentity: Equatable {
    public let uuid: UUID
    public let major: UInt16
    public let minor: UInt16

    public init?(uuid: String, major: String, minor: String) {
        guard let id = UUID(uuidString: uuid.trimmingCharacters(in: .whitespacesAndNewlines)),
              let major = UInt16(major.trimmingCharacters(in: .whitespacesAndNewlines)),
              let minor = UInt16(minor.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.uuid = id
        self.major = major
        self.minor = minor
    }
}

public struct SignalSample {
    public let time: Date
    public let raw: Int
    public let filtered: Double
    public let interval: TimeInterval?
}

public struct SignalProcessor {
    public static let defaultTimeout: TimeInterval = 3

    public private(set) var latest: SignalSample?
    private var lastTick: TimeInterval?
    private var alpha: Double
    public private(set) var timeout: TimeInterval

    public init(alpha: Double = 0.5, timeout: TimeInterval = SignalProcessor.defaultTimeout) {
        precondition((0...1).contains(alpha) && timeout > 0)
        self.alpha = alpha
        self.timeout = timeout
    }

    public mutating func configure(alpha: Double, timeout: TimeInterval) {
        precondition((0...1).contains(alpha) && timeout > 0)
        self.alpha = alpha
        self.timeout = timeout
    }

    @discardableResult
    public mutating func receive(_ raw: Int, at time: Date, tick: TimeInterval) -> SignalSample? {
        guard raw < 0, raw >= -127, lastTick.map({ tick >= $0 }) ?? true else { return nil }
        let interval = lastTick.map { tick - $0 }
        let previous = isFresh(at: tick) ? latest?.filtered : nil
        let filtered = previous.map { $0 + alpha * (Double(raw) - $0) } ?? Double(raw)
        let sample = SignalSample(time: time, raw: raw, filtered: filtered, interval: interval)
        lastTick = tick
        latest = sample
        return sample
    }

    public func isFresh(at tick: TimeInterval) -> Bool {
        guard let lastTick else { return false }
        let age = tick - lastTick
        return age >= 0 && age < timeout
    }
}
