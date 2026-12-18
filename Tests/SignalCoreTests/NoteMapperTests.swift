import XCTest
@testable import SignalCore

final class NoteMapperTests: XCTestCase {
    func testEasyModeBoundariesAndClamping() {
        var mapper = NoteMapper(mode: .easy)
        XCTAssertEqual(mapper.boundaries, [-60, -55, -50, -45])
        XCTAssertEqual(mapper.centers, [-62.5, -57.5, -52.5, -47.5, -42.5])
        for (rssi, note) in [(-127.0, BellNote.c4), (-60, .d4), (-55, .e4), (-50, .f4), (-45, .g4), (-1, .g4)] {
            mapper.reset()
            XCTAssertEqual(mapper.update(rssi: rssi), note)
        }
    }

    func testFullScaleMapsAllEightNotesInOrder() {
        var mapper = NoteMapper(mode: .full)
        XCTAssertEqual(mapper.boundaries, [-61.875, -58.75, -55.625, -52.5, -49.375, -46.25, -43.125])
        XCTAssertEqual(mapper.centers.count, BellNote.allCases.count)
        for (center, note) in zip(mapper.centers, BellNote.allCases) {
            mapper.reset()
            XCTAssertEqual(mapper.update(rssi: center), note)
        }
    }

    func testHysteresisBothDirectionsAndLargeJump() {
        var mapper = NoteMapper(mode: .easy)
        XCTAssertEqual(mapper.update(rssi: -64), .c4)
        XCTAssertEqual(mapper.update(rssi: -59), .c4)
        XCTAssertEqual(mapper.update(rssi: -58.5), .d4)
        XCTAssertEqual(mapper.update(rssi: -61.5), .d4)
        XCTAssertEqual(mapper.update(rssi: -61.6), .c4)
        XCTAssertEqual(mapper.update(rssi: -40), .g4)
        XCTAssertEqual(mapper.update(rssi: -70), .c4)
        mapper.reset()
        XCTAssertNil(mapper.currentNote)
    }
}
