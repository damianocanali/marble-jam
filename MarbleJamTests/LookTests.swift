import XCTest
@testable import MarbleJam

final class LookTests: XCTestCase {
    func testThreeDUnlessChosenOtherwiseOrLowPower() {
        XCTAssertTrue(Look.uses3D(prefers3D: true, lowPower: false))
        XCTAssertFalse(Look.uses3D(prefers3D: true, lowPower: true), "Low Power Mode plays in Classic 2D")
        XCTAssertFalse(Look.uses3D(prefers3D: false, lowPower: false), "the player chose Classic 2D")
        XCTAssertFalse(Look.uses3D(prefers3D: false, lowPower: true))
    }

    func testTheChoiceKeepsItsStoredName() {
        XCTAssertEqual(Look.key, "renderer.3d", "renaming it would reset everyone's choice")
    }
}
