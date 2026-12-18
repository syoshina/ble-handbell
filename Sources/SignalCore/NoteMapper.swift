import Foundation

public enum BellNote: String, CaseIterable {
    case c4 = "C4", d4 = "D4", e4 = "E4", f4 = "F4", g4 = "G4"
    case a4 = "A4", b4 = "B4", c5 = "C5"

    public var name: String {
        switch self {
        case .c4, .c5: return "ド"
        case .d4: return "レ"
        case .e4: return "ミ"
        case .f4: return "ファ"
        case .g4: return "ソ"
        case .a4: return "ラ"
        case .b4: return "シ"
        }
    }

    public var frequency: Double {
        switch self {
        case .c4: return 261.63
        case .d4: return 293.66
        case .e4: return 329.63
        case .f4: return 349.23
        case .g4: return 392.00
        case .a4: return 440.00
        case .b4: return 493.88
        case .c5: return 523.25
        }
    }

    public var label: String { "\(name)（\(rawValue)）" }
}

public enum ScaleMode: Int, CaseIterable {
    case easy = 5
    case full = 8

    public var notes: [BellNote] { Array(BellNote.allCases.prefix(rawValue)) }
    public var hysteresis: Double { self == .easy ? 1.5 : 1.0 }
}

public struct NoteMapper {
    public let mode: ScaleMode
    public let boundaries: [Double]
    public let centers: [Double]
    public private(set) var currentNote: BellNote?
    private let notes: [BellNote]
    private let hysteresis: Double

    public init(mode: ScaleMode, range: ClosedRange<Double> = -65 ... -40) {
        self.init(mode: mode, profile: .evenlySpaced(for: mode,
                                                     minimum: range.lowerBound, maximum: range.upperBound))
    }

    public init(mode: ScaleMode, profile: CalibrationProfile, hysteresis: Double? = nil) {
        precondition(profile.isValid(for: mode))
        self.mode = mode
        self.hysteresis = hysteresis ?? mode.hysteresis
        notes = mode.notes
        boundaries = profile.boundaries
        let edges = [profile.minimum] + boundaries + [profile.maximum]
        centers = zip(edges, edges.dropFirst()).map { ($0 + $1) / 2 }
    }

    @discardableResult
    public mutating func update(rssi: Double) -> BellNote? {
        guard rssi.isFinite else { return currentNote }
        var index: Int
        if let currentNote, let previous = notes.firstIndex(of: currentNote) {
            index = previous
            while index < boundaries.count && rssi >= boundaries[index] + hysteresis {
                index += 1
            }
            while index > 0 && rssi < boundaries[index - 1] - hysteresis {
                index -= 1
            }
        } else {
            index = boundaries.prefix { rssi >= $0 }.count
        }
        currentNote = notes[index]
        return currentNote
    }

    public mutating func reset() { currentNote = nil }
}
