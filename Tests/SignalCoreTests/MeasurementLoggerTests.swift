import Foundation
import XCTest
@testable import SignalCore

final class MeasurementLoggerTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    func testCSVIncludesSeparateEventsAndSource() {
        let logger = MeasurementLogger()
        var processor = SignalProcessor()
        processor.receive(-70, at: date, tick: 21)
        let sample = processor.receive(-66, at: date, tick: 22)
        logger.start(at: 21)
        logger.record(event(.rssi, at: 22, signal: sample))
        logger.record(event(.shake, at: 22.25, signal: sample, acceleration: 1.7))
        logger.record(event(.playback, at: 22.26, signal: sample, playedNote: .e4, acceleration: 1.7))
        logger.record(event(.mockShake, at: 23, source: .mock))

        let lines = logger.csv().components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 6)
        XCTAssertTrue(lines[0].hasPrefix("Timestamp,Elapsed Time,Event Type,Raw RSSI,Filtered RSSI"))
        XCTAssertEqual(lines[1], "1970-01-01T00:00:00.000Z,1.000,rssi,-66,-68.000,E4,,false,,1.000,ble,handbell")
        XCTAssertEqual(lines[2], "1970-01-01T00:00:00.000Z,1.250,shake,-66,-68.000,E4,,true,1.700,1.000,ble,handbell")
        XCTAssertEqual(lines[3], "1970-01-01T00:00:00.000Z,1.260,playback,-66,-68.000,E4,E4,false,1.700,1.000,ble,handbell")
        XCTAssertEqual(lines[4], "1970-01-01T00:00:00.000Z,2.000,mock_shake,,,,,true,,,mock,handbell")
    }

    func testStopResumeAndReset() {
        let logger = MeasurementLogger()
        logger.record(event(.rssi, at: 5))
        logger.start(at: 10)
        logger.record(event(.rssi, at: 11))
        logger.stop()
        logger.record(event(.rssi, at: 12))
        logger.start(at: 15)
        logger.record(event(.rssi, at: 16))
        XCTAssertEqual(logger.count, 2)
        XCTAssertTrue(logger.csv().contains(",6.000,rssi,"))
        logger.reset()
        XCTAssertFalse(logger.isRecording)
        XCTAssertEqual(logger.count, 0)
        logger.start(at: 20)
        logger.record(event(.rssi, at: 21))
        XCTAssertTrue(logger.csv().contains(",1.000,rssi,"))
    }

    func testRecordingStopsAtLimit() {
        let logger = MeasurementLogger()
        logger.start(at: 1)
        for index in 0...MeasurementLogger.eventLimit {
            logger.record(event(.rssi, at: Double(index + 1)))
        }
        XCTAssertTrue(logger.isFull)
        XCTAssertFalse(logger.isRecording)
        XCTAssertEqual(logger.count, MeasurementLogger.eventLimit)
        logger.start(at: 100)
        XCTAssertFalse(logger.isRecording)
    }

    func testSignalStatistics() throws {
        XCTAssertNil(RSSIStatistics([]))
        let stats = try XCTUnwrap(RSSIStatistics([-70, -60, -65, -65]))
        XCTAssertEqual(stats.mean, -65)
        XCTAssertEqual(stats.median, -65)
        XCTAssertEqual(stats.minimum, -70)
        XCTAssertEqual(stats.maximum, -60)
        XCTAssertEqual(stats.range, 10)
        XCTAssertEqual(stats.standardDeviation, 12.5.squareRoot(), accuracy: 0.001)
    }

    private func event(_ type: MeasurementEventType, at tick: TimeInterval, source: MeasurementSource = .ble,
                       signal: SignalSample? = nil, playedNote: BellNote? = nil,
                       acceleration: Double? = nil) -> MeasurementEvent {
        MeasurementEvent(time: date, tick: tick, type: type, source: source, instrument: "handbell",
                         signal: signal, currentNote: signal == nil ? nil : .e4,
                         playedNote: playedNote, acceleration: acceleration)
    }
}
