import CoreImage
import ModelIO
import QuartzCore
import SceneKit
import SceneKit.ModelIO
import SwiftUI

/// The numbers that set the room's look, in one place so they are easy to tune on a device.
enum RoomLook {
    static let wall = UIColor(red: 0.6, green: 0.565, blue: 0.545, alpha: 1)       // warm light-grey plaster
    static let wallZ = -0.32                                                          // scene units behind the marble's plane: pieces stand 3 to 20 points off it on pegs
    static let keyLight = UIColor(red: 1, green: 0.95, blue: 0.88, alpha: 1), keyIntensity: CGFloat = 1150
    static let keyDirection = SCNVector3(0.45, 0.6, 1)                                // towards the light: high, right and in front, so shadows fall down-left
    static let ambient = UIColor(red: 0.62, green: 0.56, blue: 0.54, alpha: 1), ambientIntensity: CGFloat = 260
    static let pegDepth = 0.24                                                        // how thick the pieces are, front to back (scene units)
    /// Background blur (aimed at the marble), motion blur and grain while the show camera runs. Off: cheaper on old phones.
    static let cinematic = false
    static let fStop: CGFloat = 0.08                                                  // small, because the room is in metres: blurs the far wall a little
}

/// The 3D room behind the 2D layer: a light plaster wall, a soft key light with shadows, painted pieces standing off the wall on
/// pegs, wire rails and a glass marble. The 2D `RunScene` on top keeps drawing labels and guides and handles touches; it drives
/// this scene every frame. While a song plays, the camera swings from straight on to a close show camera following the marble.
final class Course3D {
    let scene = SCNScene()
    let view: SCNView

    private let camera = SCNNode(), light = SCNNode(), wall = SCNNode(), pieces = SCNNode()
    private var backdrop: (image: UIImage, tint: Double)?
    /// The plaster wall is showing (no background chosen): guides are drawn in dark ink on it.
    private(set) var showsPlaster = true
    private let marble = SCNNode(), marbleFace = SCNNode(), marbleBody = SCNNode(), marbleGloss = SCNNode()
    /// While a song plays the background gets darker and softly blurred, so the run stands out (the game and the video).
    static let playDarkening = 0.25
    static let playBlur = 6.0                                    // points, on a phone-wide view (scaled for the video)
    private var pieceNodes: [SCNNode] = []
    private var pads: [Pad] = []
    private var playBlend = 0.0                                   // 0 = straight-on building camera, 1 = show camera
    private var follow = (x: Rules.width / 2, y: 0.0)             // where the show camera looks (engine points), eased after the marble
    private var effectsOn = false
    private var lastFrame: CFTimeInterval?
    var reduceMotion = false
    /// Off for a room rendered off screen (video export): its view is never shown, and it isn't touched off the main thread.
    var drivesView = true
    /// The camera, for rendering this room off screen.
    var pointOfView: SCNNode { camera }

    init() {
        view = SCNView(frame: .zero)
        view.scene = scene
        view.backgroundColor = RoomLook.wall
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true                                     // keep rendering: the 2D layer moves things every frame
        view.isUserInteractionEnabled = false                     // touches go to the 2D layer on top
        buildRoom()
    }

    // MARK: room

    private func buildRoom() {
        let root = scene.rootNode
        scene.lightingEnvironment.contents = Self.environment()  // the room the paint, metal and glass reflect
        scene.lightingEnvironment.intensity = 1

        let cam = SCNCamera()
        cam.fieldOfView = SceneMapping.fieldOfView
        cam.zNear = 0.05; cam.zFar = 400
        cam.wantsHDR = true
        cam.bloomIntensity = 0.45; cam.bloomThreshold = 1.2; cam.bloomBlurRadius = 8      // only hit glows bloom, not the light wall
        cam.vignettingIntensity = 0.45; cam.vignettingPower = 1.1
        cam.saturation = 0.94; cam.contrast = 0.06                                         // slightly soft and warm, like a photo
        camera.camera = cam
        root.addChildNode(camera)
        view.pointOfView = camera

        let plane = SCNPlane(width: 16, height: 34)                   // well past the view's edges, the show camera included
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents = Self.plaster()
        m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(8, 17, 1)   // one tile every 2 units; the wall moves in whole tiles (see update)
        m.roughness.contents = 0.92; m.metalness.contents = 0
        plane.materials = [m]
        wall.geometry = plane
        wall.castsShadow = false
        root.addChildNode(wall)

        let key = SCNLight(); key.type = .directional
        key.color = RoomLook.keyLight; key.intensity = RoomLook.keyIntensity
        key.castsShadow = true; key.shadowMode = .forward; key.shadowSampleCount = 16; key.shadowRadius = 4
        key.shadowColor = UIColor(red: 0.12, green: 0.08, blue: 0.08, alpha: 0.55); key.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.orthographicScale = 8; key.zNear = 1; key.zFar = 40
        light.light = key
        root.addChildNode(light)

        let fill = SCNNode(); fill.light = SCNLight(); fill.light!.type = .ambient
        fill.light!.color = RoomLook.ambient; fill.light!.intensity = RoomLook.ambientIntensity
        root.addChildNode(fill)

        root.addChildNode(pieces)

        // The marble is its rendered picture (MarbleArt), exactly what the Store shows, on a card that always faces the
        // camera: the body turns as it rolls, the light on top stays put. An unseen ball of the same size casts its shadow.
        let R = CGFloat(Rules.radius / SceneMapping.unit)               // the same size as the engine's marble, so it touches what it hits
        marbleFace.constraints = [SCNBillboardConstraint()]
        for (node, order) in [(marbleBody, 20), (marbleGloss, 21)] {
            let card = SCNPlane(width: 2 * R, height: 2 * R), m = SCNMaterial()
            m.lightingModel = .constant; m.writesToDepthBuffer = false; m.isDoubleSided = false
            m.diffuse.mipFilter = .linear; m.diffuse.minificationFilter = .linear
            m.diffuse.intensity = 1.15                                    // the camera's film look darkens it ~15%: match the Store
            card.materials = [m]
            node.geometry = card; node.renderingOrder = order; node.castsShadow = false
            node.position = SCNVector3(0, 0, Float(R * 0.65) + Float(order - 20) * 0.0005)  // toward the camera: what's behind the ball stays behind it
            marbleFace.addChildNode(node)
        }
        marbleBody.name = "marble.body"; marbleGloss.name = "marble.gloss"
        let caster = SCNSphere(radius: R); caster.segmentCount = 24
        let cm = SCNMaterial(); cm.colorBufferWriteMask = []; cm.writesToDepthBuffer = false; caster.materials = [cm]
        let shadow = SCNNode(geometry: caster); shadow.castsShadow = true; shadow.name = "marble.shadow"
        marble.addChildNode(marbleFace); marble.addChildNode(shadow)
        setSkin(Skins.classic)
        root.addChildNode(marble)
    }

    /// The room as the shiny things see it: a bright ceiling with a soft window, light walls, a darker floor.
    private static func environment() -> UIImage {
        let size = CGSize(width: 512, height: 256)
        return UIGraphicsImageRenderer(size: size).image { r in
            let c = r.cgContext
            let colors = [UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1).cgColor, UIColor(red: 0.66, green: 0.61, blue: 0.58, alpha: 1).cgColor,
                          UIColor(red: 0.24, green: 0.21, blue: 0.2, alpha: 1).cgColor]
            let g = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.5, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            c.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)                                    // the window: the long highlight on glass and paint
            c.fill(CGRect(x: size.width * 0.58, y: size.height * 0.16, width: size.width * 0.14, height: size.height * 0.2))
        }
    }

    /// One tile of plaster: the wall colour with fine light and dark specks and a few soft blotches. Tiles seamlessly.
    private static func plaster() -> UIImage {
        let n: CGFloat = 256
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: format).image { r in
            let c = r.cgContext
            c.setFillColor(RoomLook.wall.cgColor); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            func dot(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ color: UIColor) {
                c.setFillColor(color.cgColor)
                for dx in [-n, 0, n] { for dy in [-n, 0, n] { c.fillEllipse(in: CGRect(x: x + dx - s, y: y + dy - s, width: 2 * s, height: 2 * s)) } }
            }
            for _ in 0..<40 {
                dot(.random(in: 0..<n), .random(in: 0..<n), .random(in: 18...60), UIColor(white: Bool.random() ? 1 : 0, alpha: 0.018))
            }
            for _ in 0..<2600 {
                dot(.random(in: 0..<n), .random(in: 0..<n), .random(in: 0.5...1.8), UIColor(white: Bool.random() ? 1 : 0, alpha: .random(in: 0.025...0.07)))
            }
        }
    }

    // MARK: marble

    /// Puts on the skin's rendered marble (the Store's picture); without art, its drawing.
    func setSkin(_ s: Skin) {
        let body = MarbleArt.body(s.id), gloss = MarbleArt.gloss(s.id)
        marbleBody.geometry?.firstMaterial?.diffuse.contents = body ?? Skins.image(s, size: 192)
        marbleGloss.geometry?.firstMaterial?.diffuse.contents = body == nil ? nil : gloss
        marbleGloss.isHidden = body == nil || gloss == nil
    }

    // MARK: wall

    /// With a background chosen, the room is see-through except for the course and the shadows on the wall: the game's 2D
    /// `Backdrop` shows behind it (fixed to the screen, so it stays put while the show camera moves), and the video paints
    /// the same picture under every frame (`backdropPicture`). Drawing it inside SceneKit didn't work: the scene's
    /// background didn't follow the tilted show camera, and off-screen renders left it transparent, so videos came out black.
    /// None: the plaster wall.
    func setWall(_ image: UIImage?, tint: Double) {
        let m = wall.geometry!.firstMaterial!
        if let image, image.size.width > 0, image.size.height > 0 {
            backdrop = (image, tint)
            m.lightingModel = .shadowOnly
            view.backgroundColor = .clear; view.isOpaque = false
            showsPlaster = false
        } else {
            backdrop = nil
            m.lightingModel = .physicallyBased
            view.backgroundColor = RoomLook.wall; view.isOpaque = true
            showsPlaster = true
        }
        scene.background.contents = nil
    }

    /// The background as it sits behind the room, at `size` pixels: filling it like the 2D `Backdrop` (aspect fill) and
    /// darkened the same way, a little more while playing. Nil with the plaster wall.
    func backdropPicture(size: CGSize, playing: Bool) -> CGImage? {
        guard let b = backdrop else { return nil }
        let extra = playing ? Self.playDarkening : 0
        guard let pic = Self.backdropImage(b.image, size: size, tint: 1 - (1 - b.tint) * (1 - extra)).cgImage else { return nil }
        guard playing else { return pic }
        let all = CGRect(origin: .zero, size: size), sigma = Self.playBlur * Double(size.width) / 390
        let soft = CIImage(cgImage: pic).clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: all)
        return CIContext().createCGImage(soft, from: all) ?? pic
    }

    private static func backdropImage(_ image: UIImage, size: CGSize, tint: Double) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            let s = max(size.width / image.size.width, size.height / image.size.height)
            let w = image.size.width * s, ih = image.size.height * s
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - ih) / 2, width: w, height: ih))
            UIColor(white: 0, alpha: CGFloat(tint)).setFill()
            r.fill(CGRect(origin: .zero, size: size), blendMode: .normal)   // plain fill(_:) copies: it wiped the picture to black
        }
    }

    // MARK: pieces

    func rebuild(_ c: Course, beats: [Engine.BeatState], playing: Bool, cup: (x: Double, y: Double)?) {
        pieces.childNodes.forEach { $0.removeFromParentNode() }
        pads = c.pads
        pieceNodes = c.pads.enumerated().map { i, p in
            let n = Self.node(for: p)
            let beat = i < beats.count ? beats[i] : .unused
            if !playing, let mat = n.geometry?.firstMaterial {
                switch beat {
                case .on: mat.emission.contents = PadArt.beatGold; mat.emission.intensity = 0.32     // a warm hint; hits light up fully
                case .near: mat.emission.contents = PadArt.beatGold; mat.emission.intensity = 0.14
                case .off, .unused: break
                }
            }
            pieces.addChildNode(n)
            return n
        }
        pieces.addChildNode(Self.hopper(x: c.dropX, y: c.dropY))
        if let cup { pieces.addChildNode(Self.cup(x: cup.x, y: cup.y)) }
    }

    /// Lacquered wood in the note's colour, a faint grain under a glossy clear coat (bars and knobs), or enamel-painted
    /// steel (ramp rails). Each piece gets its own, so it can glow on its own. `grainScale`: how many grain tiles along u.
    private static func paint(_ tint: UIColor, enamel: Bool = false, grainScale: Double = 1) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let colour = UIColor(hue: h, saturation: s * 0.95, brightness: 0.86, alpha: 1)
        if enamel {
            m.diffuse.contents = colour
            m.metalness.contents = 0.35; m.roughness.contents = 0.22
            m.clearCoat.contents = 0.8; m.clearCoatRoughness.contents = 0.05
        } else {
            m.diffuse.contents = Parts.grain(colour) ?? colour
            m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(grainScale), 1, 1)
            m.metalness.contents = 0; m.roughness.contents = 0.4
            m.clearCoat.contents = 1.0; m.clearCoatRoughness.contents = 0.06
        }
        m.emission.contents = tint; m.emission.intensity = 0
        return m
    }

    static let brass: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.name = "brass"
        m.diffuse.contents = UIColor(red: 0.85, green: 0.64, blue: 0.25, alpha: 1); m.metalness.contents = 1; m.roughness.contents = 0.26
        return m
    }()

    static let steel: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.name = "steel"
        m.diffuse.contents = UIColor(red: 0.6, green: 0.63, blue: 0.65, alpha: 1); m.metalness.contents = 1; m.roughness.contents = 0.3
        return m
    }()

    static let goalGlow: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.name = "goal-glow"
        m.diffuse.contents = PadArt.beatGold; m.emission.contents = PadArt.beatGold; m.emission.intensity = 1.3
        return m
    }()

    static let goalHalo: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .constant; m.name = "goal-halo"
        m.diffuse.contents = PadArt.beatGold; m.transparency = 0.18; m.writesToDepthBuffer = false
        return m
    }()

    static let darkMetal: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.16, green: 0.15, blue: 0.15, alpha: 1); m.metalness.contents = 0.85; m.roughness.contents = 0.32
        return m
    }()

    static let rubber: SCNMaterial = {
        let m = SCNMaterial(); m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(white: 0.07, alpha: 1); m.metalness.contents = 0; m.roughness.contents = 0.75
        return m
    }()

    /// A steel peg from `z` (scene units, on the piece's back) to the wall, at the piece-local point (x, y): a brass collar
    /// where it meets the piece and a brass plate with two screws on the wall (Parts/rosette).
    private static func peg(x: Float = 0, y: Float = 0, from z: Double, radius: CGFloat = 0.022) -> SCNNode {
        let length = max(0.01, z - RoomLook.wallZ)
        let rod = SCNCylinder(radius: radius, height: CGFloat(length)); rod.radialSegmentCount = 16
        rod.materials = [steel]
        let holder = SCNNode()
        let n = SCNNode(geometry: rod)
        n.eulerAngles.x = .pi / 2                                     // the cylinder's axis along z, into the wall
        n.position = SCNVector3(x, y, Float(z - length / 2))
        holder.addChildNode(n)
        let collar = SCNCylinder(radius: radius * 1.6, height: 0.02); collar.radialSegmentCount = 24; collar.materials = [brass]
        let c = SCNNode(geometry: collar); c.eulerAngles.x = .pi / 2; c.position = SCNVector3(x, y, Float(z - 0.01))
        holder.addChildNode(c)
        if let plate = Parts.model("rosette") { plate.position = SCNVector3(x, y, 0); holder.addChildNode(plate) }   // already at the wall
        return holder
    }

    /// A domed brass screw head with a slot on a front face (piece-local x, y; z is the face). `size`: its radius.
    private static func screw(x: Float, y: Float = 0, z: Double, size: Float = 0.018) -> SCNNode {
        let n = Parts.model("screw") ?? {
            let head = SCNCylinder(radius: CGFloat(size), height: 0.01); head.materials = [brass]
            let h = SCNNode(geometry: head); h.eulerAngles.x = .pi / 2; return h
        }()
        let k = size / 0.018; n.scale = SCNVector3(k, k, k)
        n.position = SCNVector3(x, y, Float(z))
        return n
    }

    /// A round solid turned on a lathe round z: `profile` points (radius, z) with their outward normals (nr, nz), from
    /// the back to the front; repeat a point with a new normal for a hard edge. u goes round, v along the profile; with
    /// `planar`, the texture is laid flat on the face instead (u, v from x, y times `planar`), so wood grain runs straight
    /// across it rather than round in wobbly rings.
    static func revolve(_ profile: [(r: Float, z: Float, nr: Float, nz: Float)], segments: Int = 64, planar: Float? = nil) -> SCNGeometry {
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [Int32] = []
        let rows = Int32(segments + 1)
        for (j, p) in profile.enumerated() {
            for i in 0...segments {
                let a = Float(i) / Float(segments) * 2 * .pi, c = cos(a), s = sin(a)
                verts.append(SCNVector3(p.r * c, p.r * s, p.z)); norms.append(SCNVector3(p.nr * c, p.nr * s, p.nz))
                if let k = planar {                                       // the grain picture is 4:1, its lines along u
                    uvs.append(CGPoint(x: Double(p.r * c * k + 0.5), y: Double(p.r * s * k * 4 + 0.5)))
                } else {
                    uvs.append(CGPoint(x: Double(i) / Double(segments), y: Double(j) / Double(max(1, profile.count - 1))))
                }
            }
        }
        for j in 0..<Int32(profile.count - 1) {
            for i in 0..<Int32(segments) {
                let a = j * rows + i, b = a + 1, c = a + rows, d = c + 1
                idx += [a, b, c, b, d, c]                             // counter-clockwise seen from outside
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms), SCNGeometrySource(textureCoordinates: uvs)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    static func node(for p: Pad) -> SCNNode {
        let tint = PadArt.color(p), depth = RoomLook.pegDepth, t = Rules.thickness / SceneMapping.unit
        let node = SCNNode()
        switch p.kind {
        case .bar:                                                     // a lacquered block on one peg, two brass screws on its face
            let L = Notes.barLength(p.note) / SceneMapping.unit
            let box = SCNBox(width: CGFloat(L), height: CGFloat(t), length: CGFloat(depth), chamferRadius: CGFloat(t * 0.26))
            box.chamferSegmentCount = 6
            box.materials = [paint(tint, grainScale: L / 1.2)]
            node.geometry = box
            node.addChildNode(peg(from: -depth / 2))
            for sx in [-0.3, 0.3] { node.addChildNode(screw(x: Float(L * sx), z: depth / 2 + 0.001)) }
            node.eulerAngles.z = Float(-p.angle)                       // engine angles turn clockwise on screen (y down)
        case .bumper:                                                  // a lacquered knob with a domed face, a rubber tyre and a brass cap
            let r = Float(Notes.bumperRadius(p.note) / SceneMapping.unit), tyre: Float = 0.03, d = Float(depth)
            let k = r - tyre * 0.6, front = d / 2 - 0.03, dome: Float = 0.05
            var profile: [(r: Float, z: Float, nr: Float, nz: Float)] = [(0, -d / 2, 0, -1), (k, -d / 2, 0, -1), (k, -d / 2, 1, 0), (k, front, 1, 0)]
            for i in 0...12 {                                          // the dome: a quarter ellipse to the middle of the face
                let a = Float(i) / 12 * .pi / 2, nr = cos(a) / k, nz = sin(a) / dome, l = (nr * nr + nz * nz).squareRoot()
                profile.append((k * cos(a), front + dome * sin(a), nr / l, nz / l))
            }
            let knob = Self.revolve(profile, segments: 72, planar: 0.18)    // about four grain lines across a big knob, fewer on a small one
            knob.materials = [paint(tint)]
            node.geometry = knob
            let ring = SCNTorus(ringRadius: CGFloat(r - tyre), pipeRadius: CGFloat(tyre)); ring.ringSegmentCount = 72; ring.pipeSegmentCount = 14
            ring.materials = [rubber]
            let tyreNode = SCNNode(geometry: ring); tyreNode.eulerAngles.x = .pi / 2; tyreNode.position.z = 0.01   // round the rim, facing the camera
            node.addChildNode(tyreNode)
            node.addChildNode(peg(from: -depth / 2, radius: 0.03))
            node.addChildNode(screw(x: 0, z: Double(front + dome) - 0.004, size: 0.035))
        case .ramp:
            let track = rails(for: p, tint: tint)
            node.geometry = track.rails
            track.parts.forEach { node.addChildNode($0) }
        }
        node.position = SceneMapping.scene(x: p.x, y: p.y)
        node.castsShadow = true
        return node
    }

    /// A ramp as a wire track: two painted rails the marble rolls on, a dark spine under them, ball ends and pegs to the wall.
    /// The rails sit where the engine's marble touches the curve: its centre rides `radius + thickness / 2` above the centre line.
    private static func rails(for p: Pad, tint: UIColor) -> (rails: SCNGeometry, parts: [SCNNode]) {
        let pts = p.rampPoints(segments: 32), up = (x: sin(p.angle), y: -cos(p.angle))   // the ramp's top side (engine y is down)
        let railR = 3.2, spread = 8.0                                                    // engine points: rail radius, rail distance from the middle
        let lift = Rules.radius + Rules.thickness / 2 - ((Rules.radius + railR) * (Rules.radius + railR) - spread * spread).squareRoot()
        let origin = SceneMapping.scene(x: p.x, y: p.y)
        func line(_ off: Double, z: Double) -> [SCNVector3] {
            pts.indices.map { i -> SCNVector3 in
                let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
                var nx = -(b.y - a.y), ny = b.x - a.x
                let l = max(1e-9, (nx * nx + ny * ny).squareRoot()); nx /= l; ny /= l
                if nx * up.x + ny * up.y < 0 { nx = -nx; ny = -ny }                         // always the top side
                let v = SceneMapping.scene(x: pts[i].x + nx * off, y: pts[i].y + ny * off)
                return SCNVector3(v.x - origin.x, v.y - origin.y, Float(z))
            }
        }
        let u = SceneMapping.unit, front = line(lift, z: spread / u), back = line(lift, z: -spread / u), spine = line(-3, z: 0)
        let mat = paint(tint, enamel: true)
        let geo = tube([front, back], radius: Float(railR / u)); geo.materials = [mat]     // the same material glows on a hit
        var parts: [SCNNode] = []
        for end in [front.first!, front.last!, back.first!, back.last!] {                   // ball ends, painted like the rails
            let ball = SCNSphere(radius: CGFloat(railR / u * 1.5)); ball.segmentCount = 16; ball.materials = [mat]
            let b = SCNNode(geometry: ball); b.position = end
            parts.append(b)
        }
        let spineGeo = tube([spine], radius: Float(2.2 / u)); spineGeo.materials = [darkMetal]
        parts.append(SCNNode(geometry: spineGeo))
        for k in [pts.count / 6, pts.count / 2, pts.count - 1 - pts.count / 6] {          // three brackets holding the wires, each on a peg
            let s = spine[k], f = front[k], dx = f.x - s.x, dy = f.y - s.y
            let plate = SCNBox(width: 0.012, height: CGFloat((dx * dx + dy * dy).squareRoot()), length: CGFloat(2 * spread / u), chamferRadius: 0.003)
            plate.materials = [darkMetal]
            let bracket = SCNNode(geometry: plate)
            bracket.position = SCNVector3(s.x + dx / 2, s.y + dy / 2, 0); bracket.eulerAngles.z = atan2(dy, dx) - .pi / 2
            parts.append(bracket)
            parts.append(peg(x: s.x, y: s.y, from: 0, radius: 0.022))
        }
        return (geo, parts)
    }

    /// Round tubes along curves (scene units, each curve in a plane of constant z), as one geometry.
    static func tube(_ curves: [[SCNVector3]], radius: Float, sides: Int = 10) -> SCNGeometry {
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], idx: [Int32] = []
        for pts in curves where pts.count > 1 {
            let start = Int32(verts.count), S = Int32(sides)
            for i in pts.indices {
                let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
                var tx = b.x - a.x, ty = b.y - a.y
                let l = max(1e-6, (tx * tx + ty * ty).squareRoot()); tx /= l; ty /= l
                for k in 0..<sides {                                  // a ring round the tangent: across the curve and along z
                    let th = Float(k) / Float(sides) * 2 * .pi, c = cos(th), s = sin(th)
                    let n = SCNVector3(-ty * c, tx * c, s)
                    norms.append(n)
                    verts.append(SCNVector3(pts[i].x + n.x * radius, pts[i].y + n.y * radius, pts[i].z + n.z * radius))
                }
            }
            for i in 0..<Int32(pts.count - 1) {
                for k in 0..<S {
                    let a = start + i * S + k, b = start + i * S + (k + 1) % S, c = a + S, d = b + S
                    idx += [a, b, c, b, d, c]                         // counter-clockwise seen from outside
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    /// The spun brass funnel on its arm from the wall (Parts/hopper).
    private static func hopper(x: Double, y: Double) -> SCNNode {
        let n = Parts.model("hopper") ?? {
            let cone = SCNCone(topRadius: 0.26, bottomRadius: 0.09, height: 0.22); cone.radialSegmentCount = 40; cone.materials = [brass]
            return SCNNode(geometry: cone)
        }()
        n.position = SceneMapping.scene(x: x, y: y - 33)
        n.enumerateHierarchy { c, _ in c.castsShadow = false }        // once the camera (and light) follow the marble down, its shadow was thrown huge across the wall
        return n
    }

    /// A challenge's target: a brass bezel round a glowing gold ring (Parts/goal), gently pulsing.
    private static func cup(x: Double, y: Double) -> SCNNode {
        let n = Parts.model("goal") ?? {
            let ring = SCNTorus(ringRadius: CGFloat(Challenge.cupRadius / SceneMapping.unit), pipeRadius: 0.025); ring.materials = [goalGlow]
            let t = SCNNode(geometry: ring); t.eulerAngles.x = .pi / 2; return t
        }()
        let k = Float(Challenge.cupRadius / SceneMapping.unit / 0.34)   // the model is 0.34 across the ring's middle
        n.scale = SCNVector3(k, k, 1)
        n.position = SceneMapping.scene(x: x, y: y)
        n.runAction(.repeatForever(.sequence([.scale(to: CGFloat(k) * 1.08, duration: 0.7), .scale(to: CGFloat(k), duration: 0.7)])))
        return n
    }

    // MARK: every frame (called by the 2D layer)

    /// `spin`: the engine's turn of the marble (clockwise on screen, radians), so it rolls on what it touches.
    /// `step`: seconds since the last frame, for rendering frame by frame (video export); nil: measured on the clock.
    func update(camY: Double, viewSize: CGSize, playing: Bool, marbleAt p: (x: Double, y: Double), spin: Double = 0, marbleVisible: Bool,
                step: Double? = nil) {
        let dt: Double
        if let step { dt = step } else { let now = CACurrentMediaTime(); dt = min(0.1, max(0, now - (lastFrame ?? now))); lastFrame = now }
        /// Easing by time, not by frame: the same feel at 60 and at 120 frames a second. `k` is the share of the way per 1/60 s.
        func ease(_ k: Double) -> Double { 1 - pow(1 - k, dt * 60) }
        let fps = playing ? 120 : 60                                  // smooth while the song plays (ProMotion screens), thrifty while building
        if drivesView, view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond = fps }
        let goal = playing && !reduceMotion ? 1.0 : 0.0
        playBlend += (goal - playBlend) * ease(0.04)                  // about 1.2 s to swing in or out, gently

        if playing {                                                  // the show camera drifts after the marble: calm, never jumping at bounces
            let goalX = Rules.width / 2 + (p.x - Rules.width / 2) * 0.5      // leans toward the marble, stays mostly on the course
            follow.x += (goalX - follow.x) * ease(0.04); follow.y += (p.y + 60 - follow.y) * ease(0.07)
            let viewHeight = SceneMapping.showWidth * Double(viewSize.height) / max(1, Double(viewSize.width)), keep = viewHeight * 0.28
            follow.y = min(p.y + keep, max(p.y - keep, follow.y))     // a fast fall still stays well inside the view
        } else {
            if playBlend < 0.02 { follow = (p.x, p.y + 40) }          // waits at the hopper, once the camera is back
        }

        let build = SceneMapping.buildCamera(camY: camY, viewSize: viewSize)
        let pose = SceneMapping.blend(build, SceneMapping.showCamera(target: follow, viewSize: viewSize), playBlend)
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        camera.position = pose.position; camera.eulerAngles = pose.angles
        camera.camera!.fieldOfView = pose.fov
        let lookY = build.position.y, show = SceneMapping.scene(x: follow.x, y: follow.y)
        let k = Float(playBlend), target = SCNVector3(show.x * k, lookY + (show.y - lookY) * k, 0)
        let d = RoomLook.keyDirection, dl = (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot() / 15
        light.position = SCNVector3(target.x + d.x / dl, target.y + d.y / dl, target.z + d.z / dl)
        light.look(at: target)
        light.light!.orthographicScale = CGFloat(8.5 - 4 * playBlend)  // the shadow map covers what the camera sees, sharper up close
        wall.position = SCNVector3(0, (lookY / 2).rounded() * 2, Float(RoomLook.wallZ))   // centred on the view, moved in whole plaster tiles
        marble.position = SceneMapping.scene(x: p.x, y: p.y)
        marble.opacity = 1                                            // the skin shows in full, waiting or rolling (0.6 made it a faint ghost)
        marbleBody.eulerAngles.z = Float(-spin)                       // the card's z points at the camera: clockwise is negative
        setEffects(RoomLook.cinematic && playBlend > 0.5, eye: pose.position, target: show)
        SCNTransaction.commit()
    }

    /// Show-camera extras: the wall ahead blurs a little (focused on the marble), motion blur and a touch of grain.
    private func setEffects(_ on: Bool, eye: SCNVector3, target: SCNVector3) {
        let cam = camera.camera!
        if on {
            let dx = eye.x - target.x, dy = eye.y - target.y, dz = eye.z - target.z
            cam.focusDistance = CGFloat((dx * dx + dy * dy + dz * dz).squareRoot())
        }
        guard on != effectsOn else { return }
        effectsOn = on
        cam.wantsDepthOfField = on; cam.fStop = RoomLook.fStop
        cam.motionBlurIntensity = on ? 0.3 : 0
        cam.grainIntensity = on ? 0.05 : 0
    }

    /// Starts straight in the show camera looking at `p` (the hopper): a video opens on the run, not on the building view.
    func startShow(at p: (x: Double, y: Double)) {
        playBlend = 1
        follow = (Rules.width / 2 + (p.x - Rules.width / 2) * 0.5, p.y + 60)
    }

    /// A hit: the piece glows brightly for a moment, gives a springy squash, and sparks fly.
    func flash(pad i: Int, at h: Hit) {
        guard pieceNodes.indices.contains(i), let mat = pieceNodes[i].geometry?.firstMaterial else { return }
        let base = mat.emission.intensity
        pieceNodes[i].runAction(.customAction(duration: 0.45) { _, t in
            mat.emission.intensity = base + (3.2 - base) * max(0, 1 - t / 0.45)
        })
        if !reduceMotion, pads.indices.contains(i), pads[i].kind != .ramp {   // ramps stay put: they're long, a squash would shift their ends
            let bar = pads[i].kind == .bar, node = pieceNodes[i]
            node.removeAction(forKey: "squash"); node.scale = SCNVector3(1, 1, 1)
            let d = 0.34
            node.runAction(.sequence([.customAction(duration: d) { n, t in
                let u = Float(t) / Float(d), k = 0.13 * exp(-5 * u) * cos(17 * u)    // a quick damped spring
                // bars squash across their thickness and stretch along; bumpers (turned to face the camera) swell round
                n.scale = bar ? SCNVector3(1 + k * 0.4, 1 - k, 1) : SCNVector3(1 + k, 1 + k, 1)
            }, .run { $0.scale = SCNVector3(1, 1, 1) }]), forKey: "squash")
        }
        let sparks = SCNParticleSystem()
        sparks.birthRate = 900; sparks.emissionDuration = 0.02; sparks.loops = false
        sparks.particleLifeSpan = 0.35; sparks.particleVelocity = 0.9; sparks.particleVelocityVariation = 0.5; sparks.spreadingAngle = 180
        sparks.particleSize = 0.006; sparks.particleColor = pads.indices.contains(i) ? PadArt.color(pads[i]) : PadArt.beatGold
        sparks.acceleration = SCNVector3(0, -4, 0); sparks.blendMode = .additive; sparks.isLightingEnabled = false
        let at = SceneMapping.scene(x: h.x, y: h.y, z: 0.1)
        scene.addParticleSystem(sparks, transform: SCNMatrix4MakeTranslation(at.x, at.y, at.z))
    }
}

/// SwiftUI wrapper for the 3D room.
struct Course3DView: UIViewRepresentable {
    let room: Course3D
    func makeUIView(context: Context) -> SCNView { room.view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}

/// The course's parts made in Blender (tools/blender_parts.py export): MarbleJam/Parts/<name>.obj, loaded once and copied
/// for each use, with the app's own materials put on by the names Blender gave them. Also the wood grain for the lacquer.
enum Parts {
    private static let folder = Bundle.main.url(forResource: "Parts", withExtension: nil)
    private static var models: [String: SCNNode] = [:]
    private static var grains: [String: UIImage] = [:]

    static func model(_ name: String) -> SCNNode? {
        if let m = models[name] { return m.clone() }
        guard let url = folder?.appendingPathComponent("\(name).obj"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let scene = SCNScene(mdlAsset: MDLAsset(url: url))
        let root = SCNNode()
        for c in scene.rootNode.childNodes { root.addChildNode(c) }
        root.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            g.materials = g.materials.map { material(named: $0.name ?? "") }
        }
        models[name] = root
        return root.clone()
    }

    private static func material(named name: String) -> SCNMaterial {
        switch name {
        case "steel": Course3D.steel
        case "dark": Course3D.darkMetal
        case "rubber": Course3D.rubber
        case "goal-glow": Course3D.goalGlow
        case "goal-halo": Course3D.goalHalo
        default: Course3D.brass
        }
    }

    /// The grain picture tinted with `colour` (multiplied), made once per colour.
    static func grain(_ colour: UIColor) -> UIImage? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = String(format: "%.3f-%.3f-%.3f", r, g, b)
        if let i = grains[key] { return i }
        guard let url = folder?.appendingPathComponent("grain.png"), let grey = UIImage(contentsOfFile: url.path) else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let i = UIGraphicsImageRenderer(size: grey.size, format: format).image { ctx in
            colour.setFill(); ctx.fill(CGRect(origin: .zero, size: grey.size))
            grey.draw(in: CGRect(origin: .zero, size: grey.size), blendMode: .multiply, alpha: 1)
        }
        grains[key] = i
        return i
    }
}
