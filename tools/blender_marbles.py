"""Glass marbles rendered with Blender (Cycles): real refraction, dispersion-free clear glass, ribbons and vanes inside.

    python -m venv blender-venv && blender-venv/bin/pip install bpy      (Blender as a Python module, Python 3.13)
    blender-venv/bin/python tools/blender_marbles.py [ids...]

The light is symmetric around the camera's axis (a soft dome with a bright ring), so the picture can turn in its plane as
the marble rolls; the directional light, highlights and shadow come from the gloss layer on top (render_marbles.py).
Writes MarbleJamMarbles/marble-<id>.png like render_marbles.py.
"""
import math, os, sys
import bpy, bmesh
from mathutils import Vector

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "MarbleJamMarbles")
SIZE = 384

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = int(os.environ.get("MB_SAMPLES", "96"))
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 24; sc.cycles.transmission_bounces = 24; sc.cycles.glossy_bounces = 12; sc.cycles.transparent_max_bounces = 24
    sc.cycles.caustics_refractive = True; sc.cycles.caustics_reflective = True
    sc.render.resolution_x = sc.render.resolution_y = SIZE
    sc.render.film_transparent = True
    sc.cycles.film_transparent_glass = False
    sc.render.image_settings.file_format = "PNG"; sc.render.image_settings.color_mode = "RGBA"
    sc.view_settings.view_transform = "Standard"; sc.view_settings.look = "None"
    cam = bpy.data.cameras.new("cam"); cam.type = "ORTHO"; cam.ortho_scale = 2.02
    co = bpy.data.objects.new("cam", cam); sc.collection.objects.link(co)
    co.location = (0, -10, 0); co.rotation_euler = (math.pi / 2, 0, 0)
    sc.camera = co
    key = bpy.data.lights.new("front", "AREA"); key.shape = "DISK"; key.size = 6; key.energy = float(os.environ.get("MB_FRONT", "900"))
    ko = bpy.data.objects.new("front", key); sc.collection.objects.link(ko)
    ko.location = (0, -6, 0); ko.rotation_euler = (math.pi / 2, 0, 0)        # a big soft light round the lens: even, symmetric
    ko.visible_glossy = False                                                 # lights the insides, never seen as a reflection
    # world: symmetric around the view axis. Behind the marble a light wall, a bright ring at the sides, soft light from the front.
    w = bpy.data.worlds.new("w"); sc.world = w; w.use_nodes = True
    nt = w.node_tree; nt.nodes.clear()
    tc = nt.nodes.new("ShaderNodeTexCoord"); sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    ramp = nt.nodes.new("ShaderNodeValToRGB"); bg = nt.nodes.new("ShaderNodeBackground"); out = nt.nodes.new("ShaderNodeOutputWorld")
    nt.links.new(tc.outputs["Generated"], sep.inputs[0])
    mapr = nt.nodes.new("ShaderNodeMapRange"); mapr.inputs[1].default_value = -1; mapr.inputs[2].default_value = 1
    nt.links.new(sep.outputs["Y"], mapr.inputs[0])          # 0: toward the camera side .. 1: behind the marble
    nt.links.new(mapr.outputs[0], ramp.inputs[0])
    els = ramp.color_ramp.elements
    ramp.color_ramp.interpolation = "EASE"
    els[0].position = 0.0; els[0].color = (1.25, 1.25, 1.28, 1)
    els[1].position = 1.0; els[1].color = (0.92, 0.94, 0.98, 1)
    e = els.new(0.5); e.color = (2.4, 2.4, 2.45, 1)
    nt.links.new(ramp.outputs[0], bg.inputs[0]); bg.inputs[1].default_value = 1.0
    nt.links.new(bg.outputs[0], out.inputs[0])
    return sc

def mat_glass(name, colour=(1, 1, 1), ior=1.5, rough=0.0, absorb=None):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*colour, 1)
    b.inputs["Transmission Weight"].default_value = 1.0
    b.inputs["Roughness"].default_value = rough
    b.inputs["IOR"].default_value = ior
    return m

def mat_paint(name, colour, rough=0.35, emit=0.0, sss=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*colour, 1)
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*colour, 1); b.inputs["Emission Strength"].default_value = emit
    return m

def srgb(h):
    h = h.lstrip("#"); c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c)

def sphere(name, r, mat, segs=96, smooth=True):
    bm = bmesh.new(); bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=segs // 2, radius=r)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    if smooth:
        for p in me.polygons: p.use_smooth = True
    o = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(o); o.data.materials.append(mat)
    return o

def ribbon(name, mat, width, length, turns, thickness=0.012, offset=0.0, wave=0.0, phase=0.0, segs=160, pointed=False):
    """A twisted ribbon along the marble's vertical axis (z up), `offset` from the axis."""
    bm = bmesh.new()
    rows = []
    for i in range(segs + 1):
        t = i / segs
        zc = (t - 0.5) * length
        a = phase + turns * 2 * math.pi * t
        cx, cy = offset * math.cos(a + math.pi / 2), offset * math.sin(a + math.pi / 2)
        wv = wave * math.sin(t * math.pi * 2)
        dx, dy = math.cos(a), math.sin(a)
        if pointed:
            k = math.sin(math.pi * t) ** 0.8
            dx, dy = dx * k + 1e-4, dy * k + 1e-4
        rows.append((bm.verts.new((cx - dx * width / 2, cy - dy * width / 2 + wv, zc)), bm.verts.new((cx + dx * width / 2, cy + dy * width / 2 + wv, zc))))
    for (a0, a1), (b0, b1) in zip(rows, rows[1:]):
        bm.faces.new((a0, a1, b1, b0))
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(o); o.data.materials.append(mat)
    sol = o.modifiers.new("solid", "SOLIDIFY"); sol.thickness = thickness
    for p in me.polygons: p.use_smooth = True
    return o

def clip_to(o, r):
    """Keep a part inside the marble: intersect with a sphere of radius r."""
    cut = sphere(o.name + "-cut", r, bpy.data.materials.new("x"), 64)
    mod = o.modifiers.new("in", "BOOLEAN"); mod.operation = "INTERSECT"; mod.object = cut; mod.solver = "EXACT"
    cut.hide_render = True
    return o

def tilt(objs, roll_deg):
    for o in objs:
        o.rotation_euler = (0, math.radians(roll_deg), 0)

def render(sid):
    bpy.context.scene.render.filepath = os.path.join(OUT, f"marble-{sid}.png")
    bpy.ops.render.render(write_still=True)

# ----- designs -----

def classic():
    sphere("glass", 1, mat_glass("g", srgb("#cfe5ff")))
    a = ribbon("r1", mat_paint("w", srgb("#ffffff"), 0.3), 0.22, 1.7, 0.9, offset=0.0)
    clip_to(a, 0.9); tilt([a], 25)

def catseye():
    sphere("glass", 1, mat_glass("g", srgb("#eef7ff")))
    cols = ["#1565c0", "#ffffff", "#1565c0", "#ffb300"]
    vs = []
    for k, c in enumerate(cols):
        v = ribbon(f"v{k}", mat_paint(f"m{k}", srgb(c), 0.4, emit=0.15), 0.58, 1.3, 0.3, thickness=0.018, phase=k * math.pi / 4, pointed=True)
        vs.append(v)
    tilt(vs, 18)

def swirl(glass_hex, colours, roll=25, width=0.5, turns=0.8):
    sphere("glass", 1, mat_glass("g", srgb(glass_hex)))
    rs = []
    for k, c in enumerate(colours):
        r = ribbon(f"r{k}", mat_paint(f"m{k}", srgb(c), 0.35), width, 1.8, turns, thickness=0.03, offset=0.28, phase=k * 2 * math.pi / len(colours))
        clip_to(r, 0.88); rs.append(r)
    tilt(rs, roll)

def gem(hex_colour, ior=2.0):
    bm = bmesh.new(); bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
    me = bpy.data.meshes.new("gem"); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new("gem", me); bpy.context.scene.collection.objects.link(o)
    o.data.materials.append(mat_glass("g", srgb(hex_colour), ior=ior))
    o.rotation_euler = (0.3, 0.2, 0.1)

def obj(name, me, mat):
    o = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(o); o.data.materials.append(mat)
    return o

def flecks(name, mat, count, radius_in, size, seed=1, emit=False):
    """Small round flecks scattered inside the marble (glitter, stars, snow, air bubbles)."""
    import random
    rnd = random.Random(seed)
    bm = bmesh.new()
    for _ in range(count):
        while True:
            p = Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-1, 1)))
            if p.length < 1: break
        r = size * rnd.uniform(0.5, 1.3)
        g = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=r)
        bmesh.ops.translate(bm, verts=g["verts"], vec=p * radius_in)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    for f in me.polygons: f.use_smooth = True
    return obj(name, me, mat)

def mat_emit(name, colour, strength=4.0):
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; nt.nodes.clear()
    e = nt.nodes.new("ShaderNodeEmission"); e.inputs[0].default_value = (*colour, 1); e.inputs[1].default_value = strength
    o = nt.nodes.new("ShaderNodeOutputMaterial"); nt.links.new(e.outputs[0], o.inputs[0])
    return m

def mat_bands(name, stops, scale=6.0, distort=2.0, rough=0.5, axis="Z"):
    """Paint in bands along an axis (planets), from a colour ramp of (position, hex) stops."""
    m = bpy.data.materials.new(name); m.use_nodes = True
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]; b.inputs["Roughness"].default_value = rough
    tc = nt.nodes.new("ShaderNodeTexCoord"); wave = nt.nodes.new("ShaderNodeTexWave")
    wave.bands_direction = axis; wave.inputs["Scale"].default_value = scale; wave.inputs["Distortion"].default_value = distort
    wave.inputs["Detail"].default_value = 3
    ramp = nt.nodes.new("ShaderNodeValToRGB"); els = ramp.color_ramp.elements
    els[0].position, els[0].color = stops[0][0], (*srgb(stops[0][1]), 1)
    els[1].position, els[1].color = stops[-1][0], (*srgb(stops[-1][1]), 1)
    for pos, h in stops[1:-1]:
        e = els.new(pos); e.color = (*srgb(h), 1)
    nt.links.new(tc.outputs["Object"], wave.inputs["Vector"]); nt.links.new(wave.outputs["Fac"], ramp.inputs[0])
    nt.links.new(ramp.outputs[0], b.inputs["Base Color"])
    return m

def ring(name, mat, r0, r1, segs=128):
    bm = bmesh.new()
    inner = [bm.verts.new((r0 * math.cos(a), r0 * math.sin(a), 0)) for a in (i * 2 * math.pi / segs for i in range(segs))]
    outer = [bm.verts.new((r1 * math.cos(a), r1 * math.sin(a), 0)) for a in (i * 2 * math.pi / segs for i in range(segs))]
    for i in range(segs):
        j = (i + 1) % segs
        f = bm.faces.new((inner[i], outer[i], outer[j], inner[j]))
    uv = bm.loops.layers.uv.new()
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    o = obj(name, me, mat); sol = o.modifiers.new("s", "SOLIDIFY"); sol.thickness = 0.008
    return o

def bubble():
    sphere("glass", 1, mat_glass("g", srgb("#bfe6ff")))
    air = mat_glass("air", (1, 1, 1), ior=1 / 1.5)
    flecks("bubbles", air, 26, 0.72, 0.09, seed=3)
    flecks("tiny", air, 60, 0.8, 0.03, seed=9)

def front(scale):
    bpy.data.objects["front"].data.energy *= scale

def saturn():
    sphere("glass", 1, mat_glass("g", srgb("#dfe8ff")))
    p = sphere("planet", 0.36, mat_bands("bands", [(0, "#a8783c"), (0.3, "#e9d3a5"), (0.5, "#b8874a"), (0.7, "#f1e0b8"), (1, "#c8a46a")], 3.0, 1.5))
    rm = mat_bands("ringm", [(0, "#d9bf8c"), (0.4, "#fff1d0"), (0.6, "#b99a62"), (1, "#efe0bd")], 9.0, 0.3, axis="X")
    r = ring("ring", rm, 0.46, 0.74)
    p.rotation_euler = (math.radians(-6), math.radians(-22), 0)
    r.rotation_euler = (math.radians(-16), math.radians(-22), 0)
    # deep space behind: a dark shell on the far half, with stars
    bm = bmesh.new(); bmesh.ops.create_uvsphere(bm, u_segments=96, v_segments=48, radius=0.9)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.y < -0.05], context="VERTS")
    me = bpy.data.meshes.new("space"); bm.to_mesh(me); bm.free()
    for f in me.polygons: f.use_smooth = True
    sky = mat_paint("sky", srgb("#0c1030"), 0.9, emit=0.0)
    obj("space", me, sky)
    flecks("stars", mat_emit("star", (1, 1, 1), 10), 90, 0.86, 0.012, seed=4)

def opal():
    """Milky stone with patches of colour fire."""
    m = bpy.data.materials.new("opal"); m.use_nodes = True
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value = 0.2
    b.inputs["Coat Weight"].default_value = 1.0; b.inputs["Coat Roughness"].default_value = 0.03
    b.inputs["Subsurface Weight"].default_value = 0.2; b.inputs["Subsurface Radius"].default_value = (0.3, 0.4, 0.6)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    hue = nt.nodes.new("ShaderNodeTexNoise"); hue.inputs["Scale"].default_value = 1.6; hue.inputs["Detail"].default_value = 2
    mask = nt.nodes.new("ShaderNodeTexNoise"); mask.inputs["Scale"].default_value = 3.0; mask.inputs["Detail"].default_value = 6
    for n in (hue, mask): nt.links.new(tc.outputs["Object"], n.inputs["Vector"])
    hr = nt.nodes.new("ShaderNodeMapRange"); hr.inputs[1].default_value = 0.3; hr.inputs[2].default_value = 0.7
    nt.links.new(hue.outputs["Fac"], hr.inputs[0])
    comb = nt.nodes.new("ShaderNodeCombineColor"); comb.mode = "HSV"
    nt.links.new(hr.outputs[0], comb.inputs[0]); comb.inputs[1].default_value = 0.9; comb.inputs[2].default_value = 0.95
    mr = nt.nodes.new("ShaderNodeMapRange"); mr.inputs[1].default_value = 0.4; mr.inputs[2].default_value = 0.56
    nt.links.new(mask.outputs["Fac"], mr.inputs[0])
    mixn = nt.nodes.new("ShaderNodeMix"); mixn.data_type = "RGBA"
    nt.links.new(mr.outputs[0], mixn.inputs["Factor"])
    mixn.inputs["A"].default_value = (*srgb("#cfd8ea"), 1)
    nt.links.new(comb.outputs[0], mixn.inputs["B"])
    nt.links.new(mixn.outputs["Result"], b.inputs["Base Color"])
    b.inputs["Thin Film Thickness"].default_value = 500; b.inputs["Thin Film IOR"].default_value = 1.6
    sphere("opal", 1, m)
    front(0.22)

def outline_solid(name, pts, depth, mat, bevel=0.03, at=(0, 0, 0), scale=1.0, rot_deg=(0, 0, 0)):
    """A flat outline (x, z points, z up) made into a soft, rounded solid facing the camera."""
    bm = bmesh.new()
    vs = [bm.verts.new((x * scale, 0, z * scale)) for x, z in pts]
    f = bm.faces.new(vs)
    r = bmesh.ops.extrude_face_region(bm, geom=[f])
    moved = [e for e in r["geom"] if isinstance(e, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=moved, vec=(0, depth, 0))
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=(0, -depth / 2, 0))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    o = obj(name, me, mat)
    bv = o.modifiers.new("b", "BEVEL"); bv.width = bevel; bv.segments = 6; bv.limit_method = "ANGLE"
    o.modifiers.new("w", "WEIGHTED_NORMAL")
    for p in me.polygons: p.use_smooth = True
    o.location = at; o.rotation_euler = tuple(math.radians(a) for a in rot_deg)
    return o

def heart_pts(n=120):
    pts = []
    for i in range(n):
        t = i / n * 2 * math.pi
        x = 16 * math.sin(t) ** 3
        z = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        pts.append((x / 17, z / 17))
    return pts

def star_pts(points=5, r0=1.0, r1=0.45):
    return [((r0 if i % 2 == 0 else r1) * math.sin(i * math.pi / points), (r0 if i % 2 == 0 else r1) * math.cos(i * math.pi / points)) for i in range(points * 2)]

MAPLE = [(0, 1.0), (0.12, 0.72), (0.3, 0.8), (0.25, 0.5), (0.55, 0.62), (0.5, 0.45), (0.82, 0.5), (0.7, 0.3), (0.78, 0.22), (0.5, 0.1),
         (0.6, -0.08), (0.36, -0.02), (0.3, -0.2), (0.12, -0.08), (0.06, -0.3), (0.0, -0.12)]

def maple_pts():
    return MAPLE + [(-x, z) for x, z in reversed(MAPLE[1:-1])]

def clover_pts(n=60):
    """Four heart-shaped leaves round the middle, as one outline."""
    pts = []
    for k in range(4):
        base = k * math.pi / 2 + math.pi / 4
        for i in range(n):
            t = i / n * 2 * math.pi
            hx = 16 * math.sin(t) ** 3 / 17; hz = (13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)) / 17
            # the heart points at the middle: its tip (t = pi) at the centre
            hz = hz + 0.9
            a = base - math.pi / 2
            x = hx * math.cos(a) - hz * math.sin(a); z = hx * math.sin(a) + hz * math.cos(a)
            pts.append((x * 0.5, z * 0.5))
    return pts

def glitter(seed=2, count=70, colour="#ffe082"):
    m = bpy.data.materials.new("glit"); m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]; b.inputs["Base Color"].default_value = (*srgb(colour), 1)
    b.inputs["Metallic"].default_value = 1.0; b.inputs["Roughness"].default_value = 0.15
    b.inputs["Emission Color"].default_value = (*srgb(colour), 1); b.inputs["Emission Strength"].default_value = 0.8
    flecks("glitter", m, count, 0.82, 0.02, seed=seed)

def badge_marble(glass_hex, pts, colour, depth=0.22, scale=0.5, rot_deg=(0, 0, 0), extra=None, at=(0, 0.05, 0)):
    sphere("glass", 1, mat_glass("g", srgb(glass_hex)))
    outline_solid("badge", pts, depth, mat_paint("b", srgb(colour), 0.3, emit=0.1), 0.05, at, scale, rot_deg)
    if extra: extra()

def sweetheart():
    badge_marble("#ffd0de", heart_pts(), "#e0162b", 0.26, 0.5)
    glitter(5, 50, "#ffffff")

def gold_star():
    badge_marble("#ffc35c", star_pts(), "#ffc107", 0.2, 0.52, (0, 0, 0))
    glitter(2, 80, "#ffe082")

def leaf():
    badge_marble("#f0a040", maple_pts(), "#c62828", 0.09, 0.68, (0, 0, 0), at=(0, 0.05, -0.08))
    flecks("seeds", mat_paint("s", srgb("#ffd54f"), 0.3, emit=0.3), 40, 0.82, 0.02, seed=6)

def rainbow():
    """Clear glass round a core striped in the rainbow, the stripes gently twisted."""
    sphere("glass", 1, mat_glass("g", srgb("#f4f8ff")))
    m = bpy.data.materials.new("rb"); m.use_nodes = True
    nt = m.node_tree; b = nt.nodes["Principled BSDF"]; b.inputs["Roughness"].default_value = 0.3
    b.inputs["Emission Strength"].default_value = 0.45
    tc = nt.nodes.new("ShaderNodeTexCoord"); wave = nt.nodes.new("ShaderNodeTexWave")
    wave.bands_direction = "Z"; wave.wave_profile = "SAW"; wave.inputs["Scale"].default_value = 0.3
    wave.inputs["Distortion"].default_value = 1.2; wave.inputs["Detail"].default_value = 0
    ramp = nt.nodes.new("ShaderNodeValToRGB"); ramp.color_ramp.interpolation = "CONSTANT"; els = ramp.color_ramp.elements
    cols = ["#e53935", "#fb8c00", "#fdd835", "#43a047", "#1e88e5", "#8e24aa"]
    els[0].position, els[0].color = 0.0, (*srgb(cols[0]), 1)
    els[1].position, els[1].color = 5 / 6, (*srgb(cols[5]), 1)
    for i in range(1, 5):
        e = els.new(i / 6); e.color = (*srgb(cols[i]), 1)
    nt.links.new(tc.outputs["Object"], wave.inputs["Vector"]); nt.links.new(wave.outputs["Fac"], ramp.inputs[0])
    nt.links.new(ramp.outputs[0], b.inputs["Base Color"]); nt.links.new(ramp.outputs[0], b.inputs["Emission Color"])
    core = sphere("core", 0.72, m)
    core.rotation_euler = (math.radians(-10), math.radians(20), 0)

def clover():
    sphere("glass", 1, mat_glass("g", srgb("#d9f5dc")))
    green = mat_paint("leafm", srgb("#2e9e43"), 0.35, emit=0.1)
    hp = [(x, z + 1.0) for x, z in heart_pts()]             # tip of the heart at the origin, lobes away from it
    for k in range(4):
        o = outline_solid(f"leaf{k}", hp, 0.07, green, 0.03, (0, 0.05, 0), 0.34, (0, 45 + 90 * k, 0))
    outline_solid("stem", [(-0.025, 0), (0.025, 0), (0.13, -0.78), (0.07, -0.8)], 0.05, mat_paint("st", srgb("#1f7a33"), 0.4), 0.01, (0, 0.08, 0))
    glitter(1, 40, "#fff59d")

def ruby():
    sphere("glass", 1, mat_glass("g", srgb("#e0153d")))
    glitter(4, 120, "#ffd6dc")

def colours_swirl(glass_hex, cols, roll=25, width=0.42, turns=0.85):
    return lambda: swirl(glass_hex, cols, roll, width, turns)

DESIGNS = {
    "classic": colours_swirl("#6fa6ff", ["#ffffff", "#ffffff"], 25, 0.4),
    "mint": colours_swirl("#7fe3bd", ["#ffffff", "#c8ffe4", "#ffffff"], -20, 0.36),
    "sunny": colours_swirl("#ffd23f", ["#ff6f00", "#ffffff", "#ff8f00"], 20, 0.36),
    "ocean": colours_swirl("#2f6fe0", ["#ffffff", "#5ee3f0", "#ffffff", "#9cf0f7"], -15, 0.3),
    "rainbow": rainbow,
    "ruby": ruby,
    "gold": gold_star,
    "leaf": leaf,
    "sweetheart": sweetheart,
    "clover": clover,
    "catseye": catseye,
    "emerald": lambda: swirl("#2bb673", ["#ffffff", "#7dffb2", "#ffffff"]),
    "amber": lambda: swirl("#e08a2a", ["#fff4e0", "#ffd28a", "#ffffff"], roll=-25),
    "bubble": bubble,
    "saturn": saturn,
    "opal": opal,
    "diamond": lambda: gem("#ffffff", 2.4),
    "sapphire": lambda: gem("#3d63ff", 1.9),
    "amethyst": lambda: gem("#b46cff", 1.9),
}

def main(ids):
    os.makedirs(OUT, exist_ok=True)
    for sid in (ids or list(DESIGNS)):
        reset(); DESIGNS[sid](); render(sid); print("rendered", sid, flush=True)

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    main(args)
