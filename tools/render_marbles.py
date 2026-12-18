"""Renders every marble skin as a lit sphere, offline, into MarbleJamMarbles/.

    python3 tools/render_marbles.py [skin ids...]      (needs numpy and Pillow)

Each skin is two layers so the game can roll it: `marble-<id>.png` is the marble's body (its pattern, lit evenly from the
front, so it can turn in the picture's plane as the marble rolls) and `gloss-glass.png` / `gloss-solid.png` is the light
on top (shading from the upper left, highlights and rim), which stays put. The Store and every other still picture show
the body with its gloss on top.
"""
import math, sys, os
import numpy as np
from PIL import Image

SIZE = 384          # output pixels
SS = 2              # supersampling
OUT = os.path.join(os.path.dirname(__file__), "..", "MarbleJamMarbles")

# ---------- geometry ----------

def grid(n=SIZE * SS):
    """Unit-disc coordinates for every pixel: x right, y up, z toward the viewer; mask inside the disc."""
    c = (np.arange(n) + 0.5) / n * 2 - 1
    x, yd = np.meshgrid(c, c)
    y = -yd
    r2 = x * x + y * y
    mask = r2 <= 1
    z = np.sqrt(np.clip(1 - r2, 0, 1))
    return x, y, z, mask, r2

def rot(yaw=0.0, pitch=0.0, roll=0.0):
    """Rotation matrix (degrees): turns the pattern so its best side faces the viewer."""
    a, b, g = map(math.radians, (yaw, pitch, roll))
    Ry = np.array([[math.cos(a), 0, math.sin(a)], [0, 1, 0], [-math.sin(a), 0, math.cos(a)]])
    Rx = np.array([[1, 0, 0], [0, math.cos(b), -math.sin(b)], [0, math.sin(b), math.cos(b)]])
    Rz = np.array([[math.cos(g), -math.sin(g), 0], [math.sin(g), math.cos(g), 0], [0, 0, 1]])
    return Rz @ Rx @ Ry

def apply(R, x, y, z):
    return R[0, 0] * x + R[0, 1] * y + R[0, 2] * z, R[1, 0] * x + R[1, 1] * y + R[1, 2] * z, R[2, 0] * x + R[2, 1] * y + R[2, 2] * z

# ---------- noise ----------

_perm = np.random.RandomState(7).permutation(256)
_perm = np.concatenate([_perm, _perm])
_grads = np.random.RandomState(11).normal(size=(256, 3))
_grads /= np.linalg.norm(_grads, axis=1, keepdims=True)

def noise(x, y, z):
    """3D gradient noise, about -1..1."""
    xi, yi, zi = np.floor(x).astype(int), np.floor(y).astype(int), np.floor(z).astype(int)
    xf, yf, zf = x - xi, y - yi, z - zi
    xi &= 255; yi &= 255; zi &= 255
    def fade(t): return t * t * t * (t * (t * 6 - 15) + 10)
    u, v, w = fade(xf), fade(yf), fade(zf)
    def g(ix, iy, iz, dx, dy, dz):
        h = _perm[_perm[_perm[ix] + iy] + iz]
        gr = _grads[h]
        return gr[..., 0] * dx + gr[..., 1] * dy + gr[..., 2] * dz
    n000 = g(xi, yi, zi, xf, yf, zf); n100 = g(xi + 1 & 255, yi, zi, xf - 1, yf, zf)
    n010 = g(xi, yi + 1 & 255, zi, xf, yf - 1, zf); n110 = g(xi + 1 & 255, yi + 1 & 255, zi, xf - 1, yf - 1, zf)
    n001 = g(xi, yi, zi + 1 & 255, xf, yf, zf - 1); n101 = g(xi + 1 & 255, yi, zi + 1 & 255, xf - 1, yf, zf - 1)
    n011 = g(xi, yi + 1 & 255, zi + 1 & 255, xf, yf - 1, zf - 1); n111 = g(xi + 1 & 255, yi + 1 & 255, zi + 1 & 255, xf - 1, yf - 1, zf - 1)
    def lerp(a, b, t): return a + (b - a) * t
    return lerp(lerp(lerp(n000, n100, u), lerp(n010, n110, u), v), lerp(lerp(n001, n101, u), lerp(n011, n111, u), v), w) * 1.6

def fbm(x, y, z, octaves=4, lac=2.0, gain=0.5):
    s, a, f = 0, 1.0, 1.0
    for _ in range(octaves):
        s = s + a * noise(x * f, y * f, z * f); a *= gain; f *= lac
    return s

# ---------- colour helpers ----------

def hexc(h):
    h = h.lstrip("#"); return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])

def mix(a, b, t):
    t = np.asarray(t)[..., None]
    return a * (1 - t) + b * t

def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def ramp(stops, t):
    """Colour ramp: stops = [(pos, '#rrggbb'), ...]."""
    t = np.asarray(t)
    out = np.zeros(t.shape + (3,)) + hexc(stops[0][1])
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        k = np.clip((t - p0) / max(1e-6, p1 - p0), 0, 1)[..., None]
        inside = (t >= p0)[..., None]
        out = np.where(inside, hexc(c0) * (1 - k) + hexc(c1) * k, out)
    return out

# ---------- bodies ----------

def solid_body(colour_fn, R=np.eye(3)):
    """An opaque ball: its surface colour, lit evenly from the front (the gloss layer adds the real light)."""
    x, y, z, mask, r2 = grid()
    px, py, pz = apply(R, x, y, z)
    col = colour_fn(px, py, pz)
    lit = 0.78 + 0.22 * z                      # a soft roll-off toward the edge; the gloss does the rest
    col = col * lit[..., None]
    return col, mask

def glass_body(field_fn, tint, R=np.eye(3), steps=48, clarity=0.55, ior=1.5):
    """A glass marble: rays refract in at the front and pass through the inside, picking up colour from `field_fn`
    (returns rgb, density for points inside the unit ball). Behind it, a soft milky glow of the glass tint."""
    x, y, z, mask, r2 = grid()
    n = np.stack([x, y, z], -1)
    v = np.array([0, 0, -1.0])                                  # ray direction, into the screen
    eta = 1 / ior
    cosi = -(n @ v)
    k = 1 - eta * eta * (1 - cosi * cosi)
    d = eta * v + (eta * cosi - np.sqrt(np.clip(k, 0, 1)))[..., None] * n
    d /= np.linalg.norm(d, axis=-1, keepdims=True)
    tmax = -2 * np.sum(n * d, -1)                                # where the ray leaves the unit sphere
    acc = np.zeros(x.shape + (3,)); trans = np.ones(x.shape)
    for i in range(steps):
        t = (i + 0.5) / steps * tmax
        q = n + d * t[..., None]
        qx, qy, qz = apply(R, q[..., 0], q[..., 1], q[..., 2])
        rgb, dens = field_fn(qx, qy, qz)
        a = 1 - np.exp(-dens * (tmax / steps) * 6)
        acc += (trans * a)[..., None] * rgb
        trans *= 1 - a
    tint = hexc(tint)
    back = tint * (0.55 + 0.45 * clarity) * (0.75 + 0.25 * z)[..., None]    # light through the glass, its colour
    col = acc + trans[..., None] * back
    col = col * (1 - 0.18 * (1 - z) ** 2)[..., None]            # glass thickens toward the edge
    return col, mask

# ---------- gloss layers ----------

def gloss(kind):
    """The light on top, as white/black with alpha: darker toward the lower right, a soft rim, the key highlight and a
    window reflection at the upper left, and (glass) a warm glow where light focuses at the lower right."""
    x, y, z, mask, r2 = grid()
    L = np.array([-0.45, 0.55, 0.7]); L /= np.linalg.norm(L)
    ndl = x * L[0] + y * L[1] + z * L[2]
    shade = np.clip(0.5 - 0.5 * ndl, 0, 1) ** 1.6                       # 0 lit .. 1 away from the light
    dark = 0.55 * shade if kind == "solid" else 0.42 * shade
    rim = np.clip(r2 - 0.72, 0, 1) / 0.28
    dark = dark + 0.25 * rim ** 2
    H = L + np.array([0, 0, 1.0]); H /= np.linalg.norm(H)
    ndh = np.clip(x * H[0] + y * H[1] + z * H[2], 0, 1)
    spec = ndh ** (220 if kind == "glass" else 90) * (1.0 if kind == "glass" else 0.85)
    soft = ndh ** 18 * (0.22 if kind == "glass" else 0.16)
    # a window: a soft rounded rectangle reflected near the top left
    wx, wy = (x + 0.36) / 0.2, (y - 0.5) / 0.13
    win = np.clip(1 - np.maximum(np.abs(wx), np.abs(wy)) ** 4, 0, 1) * (0.55 if kind == "glass" else 0.3)
    light = np.clip(spec + soft + win, 0, 1)
    glow = np.zeros_like(x)
    if kind == "glass":                                                  # light gathered and thrown out at the lower right
        gx, gy = x - 0.38, y + 0.42
        glow = np.exp(-(gx * gx + gy * gy) / 0.09) * 0.45
    edge = np.clip(r2 - 0.86, 0, 1) / 0.14                               # a fine bright edge on the lit side
    light = np.clip(light + glow + 0.35 * edge ** 3 * np.clip(ndl + 0.3, 0, 1), 0, 1)
    # combine: white with alpha `light` over black with alpha `dark`
    a = light + dark * (1 - light)
    c = np.where(a > 1e-4, light / np.maximum(a, 1e-4), 0)
    rgba = np.stack([c, c, c, a * mask], -1)
    return rgba

# ---------- output ----------

def save(name, rgb_or_rgba, mask=None):
    arr = rgb_or_rgba
    if arr.shape[-1] == 3:
        alpha = mask.astype(float)
        arr = np.concatenate([np.clip(arr, 0, 1), alpha[..., None]], -1)
    # antialiased edge: soften the alpha at the rim, then supersample down
    x, y, z, m, r2 = grid()
    edge = np.clip((1 - np.sqrt(r2)) * SIZE * SS / 1.5, 0, 1)
    arr = arr.copy(); arr[..., 3] *= edge
    n = SIZE
    pre = arr[..., :3] * arr[..., 3:4]
    pre = pre.reshape(n, SS, n, SS, 3).mean((1, 3)); al = arr[..., 3].reshape(n, SS, n, SS).mean((1, 3))
    col = np.where(al[..., None] > 1e-4, pre / np.maximum(al[..., None], 1e-4), 0)
    img = np.concatenate([col, al[..., None]], -1)
    Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(os.path.join(OUT, name), optimize=True)

def composite(body_png, gloss_png, bg=(0.18, 0.2, 0.26)):
    b = np.asarray(Image.open(os.path.join(OUT, body_png))).astype(float) / 255
    g = np.asarray(Image.open(os.path.join(OUT, gloss_png))).astype(float) / 255
    out = np.ones(b.shape[:2] + (3,)) * bg
    out = out * (1 - b[..., 3:]) + b[..., :3] * b[..., 3:]
    out = out * (1 - g[..., 3:]) + g[..., :3] * g[..., 3:]
    return out


def render_one(sid):
    from skins_art import SKINS
    kind, make = SKINS[sid]
    col, mask = make()
    save(f"marble-{sid}.png", col, mask)
    return sid

def write_manifest():
    """MarbleJamMarbles/manifest.json: every skin's gloss layer ("glass" or "solid"), read by the app (MarbleArt)."""
    import json
    from skins_art import SKINS, BLENDER
    kinds = {sid: ("glass" if sid in BLENDER else kind) for sid, (kind, _) in SKINS.items()}
    with open(os.path.join(OUT, "manifest.json"), "w") as f:
        json.dump({"gloss": kinds}, f, indent=1, sort_keys=True)

def main(ids):
    from multiprocessing import Pool
    from skins_art import SKINS, BLENDER
    os.makedirs(OUT, exist_ok=True)
    for kind in ("glass", "solid"):
        save(f"gloss-{kind}.png", gloss(kind))
    write_manifest()
    todo = [s for s in SKINS if s in ids] if ids else [s for s in SKINS if s not in BLENDER]
    with Pool(min(len(todo), os.cpu_count() or 1)) as pool:
        for sid in pool.imap_unordered(render_one, todo):
            print("rendered", sid, flush=True)

if __name__ == "__main__":
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import render_marbles                      # the designs import this module by name: use that copy, not __main__
    render_marbles.main(sys.argv[1:])
