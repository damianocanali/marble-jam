"""Wall hits in the songs the builder lays out, today and with the wall-aware builder (Engine.smartAdd / Engine.layOut):
python3 tools/physics/walls.py [song names...]

A wall touch is any step where the marble reaches a side wall. The wall-aware builder only accepts a bar if the marble's
flight after it stays `MARGIN` points clear of both walls until the next note (or, for the last note, until the run ends),
and steps back to an earlier note's next-best bar when a note has nowhere to go."""
import math, os, sys
from multiprocessing import Pool
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from engine import W, G, R, T, BEAT, TODAY, ends, melodies, build

MARGIN = 24.0                                         # points between the marble's edge and a wall, all the way down
ANGLES = [d * s for d in range(6, 63, 4) for s in (1, -1)]


class Run:
    def __init__(self): self.path = []; self.hits = []; self.walls = []; self.duration = 0.0

    def position(self, t):
        n = len(self.path) // 2
        f = max(0, min(n - 1.001, t * 60)); i = int(f); u = f - i
        return (self.path[i * 2] + (self.path[i * 2 + 2] - self.path[i * 2]) * u,
                self.path[i * 2 + 1] + (self.path[i * 2 + 3] - self.path[i * 2 + 1]) * u)

    def clear(self, t0, t1, margin=MARGIN):
        """True if the marble stays `margin` clear of both walls between t0 and t1."""
        lo, hi = R + margin, W - R - margin
        n = len(self.path) // 2
        for k in range(max(0, int(t0 * 60)), min(n, int(t1 * 60) + 2)):
            x = self.path[k * 2]
            if x < lo or x > hi: return False
        return not any(t0 < w <= t1 for w in self.walls)


def simulate(pads, drop, P, max_time=120.0, below=500.0):
    """Engine.simulate (bars and bumpers), recording every step that touches a side wall."""
    geo = []
    for j, p in enumerate(pads):
        ax, ay, bx, by = ends(p); reach = R + T / 2        # a box the marble's centre must be inside to touch it
        geo.append((ax, ay, bx, by, T / 2, P["bar"], j, min(ax, bx) - reach, max(ax, bx) + reach, min(ay, by) - reach, max(ay, by) + reach))
    low = max([p["y"] for p in pads] + [drop[1]]) + below
    last = [-1.0] * len(pads)
    x, y = drop; vx = vy = 0.0; t = 0.0; calm = 0.0; i = 0; h = 1 / 240
    run = Run()
    while t < max_time:
        if i % 4 == 0: run.path += [x, y]
        i += 1
        vy += G * h; x += vx * h; y += vy * h; t += h
        if x < R:
            x = R; run.walls.append(t)
            if vx < 0: vx *= -P["wall"]
        elif x > W - R:
            x = W - R; run.walls.append(t)
            if vx > 0: vx *= -P["wall"]
        touching = False
        for ax, ay, bx, by, gr, e, pad, xlo, xhi, ylo, yhi in geo:
            if x < xlo or x > xhi or y < ylo or y > yhi: continue
            ex, ey = bx - ax, by - ay; l2 = ex * ex + ey * ey
            u = max(0, min(1, ((x - ax) * ex + (y - ay) * ey) / l2)) if l2 > 0 else 0
            qx, qy = ax + ex * u, ay + ey * u; rr = R + gr
            dx, dy = x - qx, y - qy; d2 = dx * dx + dy * dy
            if d2 >= rr * rr: continue
            d = max(math.sqrt(d2), 1e-6); dx /= d; dy /= d
            vn = vx * dx + vy * dy
            if vn < 0:
                vx -= (1 + e) * vn * dx; vy -= (1 + e) * vn * dy
                if -vn > 60 and t - last[pad] > 0.08: run.hits.append((t, pad)); last[pad] = t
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


def wall_touches(run):
    """Separate wall touches (steps in contact 0.08 s apart count once)."""
    n = 0; last = -1.0
    for w in run.walls:
        if w - last > 0.08: n += 1
        last = w
    return n


def candidates(pads, drop, beats, then, note, P):
    """Bars that put this note on the beat, keep earlier notes, and keep the marble off the walls until the next note
    (`then` beats later; None: until the run ends), best first."""
    s = simulate(pads, drop, P, 90, 2600)
    g = BEAT / 2; tl = s.hits[-1][0] if s.hits else 0
    ts = round((tl + beats * BEAT) / g) * g
    if ts > s.duration - 0.05: return []
    p = s.position(ts); a0 = s.position(ts - 0.012); b0 = s.position(ts + 0.012)
    vx, vy = (b0[0] - a0[0]) / 0.024, (b0[1] - a0[1]) / 0.024; sp = math.hypot(vx, vy)
    out = []; m = len(s.hits); off = R + T / 2
    for deg in ANGLES:
        a = math.radians(deg); nx, ny = math.sin(a), -math.cos(a); vn = vx * nx + vy * ny
        if vn > -0.35 * sp: continue
        oy = vy - (1 + P["bar"]) * vn * ny
        fall = oy * BEAT + 0.5 * G * BEAT * BEAT             # how far it drops in a beat: rising high is allowed, not liked
        pad = dict(kind="bar", x=p[0] - nx * off, y=p[1] - ny * off, a=a, note=note)
        trial = simulate(pads + [pad], drop, P, 90, 2600) if then is not None else simulate(pads + [pad], drop, P)
        h2 = trial.hits
        if not (len(h2) == m + 1 and h2[m][1] == len(pads) and abs(h2[m][0] - ts) < 0.012): continue
        if not all(h2[k][1] == s.hits[k][1] and abs(h2[k][0] - s.hits[k][0]) < 1e-6 for k in range(m)): continue
        t1 = trial.duration if then is None else ts + then * BEAT
        if t1 > trial.duration - 0.05 and then is not None: continue
        if not trial.clear(ts, t1): continue
        x0, _, x1, _ = ends(pad)
        xs = [trial.position(ts + k * (t1 - ts) / 12)[0] for k in range(13)]
        score = max(abs(x - W / 2) for x in xs) + abs(deg) * 2 + (400 if min(x0, x1) < 0 or max(x0, x1) > W else 0) \
            + max(0, 40 - fall)
        out.append((score, pad))
    out.sort(key=lambda c: c[0])
    return [pad for _, pad in out]


def lay_out(melody, P, budget=4000):
    """The whole song, every note on the beat and the marble off the walls, stepping back when a note has nowhere to go.
    Returns (pads, drop, notes placed, candidate searches)."""
    drop = (200.0, 60.0)
    stack = []                                         # per note: remaining alternatives
    pads = []; evals = 0; best = []
    i = 0
    while i < len(melody):
        b, n = melody[i]; then = melody[i + 1][0] if i + 1 < len(melody) else None
        c = candidates(pads, drop, b, then, n, P); evals += 1
        if c:
            pads.append(c[0]); stack.append(c[1:]); i += 1
            if len(pads) > len(best): best = list(pads)
            continue
        while stack and not stack[-1]:                 # back to the latest note that still has another bar to try
            stack.pop(); pads.pop(); i -= 1
        if not stack or evals > budget: return best, drop, len(best), evals
        pads[-1] = stack[-1].pop(0)
    return pads, drop, len(pads), evals


def one(args):
    name, mel = args
    pads, drop, fails = build(mel, TODAY)
    today = simulate(pads, drop, TODAY)
    new, drop2, placed, evals = lay_out(mel, TODAY)
    after = simulate(new, drop2, TODAY)
    if [h[1] for h in after.hits] != list(range(len(mel))): placed = -len(after.hits)      # the played notes must be the melody
    return name, len(mel), len(mel) - len(fails), wall_touches(today), placed, wall_touches(after), evals


if __name__ == "__main__":
    only = set(sys.argv[1:])
    songs = [m for m in melodies() if not only or m[0] in only]
    total = [0, 0]; complete = 0
    with Pool(os.cpu_count()) as pool:
        for name, n, had, w0, placed, w1, evals in pool.imap_unordered(one, songs):
            total[0] += w0; total[1] += w1; complete += placed == n
            print(f"{name:32s} today {had:3d}/{n} notes, {w0:3d} wall touches | wall-aware {placed:3d}/{n} notes, {w1} wall touches, {evals} searches", flush=True)
    print(f"wall touches: today {total[0]}, wall-aware {total[1]}; complete songs {complete}/{len(songs)}")
