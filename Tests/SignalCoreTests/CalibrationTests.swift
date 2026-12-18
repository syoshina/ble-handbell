import Foundation
import XCTest
@testable import SignalCore

final class CalibrationTests: XCTestCase {
    func testCaptureIgnoresInvalidAndOutOfWindowReadingsAndTakesMedian() throws {
        var capture = CalibrationCapture(point: .far, startedAt: 20)
        capture.record(-20, at: 19.99)
        capture.record(-20, at: 30)
        capture.record(0, at: 20)
        for (index, rssi) in [-110, -74, -73, -72, -70, -40].enumerated() {
            capture.record(rssi, at: 20 + Double(index))
        }
        let result = try capture.result()
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.median, -72.5)
        XCTAssertEqual(result.minimum, -110)
        XCTAssertEqual(result.maximum, -40)
        XCTAssertGreaterThan(result.standardDeviation, 0)
    }

    func testInsufficientSamplesAndUnusableRangeReportDifferentErrors() {
        let capture = CalibrationCapture(point: .near, startedAt: 0)
        XCTAssertThrowsError(try capture.result()) { XCTAssertEqual($0 as? CalibrationError, .tooFewSamples) }
        let far = CalibrationReading(median: -65, count: 10)
        XCTAssertThrowsError(try CalibrationCapture.quickProfile(far: far, near: far, mode: .easy)) {
            XCTAssertEqual($0 as? CalibrationError, .reversed)
        }
        let near = CalibrationReading(median: -50, count: 10)
        XCTAssertThrowsError(try CalibrationCapture.quickProfile(far: far, near: near, mode: .full)) {
            XCTAssertEqual($0 as? CalibrationError, .narrow(minimumWidth: 16))
        }
    }

    func testQuickCalibrationSplitsEachScaleIndependently() throws {
        let far = CalibrationReading(median: -70, count: 8)
        let near = CalibrationReading(median: -30, count: 9)
        let five = try CalibrationCapture.quickProfile(far: far, near: near, mode: .easy)
        let eight = try CalibrationCapture.quickProfile(far: far, near: near, mode: .full)
        XCTAssertEqual(five.boundaries, [-62, -54, -46, -38])
        XCTAssertEqual(eight.boundaries, [-65, -60, -55, -50, -45, -40, -35])
        XCTAssertFalse(five.isValid(for: .full))
        XCTAssertEqual(try JSONDecoder().decode(CalibrationProfile.self, from: JSONEncoder().encode(eight)), eight)
    }

    func testManualBoundariesDriveMapperAndRejectNonIncreasingInputs() {
        let profile = CalibrationProfile(minimum: -70, maximum: -30, boundaries: [-66, -63, -53, -37])
        XCTAssertTrue(profile.isValid(for: .easy))
        let invalid = CalibrationProfile(minimum: -70, maximum: -30, boundaries: [-66, -63, -63, -37])
        XCTAssertFalse(invalid.isValid(for: .easy))
        let outside = CalibrationProfile(minimum: -70, maximum: -30, boundaries: [-71, -63, -53, -37])
        XCTAssertFalse(outside.isValid(for: .easy))
        var mapper = NoteMapper(mode: .easy, profile: profile)
        XCTAssertEqual(mapper.centers, [-68, -64.5, -58, -45, -33.5])
        XCTAssertEqual(mapper.update(rssi: -63), .e4)
        XCTAssertEqual(mapper.update(rssi: -52), .e4)
        XCTAssertEqual(mapper.update(rssi: -51.5), .f4)
    }

    func testPreciseCalibrationPlacesBoundariesBetweenMediansAndFlagsOverlap() {
        let readings = [-70, -63, -60, -45, -32].map { value in
            CalibrationReading(median: Double(value), count: 10, minimum: value - 2, maximum: value + 2)
        }
        let result = PreciseCalibration(readings: readings, mode: .easy)
        XCTAssertEqual(result.profile?.boundaries, [-66.5, -61.5, -52.5, -38.5])
        XCTAssertEqual(result.gaps, [7, 3, 15, 13])
        XCTAssertEqual(result.overlapping, [false, true, false, false])
        XCTAssertNil(PreciseCalibration(readings: Array(readings.reversed()), mode: .easy).profile)
        XCTAssertNil(PreciseCalibration(readings: Array(readings.dropLast()), mode: .easy).profile)
    }
}
