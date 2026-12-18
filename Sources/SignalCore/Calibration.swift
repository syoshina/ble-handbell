import Foundation

public struct CalibrationProfile: Codable, Equatable {
    public let minimum: Double
    public let maximum: Double
    public let boundaries: [Double]

    public init(minimum: Double, maximum: Double, boundaries: [Double]) {
        self.minimum = minimum
        self.maximum = maximum
        self.boundaries = boundaries
    }

    public func isValid(for mode: ScaleMode) -> Bool {
        let points = [minimum] + boundaries + [maximum]
        return boundaries.count == mode.rawValue - 1
            && points.allSatisfy { (-127 ... -1).contains($0) }
            && zip(points, points.dropFirst()).allSatisfy { $0 < $1 }
    }

    public static func evenlySpaced(for mode: ScaleMode, minimum: Double = -65, maximum: Double = -40) -> Self {
        let width = (maximum - minimum) / Double(mode.rawValue)
        return Self(minimum: minimum, maximum: maximum,
                    boundaries: (1..<mode.rawValue).map { minimum + Double($0) * width })
    }
}

public struct CalibrationReading: Equatable {
    public let median: Double
    public let count: Int
    public let minimum: Int
    public let maximum: Int
    public let standardDeviation: Double

    public init(median: Double, count: Int, minimum: Int = 0, maximum: Int = 0,
                standardDeviation: Double = 0) {
        self.median = median
        self.count = count
        self.minimum = minimum
        self.maximum = maximum
        self.standardDeviation = standardDeviation
    }
}

public enum CalibrationPoint: Equatable {
    case far, near, note(BellNote)
}

public enum CalibrationError: LocalizedError, Equatable {
    case tooFewSamples
    case reversed
    case narrow(minimumWidth: Double)

    public var errorDescription: String? {
        switch self {
        case .tooFewSamples: return "有効なサンプルが5件未満です。受信状態を確認して再測定してください。"
        case .reversed: return "近点のRSSIが遠点以下です。端末の向きや測定地点を変えて再測定してください。"
        case .narrow(let width):
            return "RSSI差が小さすぎます。このモードでは \(width.formatted()) dB 以上を目安に地点を選び直してください。"
        }
    }
}

public struct CalibrationCapture {
    public static let duration: TimeInterval = 10
    public let point: CalibrationPoint
    public let deadline: TimeInterval
    private var samples: [Int] = []

    public init(point: CalibrationPoint, startedAt: TimeInterval) {
        self.point = point
        deadline = startedAt + Self.duration
    }

    public var count: Int { samples.count }

    public mutating func record(_ raw: Int, at tick: TimeInterval) {
        guard tick >= deadline - Self.duration, tick < deadline, (-127 ... -1).contains(raw) else { return }
        samples.append(raw)
    }

    public func result() throws -> CalibrationReading {
        guard count >= 5 else { throw CalibrationError.tooFewSamples }
        let sorted = samples.sorted()
        let median = (Double(sorted[(count - 1) / 2]) + Double(sorted[count / 2])) / 2
        let mean = sorted.reduce(0.0) { $0 + Double($1) } / Double(count)
        let variance = sorted.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(count)
        return CalibrationReading(median: median, count: count, minimum: sorted[0],
                                  maximum: sorted[count - 1], standardDeviation: variance.squareRoot())
    }

    public static func quickProfile(far: CalibrationReading, near: CalibrationReading, mode: ScaleMode,
                                    hysteresis: Double? = nil) throws -> CalibrationProfile {
        let width = near.median - far.median
        guard width > 0 else { throw CalibrationError.reversed }
        let minimumWidth = Double(mode.rawValue) * max(1, 2 * (hysteresis ?? mode.hysteresis))
        guard width >= minimumWidth else { throw CalibrationError.narrow(minimumWidth: minimumWidth) }
        return .evenlySpaced(for: mode, minimum: far.median, maximum: near.median)
    }
}

public struct PreciseCalibration {
    public let profile: CalibrationProfile?
    public let gaps: [Double]
    public let overlapping: [Bool]

    public init(readings: [CalibrationReading], mode: ScaleMode) {
        gaps = zip(readings, readings.dropFirst()).map { $1.median - $0.median }
        overlapping = zip(readings, readings.dropFirst()).map {
            max($0.minimum, $1.minimum) <= min($0.maximum, $1.maximum)
        }
        guard readings.count == mode.rawValue, gaps.allSatisfy({ $0 > 0 }),
              let first = readings.first, let last = readings.last,
              let firstGap = gaps.first, let lastGap = gaps.last else {
            profile = nil
            return
        }
        let candidate = CalibrationProfile(
            minimum: max(-127, first.median - firstGap / 2),
            maximum: min(-1, last.median + lastGap / 2),
            boundaries: zip(readings, readings.dropFirst()).map { ($0.median + $1.median) / 2 }
        )
        profile = candidate.isValid(for: mode) ? candidate : nil
    }
}
