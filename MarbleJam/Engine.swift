import Foundation

// World rules: the same as the Shorts and the web prototype. Units are points in a 720-wide world, y grows downward.
enum Rules {
    static let width = 720.0, gravity = 1800.0, radius = 14.0, thickness = 14.0
    static let barBounce = 0.45, bumperBounce = 0.9, step = 1.0 / 240.0, beat = 0.5
    /// Players' songs drop smoothly: soft side walls the marble slides down instead of ricocheting off, and sideways speed
    /// fading while it flies, so it drops onto the pads rather than drifting into the walls (a Python port of `simulate`,
    /// tools/physics, measured ~60% fewer wall hits on player-style songs). Bounces off pads are unchanged. Built-in
    /// songs, the demo and challenges (`Course.classic`) keep the classic walls and no drag: they were laid out for them.
    static let wallBounce = 0.12, airDrag = 2.0, classicWallBounce = 0.6
    static let rampLength = 320.0, rampLengths = 160.0...560.0, rampBend = 0.0, rampBends = -0.8...0.8
    static let rotateStep = 5 * Double.pi / 180

    /// Keeps a pad inside the world, the same limits as dragging.
    static func clampPad(x: Double, y: Double) -> (x: Double, y: Double) { (max(20, min(width - 20, x)), max(40, y)) }
    static func clampAngle(_ a: Double) -> Double { max(-1.4, min(1.4, a)) }

    /// A bar's tilt from a direction (either end works), clamped like the tilt handle.
    static func barAngle(dx: Double, dy: Double) -> Double {
        var a = atan2(dy, dx)
        if a > .pi / 2 { a -= .pi }
        if a < -.pi / 2 { a += .pi }
        return clampAngle(a)
    }
}

struct Pad: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case bar, bumper, ramp }
    var id = UUID()
    var kind: Kind
    var x: Double
    var y: Double
    var angle: Double = 0          // radians, bars and ramps
    var note: Int                  // bars and ramps 0...14 (C4...C6; a bar's size is its note), bumpers 0...7 (C3...C4)
    var length: Double? = nil      // ramps: end-to-end length (default Rules.rampLength)
    var bend: Double? = nil        // ramps: -0.8...0.8, positive sags into a dip, negative arches into a hump

    /// Where the tilt handle sits: a bar's or ramp's far end (bumpers have none).
    var tiltHandle: (x: Double, y: Double)? {
        switch kind {
        case .bar: let e = ends; return (e.2, e.3)
        case .ramp: return rampPoints().last
        case .bumper: return nil
        }
    }

    /// Distance from a point to the piece's surface centre line (0 inside a bumper), for picking it up with a finger.
    func distance(toX px: Double, y py: Double) -> Double {
        func seg(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
            let ex = b.x - a.x, ey = b.y - a.y, l2 = max(ex * ex + ey * ey, 1e-9)
            let u = max(0, min(1, ((px - a.x) * ex + (py - a.y) * ey) / l2))
            return hypot(px - a.x - ex * u, py - a.y - ey * u)
        }
        switch kind {
        case .bar: let e = ends; return seg((e.0, e.1), (e.2, e.3))
        case .bumper: return max(0, hypot(px - x, py - y) - Notes.bumperRadius(note))
        case .ramp: let pts = rampPoints(); return zip(pts, pts.dropFirst()).map { seg($0, $1) }.min() ?? .infinity
        }
    }

    /// Points along a ramp's centre line, first end to last (17 points: 16 short segments).
    func rampPoints(segments n: Int = 16) -> [(x: Double, y: Double)] {
        let L = length ?? Rules.rampLength, b = bend ?? Rules.rampBend, c = cos(angle), s = sin(angle)
        return (0...n).map { k in
            let t = Double(k) / Double(n)
            let lx = (t - 0.5) * L, ly = 4 * t * (1 - t) * b * L * 0.3          // a parabola: 0 at both ends, deepest in the middle
            return (x + lx * c - ly * s, y + lx * s + ly * c)
        }
    }

    /// End points of the bar's centre line (x0, y0, x1, y1).
    var ends: (Double, Double, Double, Double) {
        let h = (Notes.barLength(note) - Rules.thickness) / 2, c = cos(angle), s = sin(angle)
        return (x - c * h, y - s * h, x + c * h, y + s * h)
    }
}

struct Course: Codable, Equatable {
    var pads: [Pad] = []
    var dropX = 200.0
    var dropY = 60.0
    /// Built-in songs, the demo and challenges: the classic physics they were laid out with. Nil (every player's song,
    /// including ones saved before the smooth drop): the smooth drop.
    var classic: Bool? = nil
    var smoothDrop: Bool { classic != true }
}

struct Hit { let time, x, y: Double; let pad: Int; let speed: Double }

struct Run {
    var path: [Double] = []        // x, y sampled 60 times a second
    var spin: [Double] = []        // how far the marble has turned, clockwise on screen (radians), at the same samples
    // For drawing the run being played: every engine step (240 a second), so the marble touches each pad exactly and moves
    // smoothly at 120 frames a second. Only `simulate(_:fine: true)` fills these; previews and puzzles don't need them.
    var fine: [Double] = []        // x, y
    var fineSpin: [Double] = []
    var hits: [Hit] = []
    var duration = 0.0
    /// Every engine step at which the marble is against a side wall.
    var walls: [Double] = []

    /// True if the marble stays `margin` points clear of both side walls (its edge, not its centre) from `t0` to `t1`.
    func clearOfWalls(from t0: Double, to t1: Double, margin: Double = Engine.wallMargin) -> Bool {
        let lo = Rules.radius + margin, hi = Rules.width - Rules.radius - margin, n = path.count / 2
        var k = max(0, Int(t0 * 60))
        while k < min(n, Int(t1 * 60) + 2) {
            if path[k * 2] < lo || path[k * 2] > hi { return false }
            k += 1
        }
        return !walls.contains { $0 > t0 && $0 <= t1 }
    }

    func position(at t: Double) -> (x: Double, y: Double) {
        if fine.count > 3 { return Self.point(fine, at: t * 240) }
        let n = path.count / 2
        guard n > 1 else { return (path.first ?? 0, path.count > 1 ? path[1] : 0) }
        let f = max(0, min(Double(n) - 1.001, t * 60)), i = Int(f), u = f - Double(i)
        return (path[i * 2] + (path[i * 2 + 2] - path[i * 2]) * u, path[i * 2 + 1] + (path[i * 2 + 3] - path[i * 2 + 1]) * u)
    }

    /// The marble's turn at a time (clockwise on screen, radians): it rolls on what it touches and keeps spinning in the air.
    func spin(at t: Double) -> Double {
        if fineSpin.count > 1 {
            let f = max(0, min(Double(fineSpin.count) - 1.001, t * 240)), i = Int(f), u = f - Double(i)
            return fineSpin[i] + (fineSpin[i + 1] - fineSpin[i]) * u
        }
        guard spin.count > 1 else { return spin.first ?? 0 }
        let f = max(0, min(Double(spin.count) - 1.001, t * 60)), i = Int(f), u = f - Double(i)
        return spin[i] + (spin[i + 1] - spin[i]) * u
    }

    /// A point between samples of an x, y list; `f` counts samples.
    private static func point(_ a: [Double], at f: Double) -> (x: Double, y: Double) {
        let n = a.count / 2, g = max(0, min(Double(n) - 1.001, f)), i = Int(g), u = g - Double(i)
        return (a[i * 2] + (a[i * 2 + 2] - a[i * 2]) * u, a[i * 2 + 1] + (a[i * 2 + 3] - a[i * 2 + 1]) * u)
    }
}

/// Size sets the note: longer bars and bigger bumpers play lower, like xylophone bars.
enum Notes {
    static let major = [0, 2, 4, 5, 7, 9, 11]
    static let names = ["C", "D", "E", "F", "G", "A", "B"]
    static let hues = [190.0, 262, 322, 22, 44, 140, 0]
    static func midi(_ p: Pad) -> Int { (p.kind == .bumper ? 48 : 60) + 12 * (p.note / 7) + major[p.note % 7] }
    static func name(_ p: Pad) -> String { names[p.note % 7] + String((p.kind == .bumper ? 3 : 4) + p.note / 7) }
    /// What a pad's label says: the note, or the drum piece when the song plays drums.
    static func label(_ p: Pad, instrument: Instrument) -> String {
        instrument == .drums ? Drum.piece(midi: midi(p), bar: p.kind != .bumper).label : name(p)
    }
    static func barLength(_ n: Int) -> Double { 210 - 10 * Double(n) }
    static func bumperRadius(_ n: Int) -> Double { 46 - 4 * Double(n) }
    static func hue(_ p: Pad) -> Double { hues[p.note % 7] / 360 }
    static func maxNote(_ k: Pad.Kind) -> Int { k == .bumper ? 7 : 14 }
}

enum Engine {
    /// Drops the marble and follows it with fixed steps. The preview and the performance both use this, so they always agree.
    static func simulate(_ c: Course, maxTime: Double = 120, below: Double = 500, fine: Bool = false) -> Run {
        struct Geo {
            let ax, ay, bx, by, r, e: Double; let pad: Int; let rolls: Bool
            // the box the marble's centre must be in to touch it: outside, it can't, so the step skips the sums
            var xlo: Double { min(ax, bx) - Rules.radius - r }
            var xhi: Double { max(ax, bx) + Rules.radius + r }
            var ylo: Double { min(ay, by) - Rules.radius - r }
            var yhi: Double { max(ay, by) + Rules.radius + r }
        }
        let geo: [Geo] = c.pads.enumerated().flatMap { j, p -> [Geo] in
            switch p.kind {
            case .bar: let e = p.ends; return [Geo(ax: e.0, ay: e.1, bx: e.2, by: e.3, r: Rules.thickness / 2, e: Rules.barBounce, pad: j, rolls: false)]
            case .bumper: return [Geo(ax: p.x, ay: p.y, bx: p.x, by: p.y, r: Notes.bumperRadius(p.note), e: Rules.bumperBounce, pad: j, rolls: false)]
            case .ramp:                                                      // short segments that don't bounce: the marble slides along them
                let pts = p.rampPoints()
                return zip(pts, pts.dropFirst()).map { a, b in Geo(ax: a.x, ay: a.y, bx: b.x, by: b.y, r: Rules.thickness / 2, e: 0, pad: j, rolls: true) }
            }
        }
        let low = (c.pads.map(\.y) + [c.dropY]).max()! + below
        var last = [Double](repeating: -1, count: c.pads.count)              // last note time per pad
        var touch = [Double](repeating: -1, count: c.pads.count)             // last contact time per pad (ramps: rolling keeps touching)
        // Ramps: only the segment nearest the marble collides, so a joint's corner can't fling a landing marble sideways.
        var rampSegments: [Int: Range<Int>] = [:]
        for (j, g) in geo.enumerated() where g.rolls { rampSegments[g.pad] = (rampSegments[g.pad]?.lowerBound ?? j)..<(j + 1) }
        let box = geo.map { (xlo: $0.xlo, xhi: $0.xhi, ylo: $0.ylo, yhi: $0.yhi) }
        var nearest = [Int](repeating: -1, count: c.pads.count)
        var rolling = 0.0                                                    // seconds of unbroken contact with ramps
        var x = c.dropX, y = c.dropY, vx = 0.0, vy = 0.0, t = 0.0, calm = 0.0, i = 0
        var omega = 0.0, angle = 0.0                                         // spin, for drawing only: it never changes the path
        var run = Run()
        let h = Rules.step, R = Rules.radius, W = Rules.width
        let wallE = c.smoothDrop ? Rules.wallBounce : Rules.classicWallBounce, drag = c.smoothDrop ? Rules.airDrag : 0
        while t < maxTime {
            if i % 4 == 0 { run.path.append(x); run.path.append(y); run.spin.append(angle) }
            if fine { run.fine.append(x); run.fine.append(y); run.fineSpin.append(angle) }
            i += 1
            vy += Rules.gravity * h; x += vx * h; y += vy * h; t += h
            angle += omega * h
            if x < R { x = R; run.walls.append(t); if vx < 0 { vx *= -wallE } }
            else if x > W - R { x = W - R; run.walls.append(t); if vx > 0 { vx *= -wallE } }
            var touching = false
            for (pad, r) in rampSegments {
                var best = Double.infinity
                for j in r {
                    let g = geo[j], ex = g.bx - g.ax, ey = g.by - g.ay, l2 = max(ex * ex + ey * ey, 1e-9)
                    let u = max(0, min(1, ((x - g.ax) * ex + (y - g.ay) * ey) / l2))
                    let d = hypot(x - g.ax - ex * u, y - g.ay - ey * u)
                    if d < best { best = d; nearest[pad] = j }
                }
            }
            var onRamp = false
            for j in geo.indices {
                let b = box[j]
                if x < b.xlo || x > b.xhi || y < b.ylo || y > b.yhi { continue }
                if geo[j].rolls && nearest[geo[j].pad] != j { continue }
                let g = geo[j], ex = g.bx - g.ax, ey = g.by - g.ay, l2 = ex * ex + ey * ey
                let u = l2 > 0 ? max(0, min(1, ((x - g.ax) * ex + (y - g.ay) * ey) / l2)) : 0
                let qx = g.ax + ex * u, qy = g.ay + ey * u, rr = R + g.r
                var dx = x - qx, dy = y - qy
                let d2 = dx * dx + dy * dy
                if d2 >= rr * rr { continue }
                let d = max(d2.squareRoot(), 1e-6)
                dx /= d; dy /= d
                let vn = vx * dx + vy * dy
                if vn < 0 {
                    vx -= (1 + g.e) * vn * dx; vy -= (1 + g.e) * vn * dy
                    let landed = g.rolls ? t - touch[g.pad] > 0.1 : t - last[g.pad] > 0.08      // a ramp plays once per landing, not while rolling
                    if -vn > 60 && landed { run.hits.append(Hit(time: t, x: qx + dx * g.r, y: qy + dy * g.r, pad: g.pad, speed: -vn)); last[g.pad] = t }
                }
                touch[g.pad] = t; touching = true
                omega = (vx * -dy + vy * dx) / R                              // touching: it rolls without slipping along the surface
                if g.rolls { onRamp = true }
                x = qx + dx * rr; y = qy + dy * rr
            }
            if !touching { vx *= 1 - drag * h }                               // flying (smooth drop): sideways speed fades, so it drops rather than drifts
            if onRamp {                                                       // a little rolling friction, so a marble in a dip settles
                vx *= 1 - 0.3 * h; vy *= 1 - 0.3 * h
                rolling += h
                if rolling > 8 { break }                                       // still rocking after 8 s: call it stopped
            } else { rolling = 0 }
            if y > low { break }
            if vx * vx + vy * vy < 500 { calm += h; if calm > 1 { break } } else { calm = 0 }
        }
        run.duration = t
        return run
    }

    static func isOnBeat(_ t: Double) -> Bool {
        let half = Rules.beat / 2
        return abs(t / half - (t / half).rounded()) * half < 0.04
    }

    /// How far a time is from the nearest half beat, in seconds.
    static func beatOffset(_ t: Double) -> Double {
        let g = Rules.beat / 2
        return abs(t - (t / g).rounded() * g)
    }

    /// Within this of a half beat, a pad counts as "close": it glows faintly and snaps on when let go.
    static let nearBeat = 0.08

    enum BeatState: Equatable { case on, near, off, unused }

    /// For each pad: on the beat (every hit is), close (every hit is near), off, or never hit.
    static func beatStates(_ run: Run, padCount: Int) -> [BeatState] {
        var times = [[Double]](repeating: [], count: padCount)
        for h in run.hits where h.pad < padCount { times[h.pad].append(h.time) }
        return times.map { ts in
            if ts.isEmpty { return .unused }
            if ts.allSatisfy(isOnBeat) { return .on }
            if ts.allSatisfy({ beatOffset($0) <= nearBeat }) { return .near }
            return .off
        }
    }

    /// Slides a pad that is close to the beat along the marble's way in, so it is hit exactly on the beat.
    /// Nil when the pad is far off, already on, or the move would change what happens before it.
    static func snapToBeat(_ c: Course, pad i: Int) -> Course? {
        guard c.pads.indices.contains(i) else { return nil }
        let original = simulate(c)
        guard let first = original.hits.first(where: { $0.pad == i }), !isOnBeat(first.time), beatOffset(first.time) <= nearBeat else { return nil }
        let g = Rules.beat / 2, target = (first.time / g).rounded() * g
        let before = original.hits.prefix { $0.pad != i }
        var free = c; free.pads.remove(at: i)
        let way = simulate(free)                                   // the marble's path as if this pad weren't there
        var trial = c
        for _ in 0..<4 {                                           // a few corrections: moving the pad shifts the contact point a little
            guard let h = simulate(trial).hits.first(where: { $0.pad == i }) else { return nil }
            if isOnBeat(h.time) && abs(h.time - target) < 0.02 { break }
            let p = way.position(at: target), q = way.position(at: h.time)
            let moved = Rules.clampPad(x: trial.pads[i].x + p.x - q.x, y: trial.pads[i].y + p.y - q.y)
            trial.pads[i].x = moved.x; trial.pads[i].y = moved.y
        }
        let result = simulate(trial)
        guard beatStates(result, padCount: trial.pads.count)[i] == .on else { return nil }
        let same = result.hits.count >= before.count && zip(before, result.hits).allSatisfy { $0.pad == $1.pad && abs($0.time - $1.time) < 1e-6 }
        return same ? trial : nil
    }

    /// Puts a ramp where the marble will be, about a beat after its last note, sloping the way the marble moves, so it lands
    /// on it and rolls on. Earlier notes are unchanged. False if no spot works.
    static func rampAdd(_ c: inout Course, note: Int, length: Double = Rules.rampLength) -> Bool {
        let s = simulate(c, maxTime: 90, below: 2600), lift = Rules.radius + Rules.thickness / 2 + 1
        for beats in [1.0, 1.5, 2, 0.5] {
            let t = (s.hits.last?.time ?? 0) + beats * Rules.beat
            guard t < s.duration - 0.05 else { continue }
            let p = s.position(at: t), q = s.position(at: t + 0.02), dir: Double = q.x >= p.x ? 1 : -1
            for a in [0.3, 0.45, 0.2] {
                let pad = Pad(kind: .ramp, x: p.x + dir * 0.35 * length * cos(a), y: p.y + lift + 0.35 * length * sin(a), angle: dir * a, note: note,
                              length: length, bend: Rules.rampBend)
                guard pad.x > 60, pad.x < Rules.width - 60 else { continue }
                var trial = c; trial.pads.append(pad)
                let h = simulate(trial, maxTime: 90, below: 2600).hits, m = s.hits.count
                let same = h.count > m && (0..<m).allSatisfy { h[$0].pad == s.hits[$0].pad && abs(h[$0].time - s.hits[$0].time) < 1e-6 }
                if same && h[m].pad == c.pads.count { c = trial; return true }
            }
        }
        return false
    }

    /// How far the marble's edge stays from the side walls on a laid-out song: it goes from pad to pad, never off a wall.
    static let wallMargin = 24.0
    /// The tilts `placements` tries for a new bar, in degrees: 6 to 62, either way.
    static let placementAngles: [Double] = stride(from: 6.0, through: 62, by: 4).flatMap { [$0, -$0] }

    /// Bars that play `note` exactly on the beat `beats` after the last note, change nothing before it, and keep the marble
    /// `wallMargin` clear of both side walls until the note after it (`then` beats later; nil: until the run ends), best
    /// first: the flight that keeps nearest the middle, a gentle tilt, the whole bar inside the world, heading downhill.
    /// (tools/physics/walls.py is a Python port, to try changes on every song without a Mac.)
    static func placements(_ c: Course, beats: Double, note: Int, then: Double?) -> [Pad] {
        let s = simulate(c, maxTime: 90, below: 2600)
        let g = Rules.beat / 2, tl = s.hits.last?.time ?? 0
        let ts = ((tl + beats * Rules.beat) / g).rounded() * g             // aim at the beat itself, so small errors never add up over a long song
        if ts > s.duration - 0.05 { return [] }
        let p = s.position(at: ts), a0 = s.position(at: ts - 0.012), b0 = s.position(at: ts + 0.012)
        let vx = (b0.x - a0.x) / 0.024, vy = (b0.y - a0.y) / 0.024, sp = (vx * vx + vy * vy).squareRoot()
        let m = s.hits.count, off = Rules.radius + Rules.thickness / 2, beat = Rules.beat
        var found: [(score: Double, order: Int, pad: Pad)] = []
        for (order, deg) in placementAngles.enumerated() {
            let a = deg * .pi / 180, nx = sin(a), ny = -cos(a), vn = vx * nx + vy * ny
            if vn > -0.35 * sp { continue }                                  // the marble must come down onto the top face
            let oy = vy - (1 + Rules.barBounce) * vn * ny
            let fall = oy * beat + 0.5 * Rules.gravity * beat * beat        // how far it drops in a beat: rising high is allowed, not liked
            let pad = Pad(kind: .bar, x: p.x - nx * off, y: p.y - ny * off, angle: a, note: note)
            var trial = c; trial.pads.append(pad)
            // to the next note is enough: from there the next pad takes over (and checks the rest of the way)
            let r = then.map { simulate(trial, maxTime: ts + $0 * beat + 0.1, below: 2600) } ?? simulate(trial), h2 = r.hits
            guard h2.count == m + 1, h2[m].pad == c.pads.count, abs(h2[m].time - ts) < 0.012 else { continue }
            guard (0..<m).allSatisfy({ h2[$0].pad == s.hits[$0].pad && abs(h2[$0].time - s.hits[$0].time) < 1e-6 }) else { continue }
            let t1 = then.map { ts + $0 * beat } ?? r.duration
            if then != nil && t1 > r.duration - 0.05 { continue }            // the run would end before the next note
            guard r.clearOfWalls(from: ts, to: t1) else { continue }
            let e = pad.ends, inside = min(e.0, e.2) >= 0 && max(e.0, e.2) <= Rules.width
            let swing = (0...12).map { abs(r.position(at: ts + Double($0) * (t1 - ts) / 12).x - Rules.width / 2) }.max()!
            found.append((swing + abs(deg) * 2 + (inside ? 0 : 400) + max(0, 40 - fall), order, pad))
        }
        return found.sorted { ($0.score, $0.order) < ($1.score, $1.order) }.map(\.pad)
    }

    /// The helper that makes this a composer: puts the next pad exactly where the marble is on the beat, and somewhere the
    /// marble bounces on to the next pad without touching a wall (`placements`). Where every spot sends it into a wall,
    /// the best of those instead, so a note is never lost to a wall. False if nothing plays the note on the beat.
    @discardableResult
    static func smartAdd(_ c: inout Course, beats: Double, note: Int, then: Double? = nil) -> Bool {
        if let pad = placements(c, beats: beats, note: note, then: then).first { c.pads.append(pad); return true }
        return anyWayAdd(&c, beats: beats, note: note)
    }

    /// The next pad after the first of `gaps` (beats) at which the marble can bounce on to the end of the run without
    /// touching a wall; if none can, after the first gap that plays the note at all. False if no gap does.
    @discardableResult
    static func smartAdd(_ c: inout Course, gaps: [Double], note: Int) -> Bool {
        for b in gaps { if let pad = placements(c, beats: b, note: note, then: nil).first { c.pads.append(pad); return true } }
        return gaps.contains { anyWayAdd(&c, beats: $0, note: note) }
    }

    /// Lays out a whole melody, every note on the beat, the marble going from pad to pad without touching a wall. When a
    /// note has nowhere to go it steps back and gives earlier notes their next-best spot; after `budget` searches it keeps
    /// the furthest layout found and places the rest one at a time, a note that can't stay off the walls hitting one.
    static func layOut(_ melody: [(beats: Double, note: Int)], classic: Bool = true, budget: Int = 400) -> Course {
        var c = Course(); c.classic = classic
        var others: [[Pad]] = [], best = c, searches = 0
        func then(_ i: Int) -> Double? { i + 1 < melody.count ? melody[i + 1].beats : nil }
        while c.pads.count < melody.count && searches < budget {
            let i = c.pads.count
            let found = placements(c, beats: melody[i].beats, note: melody[i].note, then: then(i)); searches += 1
            if let first = found.first {
                c.pads.append(first); others.append(Array(found.dropFirst()))
                if c.pads.count > best.pads.count { best = c }
                continue
            }
            while let last = others.last, last.isEmpty { others.removeLast(); c.pads.removeLast() }   // back to a note with another spot
            guard !others.isEmpty else { break }
            c.pads[c.pads.count - 1] = others[others.count - 1].removeFirst()
        }
        if c.pads.count < melody.count { c = best }
        for i in c.pads.count..<melody.count { smartAdd(&c, beats: melody[i].beats, note: melody[i].note, then: then(i)) }
        return c
    }

    /// The first composer: the next pad on the beat, wherever the marble then goes (walls included).
    private static func anyWayAdd(_ c: inout Course, beats: Double, note: Int) -> Bool {
        let s = simulate(c, maxTime: 90, below: 2600)
        let g = Rules.beat / 2, tl = s.hits.last?.time ?? 0
        let ts = ((tl + beats * Rules.beat) / g).rounded() * g             // aim at the beat itself, so small errors never add up over a long song
        if ts > s.duration - 0.05 { return false }
        let p = s.position(at: ts), a0 = s.position(at: ts - 0.012), b0 = s.position(at: ts + 0.012)
        let vx = (b0.x - a0.x) / 0.024, vy = (b0.y - a0.y) / 0.024, sp = (vx * vx + vy * vy).squareRoot()
        var best: (score: Double, pad: Pad)?
        for deg in [10.0, -10, 18, -18, 26, -26, 34, -34, 42, -42, 50, -50] {
            let a = deg * .pi / 180, nx = sin(a), ny = -cos(a), vn = vx * nx + vy * ny
            if vn > -0.35 * sp { continue }                                  // the marble must come down onto the top face
            let ox = vx - (1 + Rules.barBounce) * vn * nx, oy = vy - (1 + Rules.barBounce) * vn * ny
            let lx = p.x + ox * Rules.beat, fall = oy * Rules.beat + 0.5 * Rules.gravity * Rules.beat * Rules.beat
            if fall < 40 { continue }                                        // keep heading downhill
            let score = abs(lx - Rules.width / 2) + (lx < 110 || lx > Rules.width - 110 ? 1000 : 0) + abs(deg) * 0.5
            if let b = best, score >= b.score { continue }
            let off = Rules.radius + Rules.thickness / 2
            let pad = Pad(kind: .bar, x: p.x - nx * off, y: p.y - ny * off, angle: a, note: note)
            var trial = c; trial.pads.append(pad)
            let h2 = simulate(trial, maxTime: 90, below: 2600).hits, m = s.hits.count
            guard h2.count == m + 1, h2[m].pad == c.pads.count, abs(h2[m].time - ts) < 0.012 else { continue }
            let same = (0..<m).allSatisfy { h2[$0].pad == s.hits[$0].pad && abs(h2[$0].time - s.hits[$0].time) < 1e-6 }
            if same { best = (score, pad) }
        }
        guard let b = best else { return false }
        c.pads.append(b.pad)
        return true
    }

    /// "Twinkle, Twinkle", the whole song: [beats since the last note, note]. Built with the same helper as everything else.
    static let twinkle: [(beats: Double, note: Int)] = [(1, 7), (1, 7), (1, 11), (1, 11), (1, 12), (1, 12), (1, 11), (2, 10), (1, 10), (1, 9), (1, 9), (1, 8), (1, 8), (1, 7), (2, 11), (1, 11), (1, 10), (1, 10), (1, 9), (1, 9), (1, 8), (2, 11), (1, 11), (1, 10), (1, 10), (1, 9), (1, 9), (1, 8), (2, 7), (1, 7), (1, 11), (1, 11), (1, 12), (1, 12), (1, 11), (2, 10), (1, 10), (1, 9), (1, 9), (1, 8), (1, 8), (1, 7)]

    /// The demo course; `firstNotes` keeps it short (the menu's background plays the first line).
    static func demo(firstNotes: Int = .max) -> Course {
        layOut(Array(twinkle.prefix(firstNotes)))
    }
}
