"""The marble designs, used by render_marbles.py. Each entry: id -> (gloss kind, function returning (rgb, mask)).

Glass marbles are drawn by sending rays through the inside (`glass_body` with a field of colour and density); painted
balls by colouring their surface (`solid_body`). Pictures on the front (faces, the 8, a heart) are drawn flat with
Pillow and laid on the ball (`decal`).
"""
import math, os
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from render_marbles import (solid_body, glass_body, rot, fbm, noise, hexc, mix, smooth, ramp)

FONT = os.path.join(os.path.dirname(__file__), "..", "art", "fonts", "LuckiestGuy-Regular.ttf")

def ang(a, b):
    return np.arctan2(b, a)

def length(*v):
    return np.sqrt(sum(c * c for c in v))

def hash3(ix, iy, iz):
    h = (ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791)
    return (h % 10007) / 10007.0

def specks(x, y, z, scale, amount, size=0.18, seed=0):
    """Small round flecks scattered in 3D (1 inside a fleck, 0 elsewhere): glitter, stars, snow, sprinkles."""
    gx, gy, gz = x * scale + seed, y * scale + seed * 1.7, z * scale - seed
    ix, iy, iz = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64), np.floor(gz).astype(np.int64)
    h = hash3(ix, iy, iz)
    cx, cy, cz = hash3(ix + 5, iy, iz), hash3(ix, iy + 9, iz), hash3(ix, iy, iz + 13)
    d = length(gx - ix - 0.2 - 0.6 * cx, gy - iy - 0.2 - 0.6 * cy, gz - iz - 0.2 - 0.6 * cz)
    return (h < amount) * smooth(size, size * 0.5, d), h

# ----- decals: flat pictures laid on the front of the ball -----

_decals = {}

def decal(name, draw_fn, x, y, z, half=0.75, res=1024, R=None):
    """A Pillow drawing (RGBA, res x res, covering [-half, half] of the ball's face) sampled at the ball's front."""
    if name not in _decals:
        img = Image.new("RGBA", (res, res), (0, 0, 0, 0))
        draw_fn(ImageDraw.Draw(img), res)
        _decals[name] = np.asarray(img).astype(float) / 255
    a = _decals[name]
    u = ((x / half + 1) / 2 * (res - 1)).round().astype(int)
    v = ((1 - (y / half + 1) / 2) * (res - 1)).round().astype(int)
    ok = (u >= 0) & (u < res) & (v >= 0) & (v < res) & (z > 0)
    u, v = np.clip(u, 0, res - 1), np.clip(v, 0, res - 1)
    s = a[v, u]
    alpha = s[..., 3] * ok
    return s[..., :3], alpha

def P(res, x, y):
    """Decal coordinates (-1..1, y up) to pixels."""
    return ((x + 1) / 2 * res, (1 - y) / 2 * res)

def ell(d, res, cx, cy, rx, ry, fill):
    x0, y0 = P(res, cx - rx, cy + ry); x1, y1 = P(res, cx + rx, cy - ry)
    d.ellipse([x0, y0, x1, y1], fill=fill)

def poly(d, res, pts, fill):
    d.polygon([P(res, px, py) for px, py in pts], fill=fill)

# ----- glass insides -----

def vanes(colours, width=0.035, twist=1.2, reach=0.62):
    """Cat's-eye vanes: thin twisted blades crossing at the centre, in clear glass."""
    cols = [hexc(c) for c in colours]
    def f(x, y, z):
        r = np.sqrt(x * x + z * z) + 1e-6
        th = ang(x, z) - twist * y
        rgb = np.zeros(x.shape + (3,)); dens = np.zeros(x.shape)
        for k in range(4):
            phi = k * math.pi / 4
            dist = np.abs(np.sin(th - phi)) * r
            blade = smooth(width, width * 0.4, dist) * smooth(reach, reach * 0.8, length(r, y * 0.75))
            rgb += cols[k % len(cols)] * blade[..., None]
            dens += blade * 14
        w = np.maximum(dens[..., None] / 14, 1e-6)
        return rgb / w, dens
    return f

def ribbons(colours, count=3, twist=2.0, thick=0.2, wobble=0.35, core=0.0, seed=0.0, reach=0.9, strength=8):
    """Twisted ribbons wound through the marble, like a swirl marble."""
    cols = [hexc(c) for c in colours]
    def f(x, y, z):
        r = length(x, y, z)
        th = ang(x, z) + twist * y + wobble * fbm(x * 1.3 + seed, y * 1.3, z * 1.3, 3)
        rgb = np.zeros(x.shape + (3,)); dens = np.zeros(x.shape)
        for k in range(count):
            phi = k * 2 * math.pi / count
            s = np.cos(th - phi)
            band = smooth(1 - thick, 1 - thick * 0.3, s) * smooth(reach, reach - 0.2, r) * smooth(core, core + 0.12, np.sqrt(x * x + z * z))
            rgb += cols[k % len(cols)] * band[..., None]
            dens += band * strength
        w = np.maximum(dens[..., None] / strength, 1e-6)
        return rgb / w, dens
    return f

def helix(colour, turns=1.2, thick=0.12, radius=0.38):
    """One ribbon spiralling round the middle (the classic marble's twist)."""
    c = hexc(colour)
    def f(x, y, z):
        th = ang(x, z) - turns * math.pi * y
        r = np.sqrt(x * x + z * z)
        d = length(np.cos(th) * r - radius, np.sin(th) * r * 0.6)
        band = smooth(thick, thick * 0.4, d) * smooth(0.85, 0.65, np.abs(y))
        return np.zeros(x.shape + (3,)) + c, band * 10
    return f

def clouds(colour, amount=0.5, scale=2.2, seed=0.0, cut=0.15):
    c = hexc(colour)
    def f(x, y, z):
        n = fbm(x * scale + seed, y * scale * 0.7, z * scale, 4)
        dens = np.clip(n - cut, 0, 1) * amount * 4 * smooth(0.98, 0.75, length(x, y, z))
        return np.zeros(x.shape + (3,)) + c, dens
    return f

def combine(*fields):
    def f(x, y, z):
        rgb = np.zeros(x.shape + (3,)); dens = np.zeros(x.shape)
        for g in fields:
            c, d = g(x, y, z)
            rgb += c * d[..., None]; dens += d
        return rgb / np.maximum(dens[..., None], 1e-6), dens
    return f

def flecks(colours, scale=9, amount=0.25, size=0.2, seed=0, strength=40):
    cols = [hexc(c) for c in colours]
    def f(x, y, z):
        m, h = specks(x, y, z, scale, amount, size, seed)
        inside = smooth(0.97, 0.85, length(x, y, z))
        rgb = np.zeros(x.shape + (3,))
        for i, c in enumerate(cols):
            sel = (h * 977 % 1 * len(cols)).astype(int) == i
            rgb += sel[..., None] * c
        return rgb, m * inside * strength
    return f

def shape_field(inside_fn, colour_fn, strength=30, soft=0.03):
    """A solid shape floating in the glass: inside_fn gives a signed distance (negative inside)."""
    def f(x, y, z):
        d = inside_fn(x, y, z)
        m = smooth(soft, -soft, d)
        return colour_fn(x, y, z), m * strength
    return f

# ----- the designs -----

def g_classic():
    return glass_body(combine(helix("#ffffff", 1.6, 0.06, 0.34), helix("#bfe0ff", 1.6, 0.045, -0.34)), "#6fa8f5", rot(0, 0, 25), clarity=0.8, steps=80)

def g_mint():
    return glass_body(ribbons(["#ffffff", "#b9f6ca", "#ffffff"], count=3, twist=1.8, thick=0.07, wobble=0.3, seed=3, strength=3.5, reach=0.82),
                      "#2fae84", rot(0, 0, -20), clarity=0.7, steps=80)

def g_sunny():
    return glass_body(ribbons(["#ff6f00", "#ffffff", "#ff8f00"], count=3, twist=2.0, thick=0.07, wobble=0.25, strength=3.5, reach=0.82),
                      "#ffc107", rot(0, 0, 20), clarity=0.75, steps=80)

def g_ocean():
    return glass_body(ribbons(["#ffffff", "#4dd0e1", "#ffffff", "#80deea"], count=4, twist=2.4, thick=0.07, wobble=0.45, seed=2, strength=3.5, reach=0.82),
                      "#0d47a1", rot(0, 0, -15), clarity=0.6, steps=80)

def g_sunset():
    def f(x, y, z):
        t = np.clip(0.5 - y * 0.55 + 0.12 * fbm(x * 2, y * 2, z * 2, 3), 0, 1)
        c = ramp([(0, "#ffe082"), (0.35, "#ff8a65"), (0.65, "#ec407a"), (1, "#6a1b9a")], t)
        return c, np.zeros_like(x) + 2.2 * smooth(0.98, 0.8, length(x, y, z))
    return glass_body(combine(f, helix("#fff3e0", 0.8, 0.07, 0.45)), "#ff7043", rot(0, 0, 10), clarity=0.6)

def g_ruby():
    return glass_body(combine(flecks(["#ffd6dc", "#ffffff", "#ff8fa3"], 11, 0.3, 0.16, 4, 60), clouds("#ff4d6d", 0.2, 2.5, cut=0.1)), "#b0002a", clarity=0.45)

def g_galaxy():
    def neb(x, y, z):
        n = fbm(x * 2 + 1, y * 2, z * 2, 5)
        t = np.clip(0.5 + n, 0, 1)
        c = ramp([(0, "#311b92"), (0.4, "#7b1fa2"), (0.65, "#ec407a"), (0.85, "#4fc3f7"), (1, "#ffffff")], t)
        d = np.clip(n + 0.1, 0, 1) * 3 * smooth(0.95, 0.7, length(x, y, z)) * smooth(0.5, 0.1, np.abs(y + 0.3 * x))
        return c, d
    return glass_body(combine(neb, flecks(["#ffffff", "#bbdefb", "#fff9c4"], 14, 0.35, 0.12, 8, 80)), "#0b0a2a", rot(0, 0, 0), clarity=0.25)

def g_rainbow():
    return glass_body(ribbons(["#e53935", "#fb8c00", "#fdd835", "#43a047", "#1e88e5", "#8e24aa"], count=6, twist=1.6, thick=0.06, wobble=0.15, strength=4, reach=0.84),
                      "#e8f4ff", rot(0, 0, 20), clarity=0.9)

def star_sdf(x, y, z, r=0.5, thick=0.1):
    a = ang(x, y) + math.pi / 2
    k = (np.cos(5 * a) * 0.5 + 0.5)
    rr = r * (0.48 + 0.52 * k ** 1.6)
    return np.maximum(np.sqrt(x * x + y * y) - rr, np.abs(z) - thick * (1 - np.sqrt(x * x + y * y) / (r + 1e-6)) - 0.02)

def g_gold():
    star = shape_field(lambda x, y, z: star_sdf(x, y, z, 0.5, 0.14),
                       lambda x, y, z: ramp([(0, "#ffb300"), (1, "#fff59d")], np.clip(0.5 + y + 0.3 * z, 0, 1)), 40, 0.02)
    return glass_body(combine(star, flecks(["#ffe082", "#ffffff"], 12, 0.3, 0.14, 2, 50)), "#c77800", clarity=0.6)

def s_pumpkin(x, y, z):
    a = ang(x, z)
    rib = 0.5 + 0.5 * np.cos(a * 10)
    base = ramp([(0, "#c43e00"), (0.6, "#f57c00"), (1, "#ffa726")], np.clip(rib * 0.8 + 0.1 * noise(x * 5, y * 5, z * 5) + 0.15, 0, 1))
    base = base * (0.75 + 0.25 * rib ** 0.5)[..., None]
    stem = smooth(0.92, 0.95, y) * smooth(0.2, 0.1, np.sqrt(x * x + z * z))
    base = mix(base, hexc("#5d4037"), stem)
    def draw(d, n):
        glow = (255, 214, 64, 255)
        poly(d, n, [(-0.5, 0.25), (-0.18, 0.25), (-0.34, 0.55)], glow)
        poly(d, n, [(0.18, 0.25), (0.5, 0.25), (0.34, 0.55)], glow)
        poly(d, n, [(-0.08, 0.02), (0.08, 0.02), (0, 0.18)], glow)
        pts = [(-0.62, -0.15), (-0.45, -0.25), (-0.36, -0.15), (-0.24, -0.27), (-0.12, -0.15), (0, -0.28), (0.12, -0.15),
               (0.24, -0.27), (0.36, -0.15), (0.45, -0.25), (0.62, -0.15), (0.45, -0.5), (0.2, -0.38), (0.05, -0.55),
               (-0.1, -0.4), (-0.3, -0.56), (-0.45, -0.45)]
        poly(d, n, pts, glow)
    c, a2 = decal("pumpkin", draw, x, y, z, 0.8)
    return mix(base, c, a2)

MAPLE = [(0, 1.0), (0.12, 0.72), (0.3, 0.8), (0.25, 0.5), (0.55, 0.62), (0.5, 0.45), (0.82, 0.5), (0.7, 0.3), (0.78, 0.22), (0.5, 0.1),
         (0.6, -0.08), (0.36, -0.02), (0.3, -0.2), (0.12, -0.08), (0.06, -0.3), (0.0, -0.12)]

def maple(d, n, cx, cy, s, fill):
    half = [(cx + s * px, cy + s * py) for px, py in MAPLE]
    pts = half + [(cx - s * px, cy + s * py) for px, py in reversed(MAPLE[1:-1])]
    poly(d, n, pts, fill)
    vein = (150, 30, 20, 255)
    d.line([P(n, cx, cy - s * 0.55), P(n, cx, cy + s * 0.9)], fill=vein, width=int(n * 0.012))
    for sx in (-1, 1):
        d.line([P(n, cx, cy + s * 0.05), P(n, cx + sx * s * 0.65, cy + s * 0.45)], fill=vein, width=int(n * 0.008))
        d.line([P(n, cx, cy - s * 0.05), P(n, cx + sx * s * 0.45, cy - s * 0.02)], fill=vein, width=int(n * 0.008))

def g_leaf():
    rib = ribbons(["#ffcc80", "#ffe0b2"], count=2, twist=1.6, thick=0.05, wobble=0.3, seed=5, strength=2.5, reach=0.85)
    def leaf(x, y, z):
        def draw(d, n): maple(d, n, 0, -0.05, 0.62, (211, 47, 47, 255))
        c, a = decal("maple", draw, x, y, z * 0 + 1, 0.62)
        return c, a * smooth(0.07, 0.035, np.abs(z)) * 60
    return glass_body(combine(rib, leaf), "#ff8f00", clarity=0.6)

def g_snowglobe():
    def scene(x, y, z):
        r = length(x, y, z)
        ground = smooth(-0.42, -0.5, y + 0.04 * noise(x * 4, 0, z * 4)) * smooth(0.95, 0.85, r)
        tree_r = np.sqrt(x * x + z * z)
        cone = (y > -0.45) & (y < 0.3) & (tree_r < (0.3 - y) * 0.38)
        trunk = (y > -0.55) & (y <= -0.45) & (tree_r < 0.05)
        snow, _ = specks(x, y, z, 10, 0.4, 0.12, 3)
        rgb = np.zeros(x.shape + (3,)) + hexc("#ffffff")
        rgb = np.where(cone[..., None], hexc("#1b5e20") * (0.8 + 0.3 * (0.5 + 0.5 * np.cos(ang(x, z) * 6 + y * 20)))[..., None], rgb)
        rgb = np.where(trunk[..., None], hexc("#5d4037"), rgb)
        topstar = smooth(0.06, 0.03, length(x, y - 0.33, z))
        rgb = mix(rgb, hexc("#ffd54f"), topstar)
        dens = ground * 30 + cone * 30 + trunk * 30 + snow * 20 * smooth(0.95, 0.85, r) + topstar * 40
        return rgb, dens
    return glass_body(scene, "#9ccaf0", clarity=0.85)

def g_fireworks():
    def burst(cx, cy, cz, colour, rays=14, size=0.32):
        c = hexc(colour)
        def f(x, y, z):
            dx, dy, dz = x - cx, y - cy, z - cz
            r = length(dx, dy, dz) + 1e-6
            a1 = ang(dx, dy); a2 = np.arccos(np.clip(dz / r, -1, 1))
            ray = smooth(0.82, 0.98, np.cos(a1 * rays)) * smooth(0.8, 0.95, np.cos(a2 * rays * 0.6) ** 2)
            dens = ray * smooth(size, size * 0.7, r) * smooth(0.02, 0.08, r) * 30 + smooth(size * 0.15, 0, r) * 30
            return np.zeros(x.shape + (3,)) + c, dens
        return f
    return glass_body(combine(burst(-0.25, 0.25, 0.1, "#ff5252"), burst(0.3, 0.1, -0.1, "#ffd740"), burst(-0.05, -0.35, 0.05, "#40c4ff", 12, 0.28),
                              flecks(["#ffffff"], 13, 0.2, 0.1, 6, 60)), "#0d1442", clarity=0.2)

def heart_sdf(x, y, z, s=0.55):
    x, y, z = x / s, y / s + 0.1, z / s
    a = x * x + 2.25 * z * z + y * y - 1
    return (a ** 3 - x * x * y ** 3 - 0.1125 * z * z * y ** 3) * 0.25

def g_sweetheart():
    heart = shape_field(lambda x, y, z: heart_sdf(x, y, z, 0.38), lambda x, y, z: ramp([(0, "#b71c1c"), (1, "#ff5252")], np.clip(0.5 + y + z * 0.5, 0, 1)), 40, 0.01)
    return glass_body(combine(heart, flecks(["#ffffff", "#ffcdd2"], 11, 0.25, 0.12, 9, 40)), "#f48fb1", clarity=0.75)

def g_clover():
    def leaf(x, y, z):
        def draw(d, n):
            g = (46, 160, 67, 255)
            d.line([P(n, 0, 0), P(n, 0.16, -0.78)], fill=(30, 110, 45, 255), width=int(n * 0.035))
            for k in range(4):
                a = k * math.pi / 2 + math.pi / 4
                ux, uy, vx, vy = math.cos(a), math.sin(a), -math.sin(a), math.cos(a)
                for side in (-1, 1):
                    cx, cy = ux * 0.3 + vx * side * 0.13, uy * 0.3 + vy * side * 0.13
                    ell(d, n, cx, cy, 0.17, 0.17, g)
                poly(d, n, [(0, 0), (ux * 0.3 + vx * 0.27, uy * 0.3 + vy * 0.27), (ux * 0.3 - vx * 0.27, uy * 0.3 - vy * 0.27)], g)
                d.line([P(n, ux * 0.04, uy * 0.04), P(n, ux * 0.42, uy * 0.42)], fill=(120, 200, 120, 255), width=int(n * 0.008))
        c, a = decal("clover", draw, x, y, z * 0 + 1, 0.85)
        return c, a * smooth(0.08, 0.04, np.abs(z)) * 40
    return glass_body(combine(leaf, flecks(["#fff59d"], 12, 0.2, 0.12, 1, 40)), "#a5d6a7", clarity=0.85)

def s_easteregg(x, y, z):
    t = y * 3.2
    bands = np.floor(t + 10).astype(int) % 4
    cols = [hexc(c) for c in ("#f8bbd0", "#b3e5fc", "#fff59d", "#c8e6c9")]
    col = np.zeros(x.shape + (3,))
    for i, c in enumerate(cols):
        col += (bands == i)[..., None] * c
    zig = np.abs(((t + 0.5) % 1) - 0.5) - 0.08 * np.abs(np.sin(ang(x, z) * 8))
    col = mix(col, hexc("#ffffff"), smooth(0.05, 0.03, np.abs(zig - 0.25)))
    dots, _ = specks(x, y, z, 7, 0.5, 0.22, 3)
    col = mix(col, hexc("#ce93d8"), dots * (bands % 2 == 0))
    return col

def g_marigold():
    def flower(x, y, z):
        def draw(d, n):
            rings = [(0.62, 18, (191, 54, 12)), (0.54, 16, (230, 81, 0)), (0.45, 14, (245, 124, 0)), (0.35, 12, (255, 152, 0)),
                     (0.25, 10, (255, 179, 0)), (0.15, 8, (255, 202, 40))]
            for j, (rr, cnt, c) in enumerate(rings):
                for k in range(cnt):
                    a = (k + 0.5 * j) * 2 * math.pi / cnt
                    pw = rr * 0.34
                    img = Image.new("RGBA", (n, n), (0, 0, 0, 0)); dd = ImageDraw.Draw(img)
                    ell(dd, n, 0, rr * 0.62, pw * 0.55, rr * 0.42, (*c, 255))
                    ell(dd, n, 0, rr * 0.7, pw * 0.3, rr * 0.25, (min(255, c[0] + 30), min(255, c[1] + 40), min(255, c[2] + 30), 255))
                    img = img.rotate(math.degrees(a), resample=Image.BICUBIC)
                    d._image.alpha_composite(img)
            ell(d, n, 0, 0, 0.09, 0.09, (120, 60, 0, 255))
        c, a = decal("marigold", draw, x, y, z * 0 + 1, 0.7)
        return c, a * smooth(0.07, 0.035, np.abs(z)) * 60
    return glass_body(combine(flower, flecks(["#ffcc80", "#ff80ab"], 12, 0.2, 0.1, 3, 30)), "#4a148c", clarity=0.4)

def g_catseye():
    return glass_body(vanes(["#1565c0", "#ffffff", "#1565c0", "#ffb300"], width=0.018, twist=1.0, reach=0.5), "#d8ecff", rot(0, 0, 18), clarity=0.95, steps=96)

def g_emerald():
    return glass_body(ribbons(["#e8fff1", "#69f0ae", "#ffffff", "#00e676"], count=4, twist=2.0, thick=0.06, wobble=0.25, strength=3.5, reach=0.82),
                      "#007a3d", rot(0, 0, 25), clarity=0.6, steps=80)

def g_amber():
    return glass_body(ribbons(["#fff8e1", "#ffd180", "#ffffff", "#ffab40"], count=4, twist=2.0, thick=0.06, wobble=0.25, seed=4, strength=3.5, reach=0.82),
                      "#a84a00", rot(0, 0, -25), clarity=0.6, steps=80)

def g_bubble():
    def bubbles(x, y, z):
        gx, gy, gz = x * 4, y * 4, z * 4
        ix, iy, iz = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64), np.floor(gz).astype(np.int64)
        h = hash3(ix, iy, iz)
        rad = 0.12 + 0.22 * hash3(ix + 3, iy + 1, iz)
        cx, cy, cz = 0.3 + 0.4 * hash3(ix + 5, iy, iz), 0.3 + 0.4 * hash3(ix, iy + 9, iz), 0.3 + 0.4 * hash3(ix, iy, iz + 13)
        d = length(gx - ix - cx, gy - iy - cy, gz - iz - cz)
        shell = (h < 0.3) * smooth(0.035, 0.0, np.abs(d - rad)) * smooth(0.95, 0.8, length(x, y, z))
        return np.zeros(x.shape + (3,)) + hexc("#ffffff"), shell * 14
    return glass_body(combine(bubbles, clouds("#b3e5fc", 0.06, 2, cut=0.3)), "#4fc3f7", clarity=0.9)

def s_saturn_inside():
    def planet(x, y, z):
        R = rot(0, 0, -20)
        px, py, pz = R[0, 0] * x + R[0, 1] * y, R[1, 0] * x + R[1, 1] * y, z
        r = length(px, py, pz)
        band = ramp([(0, "#c8a46a"), (0.3, "#e9d3a5"), (0.5, "#b8874a"), (0.7, "#f1e0b8"), (1, "#a8783c")],
                    np.clip(0.5 + 0.5 * np.sin(py * 14 + 0.6 * noise(px * 3, py * 3, pz * 3)), 0, 1))
        ball = smooth(0.02, -0.02, r - 0.38)
        ring_r = np.sqrt(px * px + (pz) ** 2 * 1.0)
        tilt_y = py - 0.3 * pz
        ring = smooth(0.02, 0.0, np.abs(tilt_y)) * smooth(0.48, 0.5, ring_r) * smooth(0.78, 0.74, ring_r) * (r > 0.37)
        ringcol = ramp([(0, "#e0c48c"), (0.5, "#fff3d6"), (1, "#b08a52")], np.clip((ring_r - 0.5) / 0.28, 0, 1))
        rgb = np.where((ring > ball)[..., None], ringcol, band)
        return rgb, np.maximum(ball, ring) * 45
    return glass_body(combine(planet, flecks(["#ffffff"], 14, 0.2, 0.1, 5, 30)), "#10123a", clarity=0.25)

def s_moon(x, y, z):
    base = ramp([(0, "#8e8e93"), (0.5, "#c7c7cc"), (1, "#e5e5ea")], np.clip(0.55 + 0.6 * fbm(x * 2, y * 2, z * 2, 4), 0, 1))
    mare = smooth(0.1, 0.25, fbm(x * 1.3 + 4, y * 1.3, z * 1.3, 3))
    base = mix(base, hexc("#77777e"), mare * 0.6)
    col = base
    for scale, amount, seed in ((3.5, 0.5, 1), (7, 0.5, 2), (13, 0.45, 3)):
        gx, gy, gz = x * scale + seed, y * scale, z * scale
        ix, iy, iz = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64), np.floor(gz).astype(np.int64)
        h = hash3(ix, iy, iz)
        cx, cy, cz = 0.3 + 0.4 * hash3(ix + 5, iy, iz), 0.3 + 0.4 * hash3(ix, iy + 9, iz), 0.3 + 0.4 * hash3(ix, iy, iz + 13)
        rad = 0.18 + 0.15 * hash3(ix + 2, iy, iz)
        d = length(gx - ix - cx, gy - iy - cy, gz - iz - cz) / rad
        on = h < amount
        floor_ = smooth(0.85, 0.7, d) * on
        rim = smooth(0.7, 0.9, d) * smooth(1.15, 0.95, d) * on
        col = col * (1 - 0.22 * floor_)[..., None] + 0.12 * rim[..., None]
    return col

def s_sun(x, y, z):
    n = fbm(x * 3, y * 3, z * 3, 5)
    cells = np.abs(noise(x * 9, y * 9, z * 9))
    t = np.clip(0.55 + n * 0.8 - cells * 0.3, 0, 1)
    return ramp([(0, "#bf360c"), (0.35, "#f4511e"), (0.6, "#ff9800"), (0.85, "#ffd54f"), (1, "#fffde7")], t) * 1.08

def s_tennis(x, y, z):
    fuzz = noise(x * 80, y * 80, z * 80) * 0.5 + noise(x * 30, y * 30, z * 30) * 0.5
    base = ramp([(0, "#c6d61e"), (1, "#e8f55a")], np.clip(0.5 + 0.5 * fuzz, 0, 1))
    a = ang(x, z)
    curve = y - 0.62 * np.sin(2 * a) * np.sqrt(np.clip(1 - y * y, 0, 1)) ** 0
    seam = smooth(0.05, 0.03, np.abs(y - 0.55 * np.sin(2 * a)))
    return mix(base, hexc("#fbfbf5"), seam)

def s_eightball(x, y, z):
    col = np.zeros(x.shape + (3,)) + hexc("#111216")
    def draw(d, n):
        ell(d, n, 0, 0, 0.5, 0.5, (250, 250, 245, 255))
        f = ImageFont.truetype(FONT, int(n * 0.42))
        b = d.textbbox((0, 0), "8", font=f)
        w, h = b[2] - b[0], b[3] - b[1]
        d.text((n / 2 - w / 2 - b[0], n / 2 - h / 2 - b[1]), "8", font=f, fill=(17, 18, 22, 255))
    c, a = decal("eight", draw, x, y, z, 0.8)
    return mix(col, c, a)

def s_lollipop(x, y, z):
    a = ang(x, y)
    r = np.sqrt(x * x + y * y)
    t = (a / (2 * math.pi) * 6 + r * 5) % 6
    cols = [hexc(c) for c in ("#e53935", "#ffffff", "#fdd835", "#ffffff", "#1e88e5", "#ffffff")]
    col = np.zeros(x.shape + (3,))
    idx = np.floor(t).astype(int) % 6
    for i, c in enumerate(cols):
        col += (idx == i)[..., None] * c
    back = z < 0
    return np.where(back[..., None], hexc("#f06292"), col)

def s_gumball(x, y, z):
    """Bubblegum pink with white candy dots, under a glossy shell."""
    col = ramp([(0, "#e0357a"), (1, "#ff77aa")], np.clip(0.55 + 0.3 * noise(x * 2, y * 2, z * 2), 0, 1))
    p = np.stack([x, y, z], -1)
    dots = np.zeros_like(x)
    pts = np.concatenate([_ICO, _DOD], 0)                    # 32 evenly spread dots
    for v in pts:
        d = np.sqrt(np.clip(2 - 2 * (p @ v), 0, 4))
        dots = np.maximum(dots, smooth(0.2, 0.18, d))
    return mix(col, hexc("#fff6fa"), dots)

def s_peppermint(x, y, z):
    a = ang(x, y)
    stripe = 0.5 + 0.5 * np.cos(a * 8 + np.sqrt(x * x + y * y) * 2.5)
    col = mix(hexc("#fdfdfd"), hexc("#d50000"), smooth(0.45, 0.55, stripe))
    centre = smooth(0.14, 0.12, np.sqrt(x * x + y * y))
    return mix(col, hexc("#fdfdfd"), centre)

def s_sprinkles(x, y, z):
    """Pink frosting covered in big, bright sprinkles."""
    base = ramp([(0, "#f48fb1"), (1, "#ffc1d9")], np.clip(0.5 + 0.3 * noise(x * 4, y * 4, z * 4), 0, 1))
    cols = [hexc(c) for c in ("#ffffff", "#ffd600", "#2196f3", "#4caf50", "#9c27b0", "#ff5722", "#00bcd4")]
    col = base
    for k in range(4):
        gx, gy, gz = x * 3.6 + k * 3.1, y * 3.6 + k * 1.7, z * 3.6 - k * 2.3
        ix, iy, iz = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64), np.floor(gz).astype(np.int64)
        h = hash3(ix, iy, iz)
        th = hash3(ix + 7, iy, iz) * math.pi
        cx, cy, cz = 0.35 + 0.3 * hash3(ix + 2, iy, iz), 0.35 + 0.3 * hash3(ix, iy + 2, iz), 0.35 + 0.3 * hash3(ix, iy, iz + 2)
        dx, dy, dz = gx - ix - cx, gy - iy - cy, gz - iz - cz
        along = dx * np.cos(th) + dy * np.sin(th)
        across = length(dx - along * np.cos(th), dy - along * np.sin(th))      # through the cell's depth: always meets the surface
        rod = smooth(0.075, 0.06, across) * smooth(0.27, 0.24, np.abs(along)) * (h < 0.6)
        pick = (hash3(ix, iy + 3, iz) * len(cols)).astype(int) % len(cols)
        rc = np.zeros(x.shape + (3,))
        for i, c in enumerate(cols):
            rc += (pick == i)[..., None] * c
        shade = 0.85 + 0.15 * smooth(0.075, 0.0, across)          # rounded rods: lighter along the middle
        col = mix(col, rc * shade[..., None], rod)
    return col

_FACETS = np.random.RandomState(5).normal(size=(42, 3)); _FACETS /= np.linalg.norm(_FACETS, axis=1, keepdims=True)

def gem(light, dark, sparkle="#ffffff"):
    """A brilliant-cut stone seen from the top: an octagonal table, star facets, kites and girdle facets."""
    L, D, S = hexc(light), hexc(dark), hexc(sparkle)
    def f(x, y, z):
        r = np.sqrt(x * x + y * y); a = (ang(x, y) + 2 * math.pi) % (2 * math.pi)
        sector = a / (2 * math.pi / 16)
        si = np.floor(sector).astype(int); sf = sector - si
        octa = r * np.cos((a % (math.pi / 4)) - math.pi / 8) / math.cos(math.pi / 8)       # octagon "radius"
        ring = np.where(octa < 0.36, 0, np.where(r < 0.62 + 0.06 * np.abs(sf - 0.5) * 2, 1, np.where(r < 0.84, 2, 3)))
        tri = (sf > (r - 0.36) / 0.5).astype(int)
        idx = ring * 40 + si * 2 + tri
        shade = (np.sin(idx * 12.9898 + 4.1) * 43758.5453) % 1
        shade = np.where(ring == 0, 0.62, shade)
        col = mix(D, L, shade ** 1.2)
        # facet edges: the table, the rings and the radial lines between sectors
        e1 = smooth(0.012, 0.004, np.abs(octa - 0.36))
        e2 = smooth(0.012, 0.004, np.abs(r - 0.84)) * (ring > 0)
        e3 = smooth(0.02, 0.006, np.minimum(sf, 1 - sf) * r * 0.4) * (ring > 0)
        e4 = smooth(0.02, 0.006, np.abs(sf - (r - 0.36) / 0.5) * r * 0.4) * (ring == 1)
        edges = np.clip(e1 + e2 + e3 + e4, 0, 1)
        col = mix(col, mix(L, S, 0.6), edges * 0.7)
        glint = (np.sin(idx * 78.233) * 12345.678) % 1 > 0.86
        col = mix(col, S, glint * 0.75)
        return col
    return f

def s_opal(x, y, z):
    base = ramp([(0, "#dfe6f2"), (1, "#fbfcff")], np.clip(0.5 + 0.5 * noise(x * 1.5, y * 1.5, z * 1.5), 0, 1))
    n = fbm(x * 1.8, y * 1.8, z * 1.8, 3)
    patch = smooth(0.02, 0.3, fbm(x * 2.6 + 2, y * 2.6, z * 2.6, 3)) * (0.7 + 0.3 * smooth(-0.3, 0.3, noise(x * 9, y * 9, z * 9)))
    hue = (n * 1.4 + x * 0.35 + y * 0.25 + 0.55) % 1
    play = np.stack([0.5 + 0.5 * np.cos(2 * math.pi * (hue + s)) for s in (0, 0.33, 0.67)], -1)
    play = mix(play, np.ones_like(play), 0.25)
    return mix(base, play, patch * 0.8)

def s_ladybug(x, y, z):
    col = ramp([(0, "#b71c1c"), (1, "#f44336")], np.clip(0.6 + 0.3 * noise(x * 3, y * 3, z * 3), 0, 1))
    head = smooth(0.02, -0.02, (-y) - 0.55) * 1.0
    col = mix(col, hexc("#141414"), smooth(-0.53, -0.58, y))
    split = smooth(0.025, 0.012, np.abs(x)) * (y > -0.56)
    col = mix(col, hexc("#141414"), split)
    for cx, cy, rr in ((-0.4, 0.35, 0.16), (0.4, 0.35, 0.16), (-0.5, -0.1, 0.14), (0.5, -0.1, 0.14), (-0.22, 0.02, 0.12), (0.22, 0.02, 0.12),
                       (-0.18, 0.68, 0.1), (0.18, 0.68, 0.1), (0, 0.42, 0.1)):
        if cx == 0: continue
        sz = np.where(z > 0, 1.0, 0.0)
        col = mix(col, hexc("#141414"), smooth(rr, rr * 0.85, length(x - cx, y - cy)) * sz)
    back = smooth(0.0, -0.2, z) * smooth(0.0, 0.2, y + 0.2)
    eyes = np.maximum(smooth(0.075, 0.06, length(x + 0.16, y + 0.72)), smooth(0.075, 0.06, length(x - 0.16, y + 0.72))) * (z > 0)
    col = mix(col, hexc("#ffffff"), eyes)
    pupils = np.maximum(smooth(0.035, 0.025, length(x + 0.15, y + 0.74)), smooth(0.035, 0.025, length(x - 0.17, y + 0.74))) * (z > 0)
    return mix(col, hexc("#141414"), pupils)

def s_panda(x, y, z):
    col = np.zeros(x.shape + (3,)) + hexc("#f6f4ef")
    fur = 0.96 + 0.04 * noise(x * 50, y * 50, z * 50)
    def draw(d, n):
        k = (23, 24, 28, 255)
        ell(d, n, -0.78, 0.78, 0.36, 0.36, k); ell(d, n, 0.78, 0.78, 0.36, 0.36, k)
        for sx in (-1, 1):
            img = Image.new("RGBA", (n, n), (0, 0, 0, 0)); dd = ImageDraw.Draw(img)
            ell(dd, n, 0, 0, 0.25, 0.32, k)
            img = img.rotate(-30 * sx, resample=Image.BICUBIC)
            d._image.alpha_composite(img, (int(sx * 0.38 * n / 2), int(-0.04 * n / 2)))
            ell(d, n, sx * 0.36, 0.13, 0.11, 0.12, (255, 255, 255, 255))
            ell(d, n, sx * 0.34 + 0.02, 0.11, 0.065, 0.075, (16, 16, 20, 255))
            ell(d, n, sx * 0.34 + 0.0, 0.15, 0.022, 0.022, (255, 255, 255, 255))
            ell(d, n, sx * 0.55, -0.27, 0.11, 0.07, (247, 168, 184, 170))
        ell(d, n, 0, -0.2, 0.13, 0.085, k)
        d.arc([*P(n, -0.17, -0.16), *P(n, 0.17, -0.48)], 30, 150, fill=k, width=int(n * 0.022))
    c, a = decal("panda", draw, x, y, z, 0.8)
    return mix(col, c, a) * fur[..., None]

def s_tiger(x, y, z):
    base = ramp([(0, "#e8650a"), (1, "#ff9a1f")], np.clip(0.6 + 0.3 * noise(x * 3, y * 3, z * 3), 0, 1))
    face = smooth(0.66, 0.56, length(x, y + 0.02)) * smooth(-0.1, 0.2, z)
    a = ang(x, z)
    stripes = np.sin(a * 10 + 1.8 * noise(x * 1.5, y * 1.5, z * 1.5) + y * 2.0)
    s = smooth(0.7, 0.82, stripes) * smooth(0.97, 0.75, np.abs(y)) * (1 - face)
    col = mix(base, hexc("#1d1310"), s)
    def draw(d, n):
        k = (29, 19, 16, 255); orange = (238, 112, 18, 255); cream = (255, 244, 226, 255)
        for sx in (-1, 1):
            ell(d, n, sx * 0.6, 0.66, 0.22, 0.22, k); ell(d, n, sx * 0.6, 0.66, 0.17, 0.17, orange); ell(d, n, sx * 0.6, 0.64, 0.09, 0.09, cream)
        ell(d, n, 0, 0.02, 0.66, 0.6, orange)
        for sx in (-1, 1):
            ell(d, n, sx * 0.42, -0.02, 0.24, 0.3, cream)
        ell(d, n, -0.13, -0.26, 0.17, 0.13, cream); ell(d, n, 0.13, -0.26, 0.17, 0.13, cream)
        for sx in (-1, 1):
            ell(d, n, sx * 0.26, 0.14, 0.085, 0.1, k)
            ell(d, n, sx * 0.26 - 0.02, 0.17, 0.028, 0.028, (255, 255, 255, 255))
            for j in range(3):
                d.line([P(n, sx * 0.6, 0.18 - j * 0.12), P(n, sx * 0.44, 0.15 - j * 0.1)], fill=k, width=int(n * 0.02))
            for j in range(3):
                ell(d, n, sx * (0.09 + j * 0.05), -0.25 - (j % 2) * 0.04, 0.012, 0.012, k)
        for j, w in enumerate((0.1, 0.07, 0.05)):
            poly(d, n, [(-w, 0.5 - j * 0.1), (w, 0.5 - j * 0.1), (0, 0.42 - j * 0.1)], k)
        poly(d, n, [(-0.08, -0.12), (0.08, -0.12), (0, -0.2)], (233, 120, 140, 255))
        d.line([P(n, 0, -0.2), P(n, 0, -0.27)], fill=k, width=int(n * 0.012))
    c, a2 = decal("tiger", draw, x, y, z, 0.8)
    return mix(col, c, a2)

def s_frog(x, y, z):
    base = ramp([(0, "#2e7d32"), (1, "#66bb6a")], np.clip(0.55 + 0.35 * noise(x * 3, y * 3, z * 3) + y * 0.2, 0, 1))
    belly = smooth(-0.15, -0.55, y) * (z > 0) * smooth(0.65, 0.3, np.abs(x))
    col = mix(base, hexc("#dcedc8"), belly)
    sp, _ = specks(x, y, z, 6, 0.35, 0.22, 2)
    col = mix(col, hexc("#1b5e20"), sp * (1 - belly) * 0.6)
    def draw(d, n):
        for sx in (-1, 1):
            ell(d, n, sx * 0.36, 0.42, 0.24, 0.24, (102, 187, 106, 255))
            ell(d, n, sx * 0.36, 0.44, 0.18, 0.18, (255, 255, 255, 255))
            ell(d, n, sx * 0.36, 0.42, 0.1, 0.11, (20, 20, 20, 255))
            ell(d, n, sx * 0.33, 0.47, 0.035, 0.035, (255, 255, 255, 255))
            ell(d, n, sx * 0.5, -0.12, 0.09, 0.06, (240, 128, 150, 170))
        d.arc([*P(n, -0.45, 0.2), *P(n, 0.45, -0.32)], 25, 155, fill=(27, 70, 32, 255), width=int(n * 0.025))
        ell(d, n, -0.07, 0.06, 0.02, 0.015, (27, 70, 32, 255)); ell(d, n, 0.07, 0.06, 0.02, 0.015, (27, 70, 32, 255))
    c, a = decal("frog", draw, x, y, z, 0.8)
    return mix(col, c, a)

def s_earth(x, y, z):
    n = fbm(x * 1.6, y * 1.6, z * 1.6, 5)
    land = smooth(0.08, 0.14, n)
    ocean = ramp([(0, "#0b3d91"), (0.6, "#1565c0"), (1, "#3d8fe0")], np.clip(0.5 - n * 1.2, 0, 1))
    hue = fbm(x * 4 + 7, y * 4, z * 4, 3)
    ground = ramp([(0, "#2e7d32"), (0.5, "#558b2f"), (0.75, "#a1887f"), (1, "#d7c49e")], np.clip(0.3 + hue * 0.7 + (n - 0.1) * 1.4, 0, 1))
    col = mix(ocean, ground, land)
    ice = smooth(0.8, 0.88, np.abs(y) + 0.05 * noise(x * 6, y * 6, z * 6))
    col = mix(col, hexc("#f4f8ff"), ice)
    cloud = np.clip(fbm(x * 3 + 3, y * 5, z * 3, 5) - 0.18, 0, 1) * 1.7
    return mix(col, hexc("#ffffff"), np.clip(cloud, 0, 0.8))

def s_basketball(x, y, z):
    base = ramp([(0, "#c4511a"), (1, "#ef7a2d")], 0.5 + 0.5 * noise(x * 3, y * 3, z * 3))
    pebble = noise(x * 60, y * 60, z * 60)
    base = base * (0.92 + 0.08 * pebble)[..., None]
    w = 0.026
    seam = np.maximum.reduce([smooth(w, w * 0.4, np.abs(x)), smooth(w, w * 0.4, np.abs(y)), smooth(w, w * 0.4, np.abs(np.abs(z) - 0.66))])
    return mix(base, hexc("#1c0f08"), seam)

_PHI = (1 + 5 ** 0.5) / 2
_ICO = np.array([[0, 1, _PHI], [0, -1, _PHI], [0, 1, -_PHI], [0, -1, -_PHI], [1, _PHI, 0], [-1, _PHI, 0], [1, -_PHI, 0],
                 [-1, -_PHI, 0], [_PHI, 0, 1], [-_PHI, 0, 1], [_PHI, 0, -1], [-_PHI, 0, -1]], float)
_ICO /= np.linalg.norm(_ICO, axis=1, keepdims=True)
_faces = []
for i in range(12):
    for j in range(i + 1, 12):
        for k in range(j + 1, 12):
            if min(_ICO[i] @ _ICO[j], _ICO[j] @ _ICO[k], _ICO[i] @ _ICO[k]) > 0.4:
                c = _ICO[i] + _ICO[j] + _ICO[k]; _faces.append(c / np.linalg.norm(c))
_DOD = np.array(_faces)

def s_soccer(x, y, z):
    p = np.stack([x, y, z], -1)
    dp = p @ _ICO.T; dh = p @ _DOD.T
    pent = dp.max(-1) + 0.055; hexa = dh.max(-1)
    s = np.sort(np.concatenate([dp + 0.055, dh], -1), -1)
    black = smooth(-0.004, 0.004, pent - hexa)
    col = mix(hexc("#f7f7f2"), hexc("#16181d"), black)
    col = mix(col, hexc("#8a8f98"), smooth(0.012, 0.004, s[..., -1] - s[..., -2]) * (1 - black) * 0.9)
    return col * (0.95 + 0.05 * noise(x * 40, y * 40, z * 40))[..., None]

S = solid_body
SKINS = {
    "classic": ("glass", g_classic),
    "mint": ("glass", g_mint),
    "sunny": ("glass", g_sunny),
    "ocean": ("glass", g_ocean),
    "sunset": ("glass", g_sunset),
    "ruby": ("glass", g_ruby),
    "galaxy": ("glass", g_galaxy),
    "rainbow": ("glass", g_rainbow),
    "gold": ("glass", g_gold),
    "pumpkin": ("solid", lambda: S(s_pumpkin)),
    "leaf": ("glass", g_leaf),
    "snowglobe": ("glass", g_snowglobe),
    "fireworks": ("glass", g_fireworks),
    "sweetheart": ("glass", g_sweetheart),
    "clover": ("glass", g_clover),
    "easteregg": ("solid", lambda: S(s_easteregg, rot(0, 0, 0))),
    "marigold": ("glass", g_marigold),
    "catseye": ("glass", g_catseye),
    "emerald": ("glass", g_emerald),
    "amber": ("glass", g_amber),
    "bubble": ("glass", g_bubble),
    "earth": ("solid", lambda: S(s_earth, rot(30, 20, 0))),
    "saturn": ("glass", s_saturn_inside),
    "moon": ("solid", lambda: S(s_moon, rot(10, 0, 0))),
    "sun": ("solid", lambda: S(s_sun)),
    "soccer": ("solid", lambda: S(s_soccer, rot(20, 15, 0))),
    "basketball": ("solid", lambda: S(s_basketball, rot(35, -25, 15))),
    "tennis": ("solid", lambda: S(s_tennis, rot(0, 30, 20))),
    "eightball": ("solid", lambda: S(s_eightball)),
    "lollipop": ("solid", lambda: S(s_lollipop)),
    "gumball": ("solid", lambda: S(s_gumball)),
    "peppermint": ("solid", lambda: S(s_peppermint)),
    "sprinkles": ("solid", lambda: S(s_sprinkles)),
    "diamond": ("glass", lambda: S(gem("#ffffff", "#9fb8c8", "#ffffff"))),
    "sapphire": ("glass", lambda: S(gem("#5c7cff", "#0a1a6b", "#dbe4ff"))),
    "amethyst": ("glass", lambda: S(gem("#d39bff", "#4a1475", "#f6e6ff"))),
    "opal": ("glass", lambda: S(s_opal)),
    "ladybug": ("solid", lambda: S(s_ladybug)),
    "panda": ("solid", lambda: S(s_panda)),
    "tiger": ("solid", lambda: S(s_tiger)),
    "frog": ("solid", lambda: S(s_frog)),
}

# Rendered with Blender instead (tools/blender_marbles.py): real glass. render_marbles.py leaves these alone.
BLENDER = {"classic", "mint", "sunny", "ocean", "rainbow", "ruby", "gold", "leaf", "sweetheart", "clover",
           "catseye", "emerald", "amber", "bubble", "saturn", "opal", "diamond", "sapphire", "amethyst"}
