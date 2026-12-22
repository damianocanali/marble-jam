import SceneKit

/// Where the 720-point-wide course sits in a view of any size (iPhone, iPad in either orientation, a resized iPad window):
/// as wide as the view, but never so big that less than `minVisibleHeight` engine points show top to bottom. In a wide
/// view (iPad landscape, a short window) the course is a centred column with the wall on both sides. The 2D layer, the
/// 3D room's camera, touches and the video all go through this, so pieces, labels and fingers stay lined up at any size.
struct CourseViewport {
    /// iPad portrait (3:4) shows exactly this much: every portrait screen keeps the full width, as before.
    static let minVisibleHeight = 960.0

    let size: CGSize
    /// Screen points per engine point.
    let scale: Double
    /// Screen x of the course's left edge (engine x = 0).
    let offsetX: Double

    init(size: CGSize) {
        self.size = size
        let w = Double(size.width), h = Double(size.height)
        scale = max(0.01, min(w / Rules.width, h / Self.minVisibleHeight))
        offsetX = (w - Rules.width * scale) / 2
    }

    /// Engine points shown top to bottom and across the whole view.
    var visibleHeight: Double { Double(size.height) / scale }
    var visibleWidth: Double { Double(size.width) / scale }

    func screenX(_ x: Double) -> Double { offsetX + x * scale }
    func engineX(_ screenX: Double) -> Double { (screenX - offsetX) / scale }
}

/// Where engine points sit in the 3D room, and where the camera goes. 1 scene unit = 100 engine points; the marble runs in
/// the plane z = 0, engine y grows downward while scene y grows upward.
enum SceneMapping {
    static let unit = 100.0
    static let fieldOfView: CGFloat = 20                     // vertical, degrees: narrow, so the straight-on view looks nearly flat

    static func scene(x: Double, y: Double, z: Double = 0) -> SCNVector3 {
        SCNVector3(Float((x - Rules.width / 2) / unit), Float(-y / unit), Float(z))
    }

    static func engine(_ v: SCNVector3) -> (x: Double, y: Double) { (Double(v.x) * unit + Rules.width / 2, -Double(v.y) * unit) }

    /// Where the camera is, which way it turns (pitch, yaw, roll) and its vertical field of view in degrees.
    struct Pose { var position: SCNVector3; var angles: SCNVector3; var fov: CGFloat = SceneMapping.fieldOfView }

    /// Straight-on camera showing the same strip as the 2D view (`CourseViewport`): the course centred across, engine y `camY`
    /// at the top edge.
    static func buildCamera(camY: Double, viewSize: CGSize) -> Pose {
        let (center, distance) = frame(camY: camY, viewSize: viewSize)
        return Pose(position: SCNVector3(0, Float(center), Float(distance)), angles: SCNVector3Zero)
    }

    // The show camera: nearer the marble than the building view, seen a little from above and to the right, so the pieces
    // stand off the wall in depth. Wide enough to see the next pieces coming (the first, closer version was hard to follow).
    static let showFieldOfView: CGFloat = 28
    static let showWidth = 680.0                             // engine points across the course's column at the marble's depth: about its width
    static let showPitch = -0.15, showYaw = 0.08             // radians: looking down about 9°, from about 5° to the right

    /// The show camera looking straight at `target` (engine points): it sits at the centre of the view.
    static func showCamera(target t: (x: Double, y: Double), viewSize: CGSize,
                           pitch: Double = showPitch, yaw: Double = showYaw) -> Pose {
        let d = showHeight(viewSize: viewSize) / 2 / unit / tan(Double(showFieldOfView) / 2 * .pi / 180)
        let c = scene(x: t.x, y: t.y)
        let offset = (x: sin(yaw) * cos(pitch), y: -sin(pitch), z: cos(yaw) * cos(pitch))
        return Pose(position: SCNVector3(c.x + Float(d * offset.x), c.y + Float(d * offset.y), Float(d * offset.z)),
                    angles: SCNVector3(Float(pitch), Float(yaw), 0), fov: showFieldOfView)
    }

    /// Engine points the show camera sees top to bottom at its target: `showWidth` across the course's column, so the marble
    /// is about the size it is while building, in a tall view or a wide one.
    static func showHeight(viewSize: CGSize) -> Double {
        showWidth / Rules.width * CourseViewport(size: viewSize).visibleHeight
    }

    static func blend(_ a: Pose, _ b: Pose, _ t: Double) -> Pose {
        func mix(_ u: SCNVector3, _ v: SCNVector3) -> SCNVector3 {
            let k = Float(t)
            return SCNVector3(u.x + (v.x - u.x) * k, u.y + (v.y - u.y) * k, u.z + (v.z - u.z) * k)
        }
        return Pose(position: mix(a.position, b.position), angles: mix(a.angles, b.angles), fov: a.fov + (b.fov - a.fov) * CGFloat(t))
    }

    /// Scene y of the strip's centre, and the camera distance at which it exactly fills the view's height.
    private static func frame(camY: Double, viewSize: CGSize) -> (center: Double, distance: Double) {
        let engineHeight = CourseViewport(size: viewSize).visibleHeight
        let half = engineHeight / unit / 2
        return (-(camY + engineHeight / 2) / unit, half / tan(Double(fieldOfView) / 2 * .pi / 180))
    }
}
