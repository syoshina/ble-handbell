import Foundation

public struct ShakeGate {
    public static let cooldown: TimeInterval = 0.2

    private var quietSince: TimeInterval?
    private var lastShake: TimeInterval?
    private var armed = false

    public init() {}

    public mutating func detect(magnitude: Double, at tick: TimeInterval,
                                threshold: Double = 1.25, cooldown: TimeInterval = Self.cooldown) -> Bool {
        if magnitude <= 0.45 {
            if quietSince == nil { quietSince = tick }
            if let quietSince, tick - quietSince >= 0.075 { armed = true }
            return false
        }

        quietSince = nil
        guard magnitude >= threshold, armed else { return false }
        armed = false
        if let lastShake, tick - lastShake < cooldown { return false }
        lastShake = tick
        return true
    }
}
