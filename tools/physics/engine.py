"""A faithful Python port of Engine.simulate (bars and bumpers), Run.position and Engine.smartAdd, to try physics
settings on the real songs without a Mac:   python3 tools/physics/songs.py"""
import math, re, os

W, G, R, T, STEP, BEAT = 720.0, 1800.0, 14.0, 14.0, 1 / 240, 0.5
def bar_len(n): return 210 - 10 * n
def bump_r(n): return 46 - 4 * n

TODAY = dict(bar=0.45, bumper=0.9, wall=0.6, drag=0.0, grip=0.0)

def ends(p):
    h = (bar_len(p["note"]) - T) / 2; c, s = math.cos(p["a"]), math.sin(p["a"])
    return p["x"] - c * h, p["y"] - s * h, p["x"] + c * h, p["y"] + s * h

class Run:
    def __init__(self): self.path = []; self.hits = []; self.duration = 0.0
    def position(self, t):
        n = len(self.path) // 2
        if n <= 1: return (self.path[0], self.path[1]) if self.path else (0, 0)
        f = max(0, min(n - 1.001, t * 60)); i = int(f); u = f - i
        return (self.path[i * 2] + (self.path[i * 2 + 2] - self.path[i * 2]) * u, self.path[i * 2 + 1] + (self.path[i * 2 + 3] - self.path[i * 2 + 1]) * u)

def simulate(pads, drop, P, max_time=120.0, below=500.0):
    geo = []
    for j, p in enumerate(pads):
        if p["kind"] == "bar": geo.append((*ends(p), T / 2, P["bar"], j))
        else: geo.append((p["x"], p["y"], p["x"], p["y"], bump_r(p["note"]), P["bumper"], j))
    low = max([p["y"] for p in pads] + [drop[1]]) + below
    last = [-1.0] * len(pads)
    x, y = drop; vx = vy = 0.0; t = 0.0; calm = 0.0; i = 0; h = STEP
    run = Run()
    while t < max_time:
        if i % 4 == 0: run.path += [x, y]
        i += 1
        vy += G * h; x += vx * h; y += vy * h; t += h
        if x < R:
            x = R
            if vx < 0: vx *= -P["wall"]
        elif x > W - R:
            x = W - R
            if vx > 0: vx *= -P["wall"]
        touching = False
        for ax, ay, bx, by, gr, e, pad in geo:
            ex, ey = bx - ax, by - ay; l2 = ex * ex + ey * ey
            u = max(0, min(1, ((x - ax) * ex + (y - ay) * ey) / l2)) if l2 > 0 else 0
            qx, qy = ax + ex * u, ay + ey * u; rr = R + gr
            dx, dy = x - qx, y - qy; d2 = dx * dx + dy * dy
            if d2 >= rr * rr: continue
            d = max(math.sqrt(d2), 1e-6); dx /= d; dy /= d
            vn = vx * dx + vy * dy
            if vn < 0:
                vx -= (1 + e) * vn * dx; vy -= (1 + e) * vn * dy
                if P["grip"] > 0 and -vn > 120:
                    tn = vx * -dy + vy * dx; vx -= P["grip"] * tn * -dy; vy -= P["grip"] * tn * dx
                if -vn > 60 and t - last[pad] > 0.08: run.hits.append((t, pad, qx + dx * gr, qy + dy * gr)); last[pad] = t
            touching = True
            x, y = qx + dx * rr, qy + dy * rr
        if not touching: vx *= 1 - P["drag"] * h
        if y > low: break
        if vx * vx + vy * vy < 500:
            calm += h
            if calm > 1: break
        else: calm = 0
    run.duration = t
    return run

def smart_add(pads, drop, beats, note, P):
    s = simulate(pads, drop, P, 90, 2600)
    g = BEAT / 2; tl = s.hits[-1][0] if s.hits else 0
    ts = round((tl + beats * BEAT) / g) * g
    if ts > s.duration - 0.05: return False, "past the end of the run"
    p = s.position(ts); a0 = s.position(ts - 0.012); b0 = s.position(ts + 0.012)
    vx, vy = (b0[0] - a0[0]) / 0.024, (b0[1] - a0[1]) / 0.024; sp = math.hypot(vx, vy)
    best = None; why = "no angle"
    for deg in [10, -10, 18, -18, 26, -26, 34, -34, 42, -42, 50, -50]:
        a = math.radians(deg); nx, ny = math.sin(a), -math.cos(a); vn = vx * nx + vy * ny
        if vn > -0.35 * sp: why = "comes in too flat"; continue
        ox, oy = vx - (1 + P["bar"]) * vn * nx, vy - (1 + P["bar"]) * vn * ny
        if P["grip"] > 0 and -vn > 120:
            tn = ox * -ny + oy * nx; ox -= P["grip"] * tn * -ny; oy -= P["grip"] * tn * nx
        lx = p[0] + ox * BEAT; fall = oy * BEAT + 0.5 * G * BEAT * BEAT
        if fall < 40: why = "would not head downhill"; continue
        score = abs(lx - W / 2) + (1000 if lx < 110 or lx > W - 110 else 0) + abs(deg) * 0.5
        if best and score >= best[0]: continue
        off = R + T / 2
        pad = dict(kind="bar", x=p[0] - nx * off, y=p[1] - ny * off, a=a, note=note)
        h2 = simulate(pads + [pad], drop, P, 90, 2600).hits; m = len(s.hits)
        if not (len(h2) == m + 1 and h2[m][1] == len(pads) and abs(h2[m][0] - ts) < 0.012):
            why = f"trial hits {len(h2)} vs {m + 1}"; continue
        if all(h2[k][1] == s.hits[k][1] and abs(h2[k][0] - s.hits[k][0]) < 1e-6 for k in range(m)):
            best = (score, pad)
        else: why = "changes earlier notes"
    if not best: return False, why
    pads.append(best[1]); return True, ""

HERE = os.path.dirname(os.path.abspath(__file__))
def melodies():
    """Every melody in the Swift sources: [(name, [(beats, note)])]."""
    out = []
    for f in ("HolidaySongs.swift", "Songbook.swift", "Seasons.swift"):
        src = open(os.path.join(HERE, "..", "..", "MarbleJam", f)).read()
        for m in re.finditer(r'name: "([^"]+)"[^\[]*melody: \[(.*?)\]\)', src, re.S):
            notes = [(float(b), int(n)) for b, n in re.findall(r"\(([\d.]+),\s*(\d+)\)", m.group(2))]
            if notes: out.append((m.group(1), notes))
    src = open(os.path.join(HERE, "..", "..", "MarbleJam", "Engine.swift")).read()
    tw = re.search(r"static let twinkle.*?= \[(.*?)\]\n", src, re.S).group(1)
    out.append(("Twinkle (demo)", [(float(b), int(n)) for b, n in re.findall(r"\(([\d.]+),\s*(\d+)\)", tw)]))
    return out

def build(melody, P):
    pads, drop = [], (200.0, 60.0); fails = []
    for i, (b, n) in enumerate(melody):
        ok, why = smart_add(pads, drop, b, n, P)
        if not ok: fails.append((i, why))
    return pads, drop, fails

ANGLES = [d * s for d in range(6, 63, 4) for s in (1, -1)]           # 6..62 degrees, both ways

def candidates(pads, drop, beats, note, P, angles=ANGLES):
    """Every bar that puts the next note on the beat without changing earlier notes, best first."""
    s = simulate(pads, drop, P, 90, 2600)
    g = BEAT / 2; tl = s.hits[-1][0] if s.hits else 0
    ts = round((tl + beats * BEAT) / g) * g
    if ts > s.duration - 0.05: return []
    p = s.position(ts); a0 = s.position(ts - 0.012); b0 = s.position(ts + 0.012)
    vx, vy = (b0[0] - a0[0]) / 0.024, (b0[1] - a0[1]) / 0.024; sp = math.hypot(vx, vy)
    out = []
    for deg in angles:
        a = math.radians(deg); nx, ny = math.sin(a), -math.cos(a); vn = vx * nx + vy * ny
        if vn > -0.35 * sp: continue
        ox, oy = vx - (1 + P["bar"]) * vn * nx, vy - (1 + P["bar"]) * vn * ny
        if P["grip"] > 0 and -vn > 120:
            tn = ox * -ny + oy * nx; ox -= P["grip"] * tn * -ny; oy -= P["grip"] * tn * nx
        lx = p[0] + ox * BEAT; fall = oy * BEAT + 0.5 * G * BEAT * BEAT
        if fall < 40: continue
        score = abs(lx - W / 2) + (1000 if lx < 110 or lx > W - 110 else 0) + abs(deg) * 0.5
        off = R + T / 2
        pad = dict(kind="bar", x=p[0] - nx * off, y=p[1] - ny * off, a=a, note=note)
        out.append((score, pad))
    out.sort(key=lambda c: c[0])
    good = []; m = len(s.hits)
    for score, pad in out:
        h2 = simulate(pads + [pad], drop, P, 90, 2600).hits
        if not (len(h2) == m + 1 and h2[m][1] == len(pads) and abs(h2[m][0] - ts) < 0.012): continue
        if all(h2[k][1] == s.hits[k][1] and abs(h2[k][0] - s.hits[k][0]) < 1e-6 for k in range(m)):
            good.append(pad)
            if len(good) >= 3: break
    return good

def build_back(melody, P, tries=3):
    """The song builder with one step back: if a note has nowhere to go, the previous note tries its next-best place."""
    pads, drop = [], (200.0, 60.0); fails = []
    options = []                                    # per placed note: the alternatives not used yet
    i = 0
    while i < len(melody):
        b, n = melody[i]
        c = candidates(pads, drop, b, n, P)
        if c:
            pads.append(c[0]); options.append(c[1:]); i += 1; continue
        # step back once: re-place the previous note with an alternative and retry this one
        fixed = False
        while options and options[-1]:
            alt = options[-1].pop(0); pads[-1] = alt
            c = candidates(pads, drop, b, n, P)
            if c: pads.append(c[0]); options.append(c[1:]); i += 1; fixed = True; break
        if not fixed: fails.append((i, "no place")); options.append([]); i += 1   # skipped, as the app does today
    return pads, drop, fails
