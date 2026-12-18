"""A line-for-line port of Engine.simulate (bars and bumpers), with the knobs we might change."""
import math, random
W, G, R, T = 720.0, 1800.0, 14.0, 14.0
def bar_len(n): return 210 - 10 * n
def bump_r(n): return 46 - 4 * n

def simulate(pads, drop, P, max_time=30.0):
    geo = []
    for j, p in enumerate(pads):
        if p["kind"] == "bar":
            h = (bar_len(p["note"]) - T) / 2; c, s = math.cos(p["a"]), math.sin(p["a"])
            geo.append((p["x"] - c * h, p["y"] - s * h, p["x"] + c * h, p["y"] + s * h, T / 2, P["bar"], j))
        else:
            geo.append((p["x"], p["y"], p["x"], p["y"], bump_r(p["note"]), P["bumper"], j))
    low = max([p["y"] for p in pads] + [drop[1]]) + 500
    x, y = drop; vx = vy = 0.0; t = 0.0; h = 1 / 240; calm = 0.0
    last = [-1.0] * len(pads); hits = []; walls = 0; wall_last = -1.0
    while t < max_time:
        vy += G * h
        x += vx * h; y += vy * h; t += h
        touching = False
        if x < R:
            x = R
            if vx < 0:
                if -vx > 60 and t - wall_last > 0.08: walls += 1; wall_last = t
                vx *= -P["wall"]
        elif x > W - R:
            x = W - R
            if vx > 0:
                if vx > 60 and t - wall_last > 0.08: walls += 1; wall_last = t
                vx *= -P["wall"]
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
                if P["grip"] > 0 and -vn > 120:                       # rolling grip on real impacts only (not while resting on a slope)
                    tn = vx * -dy + vy * dx
                    vx -= P["grip"] * tn * -dy; vy -= P["grip"] * tn * dx
                if -vn > 60 and t - last[pad] > 0.08: hits.append((t, pad)); last[pad] = t
            x, y = qx + dx * rr, qy + dy * rr; touching = True
        if not touching: vx *= 1 - P["drag"] * h
        if y > low: break
        if vx * vx + vy * vy < 500:
            calm += h
            if calm > 1: break
        else: calm = 0
    return hits, walls, t

def random_course(rng):
    """What a child might build: a drop near the top, then 6-10 pieces going down, roughly under each other."""
    drop = (rng.uniform(150, 570), 60.0)
    pads, x, y = [], drop[0], 60.0
    for k in range(rng.randint(6, 10)):
        y += rng.uniform(110, 200); x = min(640, max(80, x + rng.uniform(-170, 170)))
        if rng.random() < 0.72:
            pads.append(dict(kind="bar", x=x, y=y, a=rng.uniform(-0.6, 0.6), note=rng.randint(0, 14)))
        else:
            pads.append(dict(kind="bumper", x=x, y=y, a=0, note=rng.randint(0, 7)))
    return pads, drop

def score(P, n=400, seed=1):
    rng = random.Random(seed); W_, H_, songs_with_wall = 0, 0, 0
    for _ in range(n):
        pads, drop = random_course(rng)
        hits, walls, _ = simulate(pads, drop, P)
        W_ += walls; H_ += len(hits); songs_with_wall += walls > 0
    return dict(wall_hits_per_song=round(W_ / n, 2), pad_notes_per_song=round(H_ / n, 2), songs_touching_a_wall=f"{100 * songs_with_wall / n:.0f}%")

OLD = dict(bar=0.45, bumper=0.9, wall=0.6, drag=0.0, grip=0.0)
if __name__ == "__main__":
    print("today   ", score(OLD))
    for name, P in [("soft walls", dict(OLD, wall=0.15)),
                    ("+ softer bounce", dict(OLD, wall=0.15, bar=0.35, bumper=0.65)),
                    ("+ drag 0.6", dict(OLD, wall=0.15, bar=0.35, bumper=0.65, drag=0.6)),
                    ("+ grip 0.25", dict(OLD, wall=0.15, bar=0.35, bumper=0.65, drag=0.6, grip=0.25)),
                    ("drag 1.0 grip .3", dict(OLD, wall=0.15, bar=0.35, bumper=0.6, drag=1.0, grip=0.3))]:
        print(f"{name:16}", score(P))
