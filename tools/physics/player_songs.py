# Measures wall hits on songs built like a player builds them: python3 tools/physics/player_songs.py
import math, random
from sim import simulate, OLD, R
import sim

def path_at(pads, drop, P, t_target):
    """Where the marble is at time t (re-simulating; small and slow but fine here)."""
    x, y = drop; vx = vy = 0.0; t = 0.0; h = 1 / 240
    # reuse simulate by running to t_target: copy of the loop with early stop
    geo_hits, walls, dur = simulate(pads, drop, P, max_time=t_target)
    return dur

def position(pads, drop, P, t_target):
    # a tiny wrapper: run the sim and record the final position
    out = {}
    orig = sim.simulate
    import types
    W, G, Rr, T = sim.W, sim.G, sim.R, sim.T
    geo = []
    for j, p in enumerate(pads):
        if p["kind"] == "bar":
            hl = (sim.bar_len(p["note"]) - T) / 2; c, s = math.cos(p["a"]), math.sin(p["a"])
            geo.append((p["x"] - c * hl, p["y"] - s * hl, p["x"] + c * hl, p["y"] + s * hl, T / 2, P["bar"]))
        else:
            geo.append((p["x"], p["y"], p["x"], p["y"], sim.bump_r(p["note"]), P["bumper"]))
    x, y = drop; vx = vy = 0.0; t = 0.0; h = 1 / 240
    while t < t_target:
        vy += G * h; x += vx * h; y += vy * h; t += h; touching = False
        if x < Rr: x = Rr; vx = -vx * P["wall"] if vx < 0 else vx
        elif x > W - Rr: x = W - Rr; vx = -vx * P["wall"] if vx > 0 else vx
        for ax, ay, bx, by, gr, e in geo:
            ex, ey = bx - ax, by - ay; l2 = ex * ex + ey * ey
            u = max(0, min(1, ((x - ax) * ex + (y - ay) * ey) / l2)) if l2 > 0 else 0
            qx, qy = ax + ex * u, ay + ey * u; rr = Rr + gr; dx, dy = x - qx, y - qy; d2 = dx * dx + dy * dy
            if d2 >= rr * rr: continue
            d = max(math.sqrt(d2), 1e-6); dx /= d; dy /= d; vn = vx * dx + vy * dy
            if vn < 0:
                vx -= (1 + e) * vn * dx; vy -= (1 + e) * vn * dy
                if P["grip"] > 0 and -vn > 120:
                    tn = vx * -dy + vy * dx; vx -= P["grip"] * tn * -dy; vy -= P["grip"] * tn * dx
            x, y = qx + dx * rr, qy + dy * rr; touching = True
        if not touching: vx *= 1 - P["drag"] * h
    return x, y

def built_course(rng, P, pieces=8):
    """Built like a player does: run it, put the next piece where the marble is a little later, with a random tilt."""
    drop = (rng.uniform(200, 520), 60.0); pads = []
    t = 0.0
    for k in range(pieces):
        t += rng.uniform(0.35, 0.8)
        x, y = position(pads, drop, P, t)
        if not (30 < x < 690): break
        if rng.random() < 0.75:
            a = rng.uniform(-0.55, 0.55); off = R + 7
            pads.append(dict(kind="bar", x=x + math.sin(a) * off, y=y + math.cos(a) * off, a=a, note=rng.randint(0, 14)))
        else:
            n = rng.randint(0, 7); rr = sim.bump_r(n) + R
            pads.append(dict(kind="bumper", x=x + rng.uniform(-0.6, 0.6) * rr, y=y + rr * 0.8, a=0, note=n))
    return pads, drop

def score(P, n=250, seed=3):
    rng = random.Random(seed); Wt = Ht = touched = 0
    for _ in range(n):
        pads, drop = built_course(rng, P)
        hits, walls, _ = simulate(pads, drop, P)
        Wt += walls; Ht += len(hits); touched += walls > 0
    return dict(wall_hits=round(Wt / n, 2), notes=round(Ht / n, 2), songs_touching_wall=f"{100 * touched / n:.0f}%")

if __name__ == "__main__":
    for name, P in [("today", OLD),
                    ("soft walls+bounce", dict(OLD, wall=0.15, bar=0.35, bumper=0.65)),
                    ("+drag .8 grip .3", dict(OLD, wall=0.15, bar=0.35, bumper=0.65, drag=0.8, grip=0.3)),
                    ("drag 1.0 grip .3 b.6", dict(OLD, wall=0.15, bar=0.35, bumper=0.6, drag=1.0, grip=0.3)),
                    ("drag 1.2 grip .4", dict(OLD, wall=0.1, bar=0.32, bumper=0.6, drag=1.2, grip=0.4)),
                    ("SHIPPED", dict(OLD, wall=0.12, bar=0.35, bumper=0.6, drag=1.2, grip=0.4))]:
        print(f"{name:22}", score(P))
