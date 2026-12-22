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

    /// The content laid out in a window of exactly `size` points, like a resized iPad window or a turned iPad, and its picture
    /// once it has settled. A size bigger than this simulator's screen (iPad landscape on an upright iPad: simulators don't
    /// turn on request, iPadOS gives resizable apps the say) is laid out at full size and shown scaled down to fit, so the
    /// layout is the real one and the picture a little smaller.
    private func picture<V: View>(_ scene: UIWindowScene, size: CGSize, settle: Double = 1.5, _ content: V) async throws -> UIImage {
        let screen = scene.coordinateSpace.bounds.size
        let k = min(1, screen.width / size.width, screen.height / size.height)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: (size.width * k).rounded(.down), height: (size.height * k).rounded(.down))
        let root = UIViewController(), host = UIHostingController(rootView: content.environment(\.theme, Theme.standard)
                                                                    .environment(\.marbleSkin, Skins.classic))
        window.rootViewController = root
        root.addChild(host); root.view.addSubview(host.view)
        host.view.autoresizingMask = []                                     // keeps its size: only the transform scales it
        host.view.bounds = CGRect(origin: .zero, size: size)
        host.view.transform = CGAffineTransform(scaleX: k, y: k)
        host.view.center = CGPoint(x: size.width * k / 2, y: size.height * k / 2)
        host.didMove(toParent: root)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        XCTAssertEqual(host.view.bounds.size, size, "laid out at the window's size")
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// The menu, the game (3D room, the demo song, a pad selected) and the challenges: on the iPad at every size (portrait,
    /// landscape and resized windows), on the iPhone at the phone sizes.
    func testPicturesOfTheLayouts() async throws {
        guard let scene = windowScene else { throw XCTSkip("no window scene") }
        let background = BackgroundLibrary.bundled.first { $0.id == BackgroundLibrary.everydayID } ?? BackgroundLibrary.bundled.first
        let defaults = UserDefaults(suiteName: "layout-\(UUID().uuidString)")!
        let progress = ChallengeProgress(defaults: defaults)
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let sizes = pad ? Self.sizes : Self.sizes.filter { $0.name.hasPrefix("phone") }
        for (name, size) in sizes {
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
