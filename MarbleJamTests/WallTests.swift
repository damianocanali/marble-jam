import XCTest
@testable import MarbleJam

/// Songs go from pad to pad: the marble never touches a side wall on the way (it used to ricochet off them, see the
/// Christmas reel), and stays `Engine.wallMargin` clear of them.
final class WallTests: XCTestCase {
    private func assertOffTheWalls(_ c: Course, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let run = Engine.simulate(c)
        XCTAssertTrue(run.walls.isEmpty, "\(name): touches a wall \(Set(run.walls.map { ($0 * 4).rounded() / 4 }).count) times", file: file, line: line)
        XCTAssertTrue(run.clearOfWalls(from: 0, to: run.duration), "\(name): comes within \(Engine.wallMargin) points of a wall", file: file, line: line)
    }

    func testBuiltInSongsGoFromPadToPad() {
        let songs = Songbook.all + Seasons.all.flatMap(\.songs) + HolidaySongs.all
        for r in songs {
            let start = Date()
            let c = r.course(), run = Engine.simulate(c)
            print(String(format: "layOut %@: %d notes in %.2f s", r.name, r.melody.count, Date().timeIntervalSince(start)))
            XCTAssertEqual(run.hits.map(\.pad), Array(0..<r.melody.count), "\(r.name): every note, in order")
            XCTAssertTrue(run.hits.allSatisfy { Engine.isOnBeat($0.time) }, "\(r.name): on the beat")
            assertOffTheWalls(c, r.name)
        }
        let start = Date()
        assertOffTheWalls(Engine.demo(), "the demo")
        print(String(format: "layOut the demo: %.2f s", Date().timeIntervalSince(start)))   // laid out at first launch
        assertOffTheWalls(Engine.demo(firstNotes: 14), "the menu's demo")
    }

    /// "+ Pad" in the builder: each new pad bounces the marble on without touching a wall.
    @MainActor
    func testPadsAddedInTheBuilderKeepTheMarbleOffTheWalls() {
        let m = GameModel()
        for _ in 0..<16 { m.addPad() }
        XCTAssertEqual(Engine.simulate(m.course).hits.count, 16, "every new pad plays")
        assertOffTheWalls(m.course, "a song made with + Pad")
    }

    func testAWallTouchIsSeen() {
        var c = Course(); c.classic = true
        c.pads = [Pad(kind: .bar, x: c.dropX, y: c.dropY + 200, angle: -0.9, note: 3)]   // steep, sends it left into the wall
        let run = Engine.simulate(c)
        XCTAssertFalse(run.walls.isEmpty)
        XCTAssertFalse(run.clearOfWalls(from: 0, to: run.duration))
    }
}
