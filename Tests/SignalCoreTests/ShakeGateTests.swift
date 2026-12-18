import XCTest
@testable import SignalCore

final class ShakeGateTests: XCTestCase {
    func testQuietRearmAndCooldownAllowDistinctShakes() {
        var gate = ShakeGate()
        XCTAssertFalse(gate.detect(magnitude: 2, at: 0))
        XCTAssertFalse(gate.detect(magnitude: 0.2, at: 0.02))
        XCTAssertFalse(gate.detect(magnitude: 0.2, at: 0.10))
        XCTAssertTrue(gate.detect(magnitude: 1.25, at: 0.11))
        XCTAssertFalse(gate.detect(magnitude: 2, at: 0.13))
        XCTAssertFalse(gate.detect(magnitude: 0.1, at: 0.14))
        XCTAssertFalse(gate.detect(magnitude: 0.1, at: 0.22))
        XCTAssertFalse(gate.detect(magnitude: 2, at: 0.23))
        XCTAssertFalse(gate.detect(magnitude: 0.1, at: 0.26))
        XCTAssertFalse(gate.detect(magnitude: 0.1, at: 0.34))
        XCTAssertTrue(gate.detect(magnitude: 2, at: 0.35))
        XCTAssertFalse(gate.detect(magnitude: 2, at: 0.70))
    }
}
