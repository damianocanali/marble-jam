"""The course's 3D parts designed in Blender: lacquered wooden bars and knobs, wire ramps, brass screws, wall mounts, the
hopper and the goal ring.

    blender-venv/bin/python tools/blender_parts.py showcase out.png    a picture of every part on the wall, game lighting
    blender-venv/bin/python tools/blender_parts.py export              the fixed parts as USDZ + baked textures

Units and directions match the game's 3D room (Course3D): 1 unit = 100 engine points; Blender X = right, Z = up,
-Y = toward the camera (the game's +z); the wall is at Y = +0.32, pieces are 0.24 deep, centred on Y = 0.
"""
import math, os, sys
import bpy, bmesh
from mathutils import Vector, Matrix

HERE = os.path.dirname(os.path.abspath(__file__))
PARTS = os.path.join(HERE, "..", "MarbleJam", "Parts")
DEPTH, THICK, WALL = 0.24, 0.14, 0.32

def srgb(h):
    h = h.lstrip("#"); c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92 for v in c)

def link(o):
    bpy.context.scene.collection.objects.link(o); return o

def new_obj(name, me, mat=None):
    o = link(bpy.data.objects.new(name, me))
    if mat: o.data.materials.append(mat)
    return o

def smooth(o, angle=40):
    for p in o.data.polygons: p.use_smooth = True
    m = o.modifiers.new("ws", "WEIGHTED_NORMAL"); m.keep_sharp = True
    return o

# ---------- materials ----------

def nodes(m):
    m.use_nodes = True
    return m.node_tree, m.node_tree.nodes["Principled BSDF"]

def lacquer(name, colour):
    """Lacquered wood: the note's colour over a faint grain, under a glossy clear coat."""
    m = bpy.data.materials.new(name); nt, b = nodes(m)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    grain = nt.nodes.new("ShaderNodeTexWave"); grain.bands_direction = "X"; grain.wave_profile = "SIN"
    grain.inputs["Scale"].default_value = 3; grain.inputs["Distortion"].default_value = 3; grain.inputs["Detail"].default_value = 2
    grain.inputs["Detail Scale"].default_value = 1.0
    mapn = nt.nodes.new("ShaderNodeMapping"); mapn.inputs["Scale"].default_value = (0.15, 4, 4)
    nt.links.new(tc.outputs["Object"], mapn.inputs[0]); nt.links.new(mapn.outputs[0], grain.inputs["Vector"])
    mix = nt.nodes.new("ShaderNodeMix"); mix.data_type = "RGBA"; mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 0.1
    mix.inputs["A"].default_value = (*colour, 1)
    nt.links.new(grain.outputs["Color"], mix.inputs["B"])
    nt.links.new(mix.outputs["Result"], b.inputs["Base Color"])
    b.inputs["Roughness"].default_value = 0.4
    b.inputs["Coat Weight"].default_value = 1.0; b.inputs["Coat Roughness"].default_value = 0.06
    bump = nt.nodes.new("ShaderNodeBump"); bump.inputs["Strength"].default_value = 0.012
    nt.links.new(grain.outputs["Fac"], bump.inputs["Height"]); nt.links.new(bump.outputs[0], b.inputs["Normal"])
    return m

def metal(name, colour, rough=0.28, brushed=True):
    m = bpy.data.materials.new(name); nt, b = nodes(m)
    b.inputs["Base Color"].default_value = (*colour, 1); b.inputs["Metallic"].default_value = 1.0
    b.inputs["Roughness"].default_value = rough
    if brushed:
        tc = nt.nodes.new("ShaderNodeTexCoord"); n = nt.nodes.new("ShaderNodeTexNoise")
        mp = nt.nodes.new("ShaderNodeMapping"); mp.inputs["Scale"].default_value = (300, 3, 3)
        n.inputs["Scale"].default_value = 1; n.inputs["Detail"].default_value = 6
        nt.links.new(tc.outputs["Object"], mp.inputs[0]); nt.links.new(mp.outputs[0], n.inputs["Vector"])
        r = nt.nodes.new("ShaderNodeMapRange"); r.inputs[3].default_value = rough - 0.08; r.inputs[4].default_value = rough + 0.1
        nt.links.new(n.outputs["Fac"], r.inputs[0]); nt.links.new(r.outputs[0], b.inputs["Roughness"])
    return m

def rubber(name="rubber"):
    m = bpy.data.materials.new(name); nt, b = nodes(m)
    b.inputs["Base Color"].default_value = (*srgb("#1a1a1c"), 1); b.inputs["Roughness"].default_value = 0.62
    b.inputs["Sheen Weight"].default_value = 0.3
    return m

def painted_metal(name, colour):
    """The ramp rails: enamel-painted steel, glossy."""
    m = bpy.data.materials.new(name); nt, b = nodes(m)
    b.inputs["Base Color"].default_value = (*colour, 1); b.inputs["Metallic"].default_value = 0.35
    b.inputs["Roughness"].default_value = 0.22; b.inputs["Coat Weight"].default_value = 0.8; b.inputs["Coat Roughness"].default_value = 0.05
    return m

BRASS = None; STEEL = None; RUBBER = None; DARK = None

def materials():
    global BRASS, STEEL, RUBBER, DARK
    BRASS = metal("brass", srgb("#d9a441"), 0.24)
    STEEL = metal("steel", srgb("#9aa0a6"), 0.3)
    DARK = metal("dark", srgb("#2a2a2e"), 0.35)
    RUBBER = rubber()

# ---------- small parts ----------

def screw(name, at, facing=Vector((0, -1, 0)), r=0.018):
    """A domed brass screw head with a slot, its face toward `facing`."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=24, v_segments=12, radius=r)
    for v in bm.verts:
        v.co.z = max(v.co.z, 0) * 0.45                                    # a low dome on a flat back
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    o = smooth(new_obj(name, me, BRASS))
    slot = bpy.ops.mesh.primitive_cube_add(size=1)
    s = bpy.context.active_object; s.scale = (r * 2.4, r * 0.22, r * 0.8); s.location = (0, 0, r * 0.45)
    bo = o.modifiers.new("slot", "BOOLEAN"); bo.object = s; bo.operation = "DIFFERENCE"; bo.solver = "EXACT"
    s.hide_render = True; s.hide_viewport = True
    q = Vector((0, 0, 1)).rotation_difference(facing)
    o.rotation_mode = "QUATERNION"; o.rotation_quaternion = q
    s.parent = o
    o.location = at
    return o

def rosette(name, at, r=0.06, parent=None):
    """A round brass plate on the wall where a peg goes in, with two little screws."""
    bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=r, depth=0.012)
    o = bpy.context.active_object; o.name = name; o.data.materials.append(BRASS)
    bv = o.modifiers.new("b", "BEVEL"); bv.width = 0.004; bv.segments = 3
    smooth(o)
    o.rotation_euler = (math.pi / 2, 0, 0); o.location = (at[0], WALL - 0.006, at[2]); o.parent = parent
    for sx in (-1, 1):
        sc = screw(name + f"-s{sx}", Vector((at[0] + sx * r * 0.62, WALL - 0.012, at[2])), r=0.008); sc.parent = parent
    return o

def peg(name, at, front_y, r=0.022, parent=None):
    """A steel rod from the back of a piece (front_y) to the wall, a collar where it meets the piece, a rosette on the wall."""
    length = WALL - front_y
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=r, depth=length)
    o = bpy.context.active_object; o.name = name; o.data.materials.append(STEEL); smooth(o)
    o.rotation_euler = (math.pi / 2, 0, 0); o.location = (at[0], front_y + length / 2, at[2]); o.parent = parent
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=r * 1.6, depth=0.02)
    c = bpy.context.active_object; c.data.materials.append(BRASS); smooth(c)
    c.rotation_euler = (math.pi / 2, 0, 0); c.location = (at[0], front_y + 0.01, at[2]); c.parent = parent
    rosette(name + "-plate", at, parent=parent)
    return o

# ---------- pieces ----------

def rounded_box(name, L, H, D, radius, mat):
    bpy.ops.mesh.primitive_cube_add(size=1)
    o = bpy.context.active_object; o.name = name; o.scale = (L, D, H)
    bpy.ops.object.transform_apply(scale=True)
    bv = o.modifiers.new("b", "BEVEL"); bv.width = radius; bv.segments = 8; bv.limit_method = "NONE"; bv.profile = 0.5
    o.data.materials.append(mat); smooth(o)
    return o

def bar(x, z, L, colour, angle=0.0):
    """A lacquered bar on one peg with two brass screws on its face."""
    root = bpy.data.objects.new("bar", None); link(root)
    b = rounded_box("bar-body", L, THICK, DEPTH, THICK * 0.26, lacquer("bar-paint", colour)); b.parent = root
    for sx in (-0.3, 0.3):
        s = screw("bar-screw", Vector((L * sx, -DEPTH / 2 - 0.001, 0))); s.parent = root
    peg("bar-peg", (0, 0, 0), DEPTH / 2, parent=root)
    root.location = (x, 0, z); root.rotation_euler = (0, -angle, 0)
    return root

def bumper(x, z, r, colour):
    """A lacquered knob with a domed face, a ribbed rubber tyre round its rim and a brass cap."""
    root = bpy.data.objects.new("bumper", None); link(root)
    tyre = 0.03
    bm = bmesh.new()
    # profile of the knob, revolved: back flat, sides straight, front domed
    prof = [(0.0, DEPTH / 2), (r - tyre * 0.6, DEPTH / 2), (r - tyre * 0.6, -DEPTH / 2 + 0.03)]
    for i in range(1, 13):
        t = i / 12; a = t * math.pi / 2
        prof.append(((r - tyre * 0.6) * math.cos(a), -DEPTH / 2 + 0.03 - 0.05 * math.sin(a)))
    me = bpy.data.meshes.new("knob")
    verts = [(px, py, 0) for px, py in prof]
    edges = [(i, i + 1) for i in range(len(verts) - 1)]
    me.from_pydata(verts, edges, [])
    k = new_obj("knob", me, lacquer("knob-paint", colour))
    sc = k.modifiers.new("lathe", "SCREW"); sc.axis = "Y"; sc.steps = 64; sc.render_steps = 64; sc.use_merge_vertices = True
    smooth(k); k.parent = root
    bpy.ops.mesh.primitive_torus_add(major_radius=r - tyre, minor_radius=tyre, major_segments=96, minor_segments=16)
    t = bpy.context.active_object; t.data.materials.append(RUBBER); smooth(t)
    t.rotation_euler = (math.pi / 2, 0, 0); t.location = (0, -0.01, 0); t.parent = root
    # ribs on the tyre
    disp = t.modifiers.new("ribs", "DISPLACE")
    tex = bpy.data.textures.new("ribs", "WOOD"); tex.wood_type = "RINGS"; tex.noise_basis_2 = "SIN"; tex.turbulence = 0
    disp.texture = tex; disp.strength = 0.004; disp.texture_coords = "LOCAL"
    s = screw("cap", Vector((0, -DEPTH / 2 - 0.05, 0)), r=0.035); s.parent = root
    peg("bumper-peg", (0, 0, 0), DEPTH / 2, r=0.03, parent=root)
    root.location = (x, 0, z)
    return root

def ramp(x, z, L, bend, colour, angle=0.0):
    """Two enamel rails on a dark spine, held by three brackets on pegs."""
    root = bpy.data.objects.new("ramp", None); link(root)
    n = 48
    pts = [((t - 0.5) * L, 4 * t * (1 - t) * bend * L * 0.3) for t in (i / n for i in range(n + 1))]
    # engine y is down: a positive bend sags; here Z is up, so flip
    pts = [(px, -py) for px, py in pts]
    def curve(name, off_up, y, radius, mat):
        cd = bpy.data.curves.new(name, "CURVE"); cd.dimensions = "3D"; cd.bevel_depth = radius; cd.bevel_resolution = 6
        cd.use_fill_caps = True
        sp = cd.splines.new("POLY"); sp.points.add(len(pts) - 1)
        for i, (px, pz) in enumerate(pts):
            a = pts[max(0, i - 1)]; b = pts[min(len(pts) - 1, i + 1)]
            tx, tz = b[0] - a[0], b[1] - a[1]; l = math.hypot(tx, tz); nx, nz = -tz / l, tx / l
            sp.points[i].co = (px + nx * off_up, y, pz + nz * off_up, 1)
        o = link(bpy.data.objects.new(name, cd)); o.data.materials.append(mat); o.parent = root
        return o, sp
    paint = painted_metal("rail-paint", colour)
    railR, spread = 0.032, 0.08
    lift = 0.14 + 0.07 - math.sqrt((0.14 + railR) ** 2 - spread ** 2)
    for y in (-spread, spread):
        o, sp = curve(f"rail{y}", lift, y, railR, paint)
        for end in (sp.points[0].co, sp.points[-1].co):
            bpy.ops.mesh.primitive_uv_sphere_add(radius=railR * 1.45, segments=24, ring_count=12)
            e = bpy.context.active_object; e.data.materials.append(paint); smooth(e); e.location = end.xyz; e.parent = root
    curve("spine", -0.03, 0, 0.022, DARK)
    for k in (n // 6, n // 2, n - n // 6):
        px, pz = pts[k]
        a = pts[k - 1]; b = pts[k + 1]; tx, tz = b[0] - a[0], b[1] - a[1]; l = math.hypot(tx, tz); nx, nz = -tz / l, tx / l
        bpy.ops.mesh.primitive_cube_add(size=1)
        br = bpy.context.active_object; br.data.materials.append(DARK)
        hgt = lift + 0.03
        br.scale = (0.014, spread * 2 + 0.03, hgt); br.location = (px + nx * (lift - 0.03) / 2, 0, pz + nz * (lift - 0.03) / 2)
        br.rotation_euler = (0, -math.atan2(nx, nz), 0)
        bv = br.modifiers.new("b", "BEVEL"); bv.width = 0.005; bv.segments = 3; br.parent = root
        peg("ramp-peg", (px - nx * 0.03, 0, pz - nz * 0.03), 0.0, r=0.018, parent=root)
    root.location = (x, 0, z); root.rotation_euler = (0, -angle, 0)
    return root

def hopper(x, z):
    """A spun brass funnel with a rolled rim, on an arm from the wall."""
    root = bpy.data.objects.new("hopper", None); link(root)
    prof = [(0.09, -0.11), (0.1, -0.08), (0.24, 0.1), (0.26, 0.11)]
    me = bpy.data.meshes.new("funnel"); me.from_pydata([(px, 0, pz) for px, pz in prof], [(i, i + 1) for i in range(3)], [])
    f = new_obj("funnel", me, BRASS)
    sc = f.modifiers.new("lathe", "SCREW"); sc.axis = "Z"; sc.steps = 72; sc.render_steps = 72
    so = f.modifiers.new("solid", "SOLIDIFY"); so.thickness = 0.012
    smooth(f); f.parent = root
    bpy.ops.mesh.primitive_torus_add(major_radius=0.262, minor_radius=0.014, major_segments=96, minor_segments=12)
    rim = bpy.context.active_object; rim.data.materials.append(BRASS); smooth(rim); rim.location = (0, 0, 0.115); rim.parent = root
    bpy.ops.mesh.primitive_torus_add(major_radius=0.095, minor_radius=0.01, major_segments=48, minor_segments=10)
    lip = bpy.context.active_object; lip.data.materials.append(BRASS); smooth(lip); lip.location = (0, 0, -0.11); lip.parent = root
    arm = rounded_box("arm", 0.03, 0.03, WALL - 0.24, 0.01, DARK); arm.location = (0, (WALL + 0.24) / 2, 0.0); arm.parent = root
    rosette("hopper-plate", (0, 0, 0), parent=root)
    root.location = (x, 0, z)
    return root

def goal(x, z, r=0.34):
    """The challenge's target: a brass bezel round a softly glowing gold disc."""
    root = bpy.data.objects.new("goal", None); link(root)
    bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=0.028, major_segments=96, minor_segments=16)
    t = bpy.context.active_object; t.data.materials.append(BRASS); smooth(t); t.rotation_euler = (math.pi / 2, 0, 0); t.parent = root
    glow = bpy.data.materials.new("goal-glow"); nt, b = nodes(glow)
    b.inputs["Base Color"].default_value = (*srgb("#ffcf4d"), 1)
    b.inputs["Emission Color"].default_value = (*srgb("#ffcf4d"), 1); b.inputs["Emission Strength"].default_value = 1.5
    bpy.ops.mesh.primitive_torus_add(major_radius=r - 0.05, minor_radius=0.012, major_segments=96, minor_segments=10)
    d = bpy.context.active_object; d.data.materials.append(glow); d.rotation_euler = (math.pi / 2, 0, 0); d.location = (0, -0.01, 0); d.parent = root
    halo = bpy.data.materials.new("goal-halo"); nt2, b2 = nodes(halo)
    b2.inputs["Base Color"].default_value = (*srgb("#ffcf4d"), 1); b2.inputs["Alpha"].default_value = 0.12
    b2.inputs["Emission Color"].default_value = (*srgb("#ffcf4d"), 1); b2.inputs["Emission Strength"].default_value = 0.4
    bpy.ops.mesh.primitive_cylinder_add(vertices=96, radius=r - 0.02, depth=0.002)
    h = bpy.context.active_object; h.data.materials.append(halo); h.rotation_euler = (math.pi / 2, 0, 0); h.location = (0, 0.04, 0); h.parent = root
    for k in range(4):
        a = k * math.pi / 2 + math.pi / 4
        s = screw("goal-screw", Vector((r * math.cos(a), -0.03, r * math.sin(a))), r=0.012); s.parent = root
    root.location = (x, 0, z)
    return root

# ---------- scene ----------

def studio(width=6.0, height=4.2, res=(1500, 1050)):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"; sc.cycles.device = "CPU"; sc.cycles.samples = int(os.environ.get("MB_SAMPLES", "64")); sc.cycles.use_denoising = True
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.view_settings.view_transform = "AgX"; sc.view_settings.look = "AgX - Medium High Contrast"
    materials()
    # the plaster wall
    bpy.ops.mesh.primitive_plane_add(size=30)
    w = bpy.context.active_object; w.rotation_euler = (math.pi / 2, 0, 0); w.location = (0, WALL, 0)
    wm = bpy.data.materials.new("plaster"); nt, b = nodes(wm)
    b.inputs["Base Color"].default_value = (*srgb("#99908b"), 1); b.inputs["Roughness"].default_value = 0.92
    n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = 60; bump = nt.nodes.new("ShaderNodeBump"); bump.inputs["Strength"].default_value = 0.05
    nt.links.new(n.outputs["Fac"], bump.inputs["Height"]); nt.links.new(bump.outputs[0], b.inputs["Normal"])
    w.data.materials.append(wm)
    # key light: high, right and in front (the game's keyDirection 0.45, 0.6, 1), soft
    sun = bpy.data.lights.new("key", "SUN"); sun.energy = 3.2; sun.angle = math.radians(6); sun.color = (1, 0.95, 0.88)
    so = link(bpy.data.objects.new("key", sun))
    d = Vector((0.45, -1.0, 0.6)).normalized()
    so.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    world = bpy.data.worlds.new("w"); sc.world = world; world.use_nodes = True
    bg = world.node_tree.nodes["Background"]; bg.inputs[0].default_value = (*srgb("#9c8f8a"), 1); bg.inputs[1].default_value = 0.55
    cam = bpy.data.cameras.new("cam"); cam.lens_unit = "FOV"; cam.angle = math.radians(26)
    co = link(bpy.data.objects.new("cam", cam)); sc.camera = co
    dist = width / 2 / math.tan(math.radians(13))
    co.location = (0.35, -dist, 0.4); co.rotation_euler = (math.radians(90 - 3), 0, math.radians(2))
    return sc

def showcase(out):
    sc = studio()
    bar(-1.9, 1.1, 1.6, srgb("#e8453c"), 0.25)
    bar(-1.6, -0.25, 1.1, srgb("#3fb0f0"), -0.35)
    bumper(0.15, 0.95, 0.38, srgb("#f6c026"))
    bumper(0.6, -0.15, 0.24, srgb("#7bd148"))
    ramp(1.7, -1.1, 2.6, 0.5, srgb("#b25df0"), -0.12)
    hopper(1.9, 1.3)
    goal(-0.4, -1.35)
    sc.render.filepath = out
    bpy.ops.render.render(write_still=True)

def export_part(name, build):
    """One fixed part, built at the origin in a bare scene, written as MarbleJam/Parts/<name>.obj in the game's axes
    (y up, z toward the camera). The app swaps in its own materials by name (brass, steel, dark, rubber, goal-glow, goal-halo)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    materials()
    build()
    bpy.ops.object.select_all(action="DESELECT")
    for o in bpy.context.scene.objects:
        if o.type in ("MESH", "CURVE") and not o.hide_render:
            o.select_set(True)
    os.makedirs(PARTS, exist_ok=True)
    bpy.ops.wm.obj_export(filepath=os.path.join(PARTS, f"{name}.obj"), export_selected_objects=True, apply_modifiers=True,
                          forward_axis="NEGATIVE_Z", up_axis="Y", export_materials=True, export_normals=True, export_uv=True)
    # the .mtl only carries the material names: the app swaps in its own materials by name
    print("exported", name)

def export_all():
    export_part("screw", lambda: screw("screw", Vector((0, 0, 0)), r=0.018))
    export_part("rosette", lambda: rosette("rosette", (0, 0, 0)))
    export_part("hopper", lambda: hopper(0, 0))
    export_part("goal", lambda: goal(0, 0))

if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    if args and args[0] == "export":
        export_all()
    elif args and args[0] == "showcase":
        showcase(args[1] if len(args) > 1 else "/tmp/parts.png")
