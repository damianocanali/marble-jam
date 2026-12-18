import SceneKit
import SpriteKit
import SwiftUI
import XCTest
@testable import MarbleJam

/// The game at every window size iOS 27 can give it: iPhone portrait, iPad in either orientation, and resized iPad windows
/// (the app is resizable, TN3192). The 2D layer, the 3D camera and touches must agree at each size, and pictures of the
/// menu, the game and the challenges are printed to the log as base64 JPEG lines (`MBIMG <name> <chunk>`) for CI to show.
@MainActor
final class LayoutSnapshotTests: XCTestCase {
    /// Window sizes in points: phones, iPads both ways, and resized iPad windows (wide and short, tall and narrow, square).
    static let sizes: [(name: String, size: CGSize)] = [
        ("phone", CGSize(width: 402, height: 874)), ("phone-se", CGSize(width: 375, height: 667)),
        ("ipad-portrait", CGSize(width: 1032, height: 1376)), ("ipad-landscape", CGSize(width: 1376, height: 1032)),
        ("ipad11-landscape", CGSize(width: 1210, height: 834)), ("window-wide", CGSize(width: 900, height: 560)),
        ("window-tall", CGSize(width: 520, height: 860)), ("window-square", CGSize(width: 700, height: 700)),
    ]

    // MARK: the layout itself

    func testTheCourseIsFullWidthWhenTallAndACentredColumnWhenWide() {
        for (name, size) in Self.sizes {
            let v = CourseViewport(size: size), w = Double(size.width), h = Double(size.height)
            XCTAssertGreaterThanOrEqual(v.visibleHeight, CourseViewport.minVisibleHeight - 0.01, name)
            XCTAssertLessThanOrEqual(Rules.width * v.scale, w + 0.01, "\(name): the whole course fits across")
            XCTAssertEqual(v.screenX(Rules.width / 2), w / 2, accuracy: 0.01, "\(name): centred")
            XCTAssertEqual(v.engineX(v.screenX(123)), 123, accuracy: 1e-9)
            if h / w >= CourseViewport.minVisibleHeight / Rules.width - 1e-9 {    // portrait screens: as before, edge to edge
                XCTAssertEqual(v.scale, w / Rules.width, accuracy: 1e-9, name); XCTAssertEqual(v.offsetX, 0, accuracy: 0.01, name)
            } else {                                                         // wide: the course's height decides, wall on both sides
                XCTAssertEqual(v.visibleHeight, CourseViewport.minVisibleHeight, accuracy: 0.01, name); XCTAssertGreaterThan(v.offsetX, 0, name)
            }
        }
        let land = CourseViewport(size: CGSize(width: 1376, height: 1032))
        XCTAssertEqual(land.offsetX, (1376 - 720 * 1032 / 960) / 2, accuracy: 0.01, "iPad landscape: a 774-point column in the middle")
    }

    /// At every size the 2D layer (labels, guides, where touches land) and the 3D room's camera put each engine point on the
    /// same screen point, and a touch there is read back as that engine point.
    func testTwoDThreeDAndTouchesAgreeAtEverySize() {
        for (name, size) in Self.sizes {
            let view = SKView(frame: CGRect(origin: .zero, size: size))
            let scene = RunScene(size: CGSize(width: 1, height: 1)); scene.scaleMode = .resizeFill   // as SpriteView starts it
            view.presentScene(scene)
            if scene.size != size { scene.size = size }
            let world = scene.worldNode
            let pose = SceneMapping.buildCamera(camY: scene.camY, viewSize: size)
            let points: [(x: Double, y: Double)] = [(0.0, scene.camY + 100), (Rules.width, scene.camY + 300), (360, scene.camY + 500), (90, scene.camY + 800)]
            let projected = project(pose, size, points)
            for (i, (x, y)) in points.enumerated() {
                let onScreen = scene.convertPoint(toView: scene.convert(CGPoint(x: x, y: y), from: world))
                XCTAssertEqual(Double(onScreen.x), Double(projected[i].x), accuracy: 0.6, "\(name): 2D and 3D x for \(x),\(y)")
                XCTAssertEqual(Double(onScreen.y), Double(projected[i].y), accuracy: 0.6, "\(name): 2D and 3D y for \(x),\(y)")
                let v = CourseViewport(size: size)
                XCTAssertEqual(Double(onScreen.x), v.screenX(x), accuracy: 0.6, "\(name): the course's column")
                let touch = world.convert(scene.convertPoint(fromView: onScreen), from: scene)     // what touchesBegan reads
                XCTAssertEqual(Double(touch.x), x, accuracy: 0.01, name); XCTAssertEqual(Double(touch.y), y, accuracy: 0.01, name)
            }
            let hopper = scene.convertPoint(toView: scene.convert(CGPoint(x: 360, y: scene.camY + 175 / CourseViewport(size: size).scale), from: world))
            XCTAssertEqual(Double(hopper.y), 175, accuracy: 0.6, "\(name): the top of the course sits under the header")
        }
    }

    /// Turning the iPad (or resizing its window) while looking at the top of the course keeps the hopper under the header.
    func testTurningTheIPadKeepsTheTopOfTheCourseInView() {
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 1032, height: 1376))
        let scene = RunScene(size: CGSize(width: 1, height: 1)); scene.scaleMode = .resizeFill
        view.presentScene(scene)
        if scene.size != view.bounds.size { scene.size = view.bounds.size }
        let top = -175 / CourseViewport(size: scene.size).scale
        XCTAssertEqual(scene.camY, top, accuracy: 0.01)
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 600, height: 900), CGSize(width: 1032, height: 1376)] {
            scene.size = size
            XCTAssertEqual(scene.camY, -175 / CourseViewport(size: size).scale, accuracy: 0.01, "\(size)")
        }
    }

    /// The show camera (the drop, and the video) keeps its target in the middle and the marble about the size it is while
    /// building, in a wide window as in a tall one.
    func testShowCameraAtWideSizes() {
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 900, height: 560), CGSize(width: 402, height: 874)] {
            let v = CourseViewport(size: size), t = (x: 360.0, y: 1000.0)
            let s = project(SceneMapping.showCamera(target: t, viewSize: size), size, [t, (t.x - 100, t.y), (t.x + 100, t.y)])
            XCTAssertEqual(Double(s[0].x), Double(size.width) / 2, accuracy: 1); XCTAssertEqual(Double(s[0].y), Double(size.height) / 2, accuracy: 1)
            let marble = Double(s[2].x - s[1].x) / 200, building = v.scale
            XCTAssertEqual(marble / building, 1, accuracy: 0.2, "\(size): about the same size as while building")
        }
    }

    private func project(_ pose: SceneMapping.Pose, _ size: CGSize, _ points: [(x: Double, y: Double)]) -> [CGPoint] {
        let view = SCNView(frame: CGRect(origin: .zero, size: size)), scene = SCNScene(); view.scene = scene
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.fieldOfView = pose.fov; cam.camera!.zNear = 0.01; cam.camera!.zFar = 500
        cam.position = pose.position; cam.eulerAngles = pose.angles
        scene.rootNode.addChildNode(cam); view.pointOfView = cam
        return points.map { let s = view.projectPoint(SceneMapping.scene(x: $0.x, y: $0.y)); return CGPoint(x: CGFloat(s.x), y: CGFloat(s.y)) }
    }

    // MARK: pictures

    private func log(_ name: String, _ image: UIImage, quality: CGFloat = 0.6) {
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

    private var windowScene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }

    /// Turns the iPad (simulator) to `orientations` and waits for the scene to follow. False if it didn't.
    private func turn(_ scene: UIWindowScene, to orientations: UIInterfaceOrientationMask, landscape: Bool) async -> Bool {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { error in print("turning: \(error)") }
        for _ in 0..<40 {
            let b = scene.effectiveGeometry.coordinateSpace.bounds.size
            if (b.width > b.height) == landscape { try? await Task.sleep(nanoseconds: 500_000_000); return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    /// A window of `size` at the top left of the screen, like a resized iPad window, showing `content`; its picture after it settles.
    private func picture<V: View>(_ scene: UIWindowScene, size: CGSize, settle: Double = 1.5, _ content: V) async throws -> UIImage {
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: content.environment(\.theme, Theme.standard).environment(\.marbleSkin, Skins.classic))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        XCTAssertEqual(window.bounds.size, size)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// The menu, the game (3D room, the demo song, a pad selected) and the challenges at each size that fits on this
    /// simulator's screen: on the iPad, portrait first, then turned to landscape for the landscape and window sizes.
    func testPicturesOfTheLayouts() async throws {
        guard let scene = windowScene else { throw XCTSkip("no window scene") }
        let background = BackgroundLibrary.bundled.first { $0.id == BackgroundLibrary.everydayID } ?? BackgroundLibrary.bundled.first
        let defaults = UserDefaults(suiteName: "layout-\(UUID().uuidString)")!
        let progress = ChallengeProgress(defaults: defaults)
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        defer { if pad { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in } } }

        var shown: [String] = []
        for landscape in pad ? [false, true] : [false] {
            if pad {
                let turned = await turn(scene, to: landscape ? .landscapeRight : .portrait, landscape: landscape)
                XCTAssertTrue(turned, "the iPad turns \(landscape ? "to landscape" : "upright")")
            }
            let screen = scene.effectiveGeometry.coordinateSpace.bounds.size
            func fits(_ s: CGSize) -> Bool { s.width <= screen.width + 0.5 && s.height <= screen.height + 0.5 }
            // the whole screen, then the windows that fit: on the iPad the tall ones while it stands, the rest once it's turned
            var sizes = [(name: Self.sizes.first { $0.size == screen }?.name ?? "screen-\(Int(screen.width))x\(Int(screen.height))", size: screen)]
            sizes += Self.sizes.filter { fits($0.size) && $0.size != screen && (landscape || !pad || $0.size.height >= $0.size.width) }
            for (name, size) in sizes where !shown.contains(name) {
                shown.append(name)
                let model = GameModel(); model.loadDemo()
                model.selected = model.course.pads.first { $0.kind == .bar }?.id
                log("layout-\(name)-menu", try await picture(scene, size: size, settle: 2,
                    MenuView(background: background, backgrounds: BackgroundLibrary.bundled, season: nil, backgroundID: .constant(""),
                             onCreate: {}, onChallenges: {}, onStore: {}, onAccount: {})))
                log("layout-\(name)-game", try await picture(scene, size: size, settle: 2,
                    ContentView(model: model, background: background, progress: progress, onMenu: {})))
                log("layout-\(name)-challenges", try await picture(scene, size: size, settle: 2.5,
                    ChallengesView(progress: progress, background: background, season: nil, onPlay: { _ in }, onBack: {})))
            }
        }
        print("layouts shown: \(shown)")
        XCTAssertFalse(shown.isEmpty)
        if pad { XCTAssertTrue(shown.contains { $0.hasSuffix("landscape") || $0.hasPrefix("window") }, "landscape and window sizes: \(shown)") }
    }

    /// The show camera (the drop, and the shared video's look) through the game's 3D room in iPad landscape.
    func testPictureOfTheShowCameraInLandscape() {
        let course = Engine.demo(firstNotes: 6), size = CGSize(width: 1376, height: 1032)
        let room = Course3D(); room.drivesView = false; room.reduceMotion = false
        room.setSkin(Skins.skin("basketball"))
        room.rebuild(course, beats: [], playing: true, cup: nil)
        room.startShow(at: (course.dropX, course.dropY))
        let run = Engine.simulate(course, fine: true), p = run.position(at: min(1.2, run.duration))
        for _ in 0..<3 { room.update(camY: p.y - 500, viewSize: size, playing: true, marbleAt: p, marbleVisible: true, step: 1 / 60) }
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = room.scene; renderer.pointOfView = room.pointOfView
        log("layout-show-ipad-landscape", renderer.snapshot(atTime: 1, with: size, antialiasingMode: .multisampling4X))

        let build = Course3D(); build.drivesView = false
        build.rebuild(course, beats: [], playing: false, cup: nil)
        build.update(camY: -175 / CourseViewport(size: size).scale, viewSize: size, playing: false, marbleAt: (course.dropX, course.dropY),
                     marbleVisible: false, step: 1 / 60)
        renderer.scene = build.scene; renderer.pointOfView = build.pointOfView
        log("layout-room-ipad-landscape", renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X))
    }
}
