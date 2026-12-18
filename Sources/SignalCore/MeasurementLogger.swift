import Foundation

public enum MeasurementEventType: String {
    case rssi, shake, playback
    case mockShake = "mock_shake"
}

public enum MeasurementSource: String {
    case ble, mock
}

public struct MeasurementEvent {
    public let time: Date
    public let tick: TimeInterval
    public let type: MeasurementEventType
    public let source: MeasurementSource
    public let instrument: String
    public let signal: SignalSample?
    public let currentNote: BellNote?
    public let playedNote: BellNote?
    public let acceleration: Double?

    public init(time: Date, tick: TimeInterval, type: MeasurementEventType,
                source: MeasurementSource, instrument: String, signal: SignalSample?,
                currentNote: BellNote?, playedNote: BellNote? = nil, acceleration: Double? = nil) {
        self.time = time
        self.tick = tick
        self.type = type
        self.source = source
        self.instrument = instrument
        self.signal = signal
        self.currentNote = currentNote
        self.playedNote = playedNote
        self.acceleration = acceleration
    }
}

public final class MeasurementLogger {
    public static let eventLimit = 36_000
    public private(set) var isRecording = false
    private var startTick: TimeInterval?
    private var events: [MeasurementEvent] = []

    public init() {}

    public var count: Int { events.count }
    public var isFull: Bool { count >= Self.eventLimit }

    public func start(at tick: TimeInterval) {
        guard !isFull else { return }
        if startTick == nil { startTick = tick }
        isRecording = true
    }

    public func stop() { isRecording = false }

    public func reset() {
        stop()
        startTick = nil
        events.removeAll()
    }

    public func record(_ event: MeasurementEvent) {
        guard isRecording, let startTick, event.tick >= startTick else { return }
        events.append(event)
        if isFull { stop() }
    }

    public func csv() -> String {
        let header = [
            "Timestamp", "Elapsed Time", "Event Type", "Raw RSSI", "Filtered RSSI",
            "Current Note", "Played Note", "Shake Detected", "Acceleration Magnitude",
            "RSSI Update Interval", "Source", "Instrument"
        ].joined(separator: ",")
        guard let startTick else { return header + "\r\n" }
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rows = events.map { event in
            let shake = event.type == .shake || event.type == .mockShake
            return [
                clock.string(from: event.time), decimal(event.tick - startTick), event.type.rawValue,
                event.signal.map { String($0.raw) } ?? "", event.signal.map { decimal($0.filtered) } ?? "",
                event.currentNote?.rawValue ?? "", event.playedNote?.rawValue ?? "", shake ? "true" : "false",
                event.acceleration.map(decimal) ?? "", event.signal?.interval.map(decimal) ?? "",
                event.source.rawValue, escaped(event.instrument)
            ].joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\r\n") + "\r\n"
    }

    private func decimal(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private func escaped(_ text: String) -> String {
        guard text.contains(",") || text.contains("\"") || text.contains(where: \.isNewline) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

public struct RSSIStatistics {
    public let mean: Double
    public let median: Double
    public let standardDeviation: Double
    public let minimum: Int
    public let maximum: Int
    public var range: Int { maximum - minimum }

    public init?(_ values: [Int]) {
        let sorted = values.sorted()
        guard let minimum = sorted.first, let maximum = sorted.last else { return nil }
        self.minimum = minimum
        self.maximum = maximum
        let count = sorted.count
        let mean = sorted.reduce(0.0) { $0 + Double($1) } / Double(count)
        self.mean = mean
        median = (Double(sorted[(count - 1) / 2]) + Double(sorted[count / 2])) / 2
        standardDeviation = (sorted.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(count)).squareRoot()
    }
}
