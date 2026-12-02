import XCTest
@testable import MarbleJam

/// The run being played is drawn from every engine step (240 a second), so the marble moves smoothly at 120 frames a
/// second and touches each pad exactly, instead of turning back a little short of it between 60-a-second samples.
final class SmoothRunTests: XCTestCase {
    private func course() -> Course {
        var c = Course()
        c.pads = [Pad(kind: .bar, x: c.dropX, y: c.dropY + 120, angle: 0.3, note: 3)]
        return c
    }

    func testOnlyThePlayedRunKeepsEveryStep() {
        XCTAssertTrue(Engine.simulate(course()).fine.isEmpty, "previews and puzzle checks stay light")
        let run = Engine.simulate(course(), fine: true)
        XCTAssertEqual(run.fine.count / 2, run.fineSpin.count)
        XCTAssertEqual(Double(run.fine.count / 2), Double(run.path.count / 2) * 4, accuracy: 4)
    }

    func testTheFinePathAgreesWithThePreviewAndTheTimingIsUnchanged() {
        let coarse = Engine.simulate(course()), fine = Engine.simulate(course(), fine: true)
        XCTAssertEqual(coarse.path, fine.path)
        XCTAssertEqual(coarse.hits.map(\.time), fine.hits.map(\.time))
        for k in stride(from: 0, to: coarse.path.count / 2, by: 7) {
            let p = fine.position(at: Double(k) / 60)
            XCTAssertEqual(p.x, coarse.path[k * 2], accuracy: 1e-9); XCTAssertEqual(p.y, coarse.path[k * 2 + 1], accuracy: 1e-9)
        }
    }

    func testTheDrawnMarbleTouchesThePad() {
        let c = course(), run = Engine.simulate(c, fine: true), e = c.pads[0].ends
        func gap(_ x: Double, _ y: Double) -> Double {
            let ex = e.2 - e.0, ey = e.3 - e.1, u = max(0, min(1, ((x - e.0) * ex + (y - e.1) * ey) / (ex * ex + ey * ey)))
            return hypot(x - e.0 - ex * u, y - e.1 - ey * u)
        }
        let touch = Rules.radius + Rules.thickness / 2
        let fineGap = stride(from: 0, to: run.fine.count, by: 2).map { gap(run.fine[$0], run.fine[$0 + 1]) }.min()!
        let coarseGap = stride(from: 0, to: run.path.count, by: 2).map { gap(run.path[$0], run.path[$0 + 1]) }.min()!
        XCTAssertEqual(fineGap, touch, accuracy: 0.5, "every step reaches the contact")
        XCTAssertGreaterThan(coarseGap, fineGap, "60-a-second samples miss it")
    }
}
