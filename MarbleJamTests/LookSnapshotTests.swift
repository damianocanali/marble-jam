import SceneKit
import XCTest
@testable import MarbleJam

/// Pictures of the 3D room as the player sees it, through the game's own camera, with a background chosen: the building
/// view with the marble waiting, a close-up of that marble, and the show camera the video uses. Each picture is printed to
/// the log as base64 JPEG lines (`MBIMG <name> <chunk>`) so it can be looked at from CI; CI's workflow prints those lines.
@MainActor
final class LookSnapshotTests: XCTestCase {
    private let course = Engine.demo(firstNotes: 6)
    private let view = CGSize(width: 390, height: 844)

    private func room(skin: Skin) -> Course3D {
        let room = Course3D()
        room.drivesView = false; room.reduceMotion = false
        room.setSkin(skin)
        let bg = BackgroundLibrary.bundled.first { $0.id == BackgroundLibrary.everydayID } ?? BackgroundLibrary.bundled.first
        room.setWall(bg.flatMap { UIImage(contentsOfFile: $0.image.path) }, tint: bg?.tint ?? 0)
        room.rebuild(course, beats: [], playing: false, cup: nil)
        return room
    }

    private func render(_ room: Course3D, size: CGSize, at time: Double = 0) -> UIImage {
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = room.scene; renderer.pointOfView = room.pointOfView
        return renderer.snapshot(atTime: time, with: size, antialiasingMode: .multisampling4X)
    }

    private func log(_ name: String, _ image: UIImage, quality: CGFloat = 0.72) {
        guard let data = image.jpegData(compressionQuality: quality) else { print("MBIMG \(name) none"); return }
        let b64 = data.base64EncodedString()
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 1500, limitedBy: b64.endIndex) ?? b64.endIndex
            print("MBIMG \(name) \(b64[i..<j])")
            i = j
        }
        print("MBIMG \(name) END")
        fflush(stdout)
    }

    private func crop(_ image: UIImage, centre: CGPoint, side: CGFloat) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let s = CGFloat(cg.width) / image.size.width                        // pixels per point
        let r = CGRect(x: (centre.x - side / 2) * s, y: (centre.y - side / 2) * s, width: side * s, height: side * s)
        return cg.cropping(to: r).map { UIImage(cgImage: $0) } ?? image
    }

    func testPicturesOfTheRoom() {
        let basket = Skins.skin("basketball") ?? Skins.classic
        // building: the marble waits at the hopper (the game passes marbleVisible: false then)
        let build = room(skin: basket)
        build.update(camY: 0, viewSize: view, playing: false, marbleAt: (course.dropX, course.dropY), marbleVisible: false, step: 1 / 60)
        let full = render(build, size: view)
        log("build", full)
        let k = view.width / Rules.width
        let big = render(build, size: CGSize(width: view.width * 3, height: view.height * 3))
        log("marble", crop(big, centre: CGPoint(x: course.dropX * k * 3, y: course.dropY * k * 3), side: 150), quality: 0.85)

        // the show camera, as the video draws it
        let show = room(skin: basket)
        show.rebuild(course, beats: [], playing: true, cup: nil)
        show.startShow(at: (course.dropX, course.dropY))
        let run = Engine.simulate(course, fine: true), p = run.position(at: min(1.2, run.duration))
        let size = CGSize(width: 360, height: 640)
        for f in 0..<3 { show.update(camY: p.y - 500, viewSize: size, playing: true, marbleAt: p, marbleVisible: true, step: 1 / 60); _ = f }
        log("show", render(show, size: size, at: 1))
    }
}
