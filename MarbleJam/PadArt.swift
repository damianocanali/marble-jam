import SpriteKit

/// How pads, the marble and a hit look. Shared by the game (RunScene) and the menu's demo (AttractScene).
/// Nodes live in a world whose y grows downward, like the engine's coordinates.
enum PadArt {
    static func color(_ p: Pad) -> UIColor { UIColor(hue: Notes.hue(p), saturation: 0.82, brightness: 1, alpha: 1) }

    /// A glowing bar or bumper, placed and turned like the pad.
    static func node(for p: Pad) -> SKShapeNode {
        let node: SKShapeNode
        switch p.kind {
        case .bar:
            let L = Notes.barLength(p.note), T = Rules.thickness
            node = SKShapeNode(rect: CGRect(x: -L / 2, y: -T / 2, width: L, height: T), cornerRadius: T / 2)
            node.zRotation = p.angle
        case .bumper:
            node = SKShapeNode(circleOfRadius: Notes.bumperRadius(p.note))
        case .ramp:                                                        // the curve drawn as a thick round-capped line around the pad's centre
            var local = p; local.x = 0; local.y = 0; local.angle = 0
            let path = CGMutablePath(), pts = local.rampPoints()
            path.move(to: CGPoint(x: pts[0].x, y: pts[0].y))
            for q in pts.dropFirst() { path.addLine(to: CGPoint(x: q.x, y: q.y)) }
            node = SKShapeNode(path: path)
            node.lineWidth = Rules.thickness; node.lineCap = .round; node.lineJoin = .round
            node.zRotation = p.angle
        }
        node.position = CGPoint(x: p.x, y: p.y)
        node.fillColor = p.kind == .ramp ? .clear : color(p); node.strokeColor = color(p); node.glowWidth = 5
        return node
    }

    static func marble(glow: UIColor = Theme.standard.marbleGlow.uiColor, skin: Skin = Skins.classic) -> MarbleNode {
        let m = MarbleNode(); m.glow = glow; m.skin = skin; m.zPosition = 10
        return m
    }

    private static var textures: [String: SKTexture] = [:]
    /// A picture as a texture, made once.
    static func texture(_ key: String, _ make: () -> UIImage?) -> SKTexture? {
        if let t = textures[key] { return t }
        guard let i = make() else { return nil }
        let t = SKTexture(image: i); t.filteringMode = .linear; textures[key] = t
        return t
    }

    /// The pad pulses and glows, and sparks fly from the point of contact.
    static func flash(_ node: SKShapeNode, color: UIColor, at point: CGPoint, sparksIn layer: SKNode) {
        node.removeAllActions()
        node.run(.sequence([.scale(to: 1.2, duration: 0.04), .scale(to: 1, duration: 0.26)]))
        node.glowWidth = 14
        node.run(.customAction(withDuration: 0.4) { n, t in (n as? SKShapeNode)?.glowWidth = 14 - 9 * t / 0.4 })
        for _ in 0..<12 {
            let s = SKShapeNode(rectOf: CGSize(width: 4, height: 4))
            s.fillColor = color; s.strokeColor = .clear; s.position = point
            let a = Double.random(in: 0..<(2 * .pi)), v = Double.random(in: 30...110)
            layer.addChild(s)
            s.run(.sequence([.group([.moveBy(x: cos(a) * v, y: sin(a) * v + 40, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        }
    }

    static let beatGold = UIColor(red: 1, green: 0.85, blue: 0.35, alpha: 1)

    /// A gold outline around a pad that is on the beat (pulsing) or close to it (faint).
    static func halo(for p: Pad, onBeat: Bool) -> SKShapeNode {
        let h = node(for: p)
        h.fillColor = .clear; h.strokeColor = beatGold; h.lineWidth = p.kind == .ramp ? Rules.thickness + 6 : 3
        h.glowWidth = onBeat ? 16 : 8
        h.zPosition = -1
        if onBeat {
            h.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.6), .fadeAlpha(to: 1, duration: 0.6)])))
        } else {
            h.alpha = 0.35
        }
        return h
    }
}

/// Small taps felt when a pad lands on the beat.
enum Haptics {
    static func onBeat() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func snapped() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// The 2D marble: its rendered body, which turns as it rolls (`spin`), the light on top, which stays put, and a soft
/// glow ring in the holiday colour. Lives in the flipped world (y down), so the pictures are flipped back upright.
final class MarbleNode: SKNode {
    private let body = SKSpriteNode(), shine = SKSpriteNode(), ring = SKShapeNode(circleOfRadius: Rules.radius)

    override init() {
        super.init()
        let d = CGSize(width: Rules.radius * 2, height: Rules.radius * 2)
        for (sprite, z) in [(body, 0.0), (shine, 1.0)] { sprite.size = d; sprite.yScale = -1; sprite.zPosition = z; addChild(sprite) }
        ring.fillColor = .clear; ring.lineWidth = 1.2; ring.glowWidth = 6; ring.zPosition = -1
        addChild(ring)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    var glow: UIColor = Theme.standard.marbleGlow.uiColor { didSet { ring.strokeColor = glow.withAlphaComponent(0.55) } }
    var skin: Skin = Skins.classic {
        didSet {
            if let b = PadArt.texture("body-\(skin.id)", { MarbleArt.body(skin.id) }) {
                body.texture = b; shine.texture = PadArt.texture("gloss-\(skin.id)", { MarbleArt.gloss(skin.id) }); shine.isHidden = shine.texture == nil
            } else {
                body.texture = PadArt.texture("drawn-\(skin.id)", { Skins.image(skin, size: 96) }); shine.isHidden = true
            }
        }
    }
    /// The engine's turn of the marble (clockwise on screen, radians); the world is flipped, so it turns the same way here.
    var spin: Double = 0 { didSet { body.zRotation = CGFloat(spin) } }
}
