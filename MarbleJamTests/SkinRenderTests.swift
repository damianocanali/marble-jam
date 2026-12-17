import SceneKit
import XCTest
@testable import MarbleJam

/// The chosen marble really shows in the 3D room: a close-up render of the marble changes colour with its skin.
@MainActor
final class SkinRenderTests: XCTestCase {
    /// The average colour of the middle of a close-up of the 3D marble wearing `skin`. `bare`: without the glass and its shine.
    private func marbleColour(_ skin: Skin?, bare: Bool = false) -> (r: Double, g: Double, b: Double) {
        let room = Course3D()
        room.drivesView = false
        if let skin { room.setSkin(skin) }
        if bare { for name in ["marble.glass", "marble.shine"] { room.scene.rootNode.childNode(withName: name, recursively: true)?.isHidden = true } }
        let at = (x: 360.0, y: 400.0), size = CGSize(width: 64, height: 64)
        room.update(camY: at.y - 300, viewSize: CGSize(width: 390, height: 844), playing: false, marbleAt: at, marbleVisible: true, step: 1 / 60)
        if skin == nil { room.update(camY: at.y - 300, viewSize: CGSize(width: 390, height: 844), playing: false, marbleAt: (at.x, at.y + 2000),
                                     marbleVisible: true, step: 1 / 60) }  // no marble in the picture: just the wall
        let eye = SCNNode(); eye.camera = SCNCamera(); eye.camera!.fieldOfView = 20
        eye.camera!.zNear = 0.01; eye.camera!.zFar = 50                    // the default near limit (1) would cut the marble out
        let m = SceneMapping.scene(x: at.x, y: at.y)
        eye.position = SCNVector3(m.x, m.y, m.z + 0.9)                // the marble (radius 0.14) fills most of the frame
        room.scene.rootNode.addChildNode(eye)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = room.scene; renderer.pointOfView = eye
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .none)
        guard let cg = image.cgImage else { XCTFail("no render"); return (0, 0, 0) }
        var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
        let ctx = CGContext(data: &px, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        var sum = (r: 0.0, g: 0.0, b: 0.0), n = 0.0
        for y in 24..<40 { for x in 24..<40 { let i = (y * 64 + x) * 4; sum.r += Double(px[i]); sum.g += Double(px[i + 1]); sum.b += Double(px[i + 2]); n += 1 } }
        return (sum.r / n / 255, sum.g / n / 255, sum.b / n / 255)
    }

    func testTheSkinShowsOnTheThreeDMarble() {
        let classic = marbleColour(Skins.classic), basket = marbleColour(Skins.skin("basketball")), earth = marbleColour(Skins.skin("earth"))
        let wall = marbleColour(nil), bareBasket = marbleColour(Skins.skin("basketball"), bare: true)
        let report = "classic \(classic), basketball \(basket), earth \(earth), wall alone \(wall), basketball core without glass \(bareBasket)"
        func apart(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
            ((a.r - b.r) * (a.r - b.r) + (a.g - b.g) * (a.g - b.g) + (a.b - b.b) * (a.b - b.b)).squareRoot()
        }
        XCTAssertGreaterThan(apart(classic, wall), 0.03, "the picture shows the marble, not just the wall: \(report)")
        XCTAssertGreaterThan(apart(basket, classic), 0.08, "a paid skin looks different from Classic: \(report)")
        XCTAssertGreaterThan(apart(earth, basket), 0.08, "two paid skins look different from each other: \(report)")
        XCTAssertGreaterThan(basket.r, basket.b + 0.05, "the basketball is orange: \(report)")
    }
}
