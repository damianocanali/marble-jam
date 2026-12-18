import SceneKit
import SwiftUI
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

    /// What the player sees (and the video shows): the background picture with the room's render over it.
    private func composed(_ room: Course3D, _ render: UIImage, playing: Bool) -> UIImage {
        guard let cg = render.cgImage else { return render }
        let w = cg.width, h = cg.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        VideoExporter.compose(cg, back: room.backdropPicture(size: CGSize(width: w, height: h), playing: playing), mark: nil, in: ctx, width: w, height: h)
        return ctx.makeImage().map { UIImage(cgImage: $0) } ?? render
    }

    /// Average colour, opacity and luminance spread of a band of rows (0...1 from the top) of an image.
    private func band(_ image: UIImage, from top: Double, to bottom: Double) -> (r: Double, g: Double, b: Double, a: Double, spread: Double) {
        guard let cg = image.cgImage else { return (0, 0, 0, 0, 0) }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = (r: 0.0, g: 0.0, b: 0.0, a: 0.0), lum: [Double] = []
        for y in Int(Double(h) * top)..<Int(Double(h) * bottom) { for x in 0..<w {
            let i = (y * w + x) * 4, r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            sum.r += r; sum.g += g; sum.b += b; sum.a += Double(px[i + 3]) / 255; lum.append(0.3 * r + 0.59 * g + 0.11 * b)
        } }
        let n = Double(max(1, lum.count)), mean = lum.reduce(0, +) / n
        let spread = (lum.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / n).squareRoot()
        return (sum.r / n, sum.g / n, sum.b / n, sum.a / n, spread)
    }

    func testPicturesOfTheRoom() {
        let basket = Skins.skin("basketball")
        // building: the marble waits at the hopper (the game passes marbleVisible: false then)
        let build = room(skin: basket)
        build.update(camY: 0, viewSize: view, playing: false, marbleAt: (course.dropX, course.dropY), marbleVisible: false, step: 1 / 60)
        let full = render(build, size: view)
        let empty = band(full, from: 0.8, to: 1)
        XCTAssertLessThan(empty.a, 0.1, "with a background, the room is see-through where there's no course, so the Backdrop shows: \(empty)")
        let seen = composed(build, full, playing: false)
        log("build", seen)
        XCTAssertGreaterThan(band(seen, from: 0.8, to: 1).spread, 0.02, "the background picture shows while building, not a flat colour")
        let k = view.width / Rules.width
        let big = render(build, size: CGSize(width: view.width * 3, height: view.height * 3))
        let close = crop(big, centre: CGPoint(x: course.dropX * k * 3, y: course.dropY * k * 3), side: 150)
        log("marble", close, quality: 0.85)
        let core = band(crop(close, centre: CGPoint(x: 75, y: 75), side: 14), from: 0, to: 1)
        XCTAssertGreaterThan(core.r, core.b + 0.2, "the waiting basketball reads clearly orange: \(core)")

        // the show camera, as the video draws it
        let show = room(skin: basket)
        show.rebuild(course, beats: [], playing: true, cup: nil)
        show.startShow(at: (course.dropX, course.dropY))
        let run = Engine.simulate(course, fine: true), p = run.position(at: min(1.2, run.duration))
        let size = CGSize(width: 360, height: 640)
        for f in 0..<3 { show.update(camY: p.y - 500, viewSize: size, playing: true, marbleAt: p, marbleVisible: true, step: 1 / 60); _ = f }
        let frame = composed(show, render(show, size: size, at: 1), playing: true)
        log("show", frame)
        let sky = band(frame, from: 0, to: 0.2), whole = band(frame, from: 0, to: 1)
        XCTAssertGreaterThan(0.3 * sky.r + 0.59 * sky.g + 0.11 * sky.b, 0.06, "the background stays behind the show camera (and the video), not black: \(sky)")
        XCTAssertGreaterThan(whole.spread, 0.03, "the frame shows the background picture, not a flat colour: \(whole)")
    }

    /// The live game screen: the 3D room's view over a vivid colour standing in for the 2D Backdrop. Where there's no
    /// course the colour must show through (a non-see-through view would hide every background); the pieces still draw.
    func testTheGameScreenShowsTheBackgroundThroughTheRoom() async throws {
        guard let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("no window scene")
        }
        let room = self.room(skin: Skins.classic)
        room.drivesView = true
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: ZStack {
            Color(red: 1, green: 0, blue: 1)
            Course3DView(room: room)
        }.ignoresSafeArea())
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let size = window.bounds.size
        for _ in 0..<30 {
            room.update(camY: 0, viewSize: size, playing: false, marbleAt: (course.dropX, course.dropY), marbleVisible: false)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let shot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        log("screen", shot)
        let bottom = band(shot, from: 0.88, to: 1)
        XCTAssertTrue(bottom.r > 0.7 && bottom.g < 0.25 && bottom.b > 0.7, "the backdrop shows through the 3D room: \(bottom)")
        guard let cg = shot.cgImage else { return XCTFail("no picture") }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var pieces = 0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 1] > 110 { pieces += 1 }   // green is near 0 in the magenta
        XCTAssertGreaterThan(Double(pieces) / Double(w * h), 0.002, "the room's pieces are drawn on the game screen")
    }

    /// One of every part (bars, bumpers, a ramp, the hopper, a goal) through the game camera, for looking at from CI.
    func testPicturesOfTheParts() {
        var c = Course(); c.dropX = 160; c.dropY = 80
        c.pads = [Pad(kind: .bar, x: 200, y: 260, angle: 0.25, note: 4), Pad(kind: .bumper, x: 520, y: 230, note: 1),
                  Pad(kind: .bumper, x: 380, y: 420, note: 6), Pad(kind: .ramp, x: 360, y: 640, angle: -0.1, note: 9, length: 420, bend: 0.4),
                  Pad(kind: .bar, x: 560, y: 470, angle: -0.4, note: 11)]
        let room = Course3D(); room.drivesView = false
        room.setSkin(Skins.skin("basketball"))
        room.rebuild(c, beats: [], playing: false, cup: (x: 180, y: 520))
        room.update(camY: 0, viewSize: view, playing: false, marbleAt: (c.dropX, c.dropY), marbleVisible: false, step: 1 / 60)
        let shot = render(room, size: CGSize(width: view.width * 2, height: view.height * 2))
        log("parts", crop(shot, centre: CGPoint(x: 390, y: 420), side: 780), quality: 0.8)
    }

    /// Every skin has its rendered marble and light in the app, and goes on the 3D and the 2D marble.
    func testEverySkinHasItsRenderedMarble() {
        let r = Course3D(); r.drivesView = false
        let node = PadArt.marble()
        for skin in Skins.all {
            XCTAssertNotNil(MarbleArt.body(skin.id), "marble-\(skin.id).png is bundled")
            XCTAssertNotNil(MarbleArt.gloss(skin.id), "\(skin.id) has a gloss in manifest.json")
            r.setSkin(skin); node.skin = skin
            let picture = Skins.image(skin, size: 64)
            XCTAssertEqual(picture.size.width, 64)
        }
        XCTAssertEqual(Set(MarbleArt.glossKinds.keys), Set(Skins.all.map(\.id)), "the manifest lists exactly the skins")
    }
}
