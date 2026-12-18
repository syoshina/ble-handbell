import Foundation
import XCTest
@testable import SignalCore

final class SignalProcessorTests: XCTestCase {
    func testFilteringAndIntervalIgnoreInvalidSamples() throws {
        var processor = SignalProcessor()
        let date = Date()
        XCTAssertEqual(processor.receive(-60, at: date, tick: 1)?.filtered, -60)
        XCTAssertNil(processor.receive(0, at: date, tick: 2))
        XCTAssertNil(processor.receive(-128, at: date, tick: 2))
        let second = try XCTUnwrap(processor.receive(-50, at: date, tick: 3))
        XCTAssertEqual(second.filtered, -55)
        XCTAssertEqual(second.interval, 2)
        XCTAssertNil(processor.receive(-90, at: date, tick: 2))
    }

    func testTimeoutAndRecovery() {
        var processor = SignalProcessor()
        XCTAssertFalse(processor.isFresh(at: 0))
        processor.receive(-65, at: Date(), tick: 1)
        XCTAssertTrue(processor.isFresh(at: 3.99))
        XCTAssertFalse(processor.isFresh(at: 4))
        XCTAssertEqual(processor.receive(-40, at: Date(), tick: 5)?.filtered, -40)
        XCTAssertEqual(processor.latest?.interval, 4)
    }

    func testIdentityValidation() {
        let uuid = "12345678-1234-1234-1234-123456789ABC"
        XCTAssertEqual(BeaconIdentity(uuid: uuid, major: "0", minor: "65535")?.minor, 65535)
        XCTAssertNil(BeaconIdentity(uuid: uuid, major: "65536", minor: "1"))
        XCTAssertNil(BeaconIdentity(uuid: "", major: "0", minor: "0"))
    }

    func testRuntimeTuningPreservesLastReading() {
        var processor = SignalProcessor()
        processor.receive(-60, at: Date(), tick: 1)
        processor.configure(alpha: 0.25, timeout: 5)
        XCTAssertTrue(processor.isFresh(at: 4))
        XCTAssertEqual(processor.receive(-40, at: Date(), tick: 4)?.filtered, -55)
        XCTAssertFalse(processor.isFresh(at: 9))
    }
}
