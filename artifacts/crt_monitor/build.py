"""Build a period-accurate November 12, 1991 institutional CCTV / security CRT monitor.

Drop-in replacement for godot/assets/models/crt_monitor.glb:
- Blender front faces +Y (glTF -Z), matching AuxCRT_L/R in world.tscn and terminal.tscn.
- Base rests at z = -0.283, centered at x = +0.017, y = -0.006.
- Curved CRT glass apex sits at y ~= +0.318 so terminal.tscn's ScreenPhosphor (at y ~= +0.335)
  sits cleanly in front without clipping or z-fighting.
- Overall footprint: ~0.64m W x 0.72m D x 0.75m H (classic 14"-15" institutional broadcast/CCTV CRT
  scaled to match the existing Godot scene pivots).
"""
import math
import os
import sys
import json
import bpy
import bmesh
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "crt_monitor")
os.makedirs(ART, exist_ok=True)
sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", "blender-asset-qa", "scripts"))
import qa_check
import review_shots

# Drop-in alignment constants (matching original crt_monitor.glb pivots in world.tscn & terminal.tscn)
CX = 0.017
CY = -0.006
Z_BASE = -0.283  # desk contact plane

# Monitor body layout in local centered coords (before shifting by CX, CY)
# Total height ~0.75m -> Z from -0.283 to +0.467
Z_PED_H = 0.115              # swivel pedestal height -> body underside sits at z = -0.168
Z_BODY_BOT = Z_BASE + Z_PED_H  # -0.168
BODY_W = 0.630               # width X (-0.315..+0.315)
BODY_H = 0.620               # height Z (-0.168..+0.452)
Z_BODY_MID = Z_BODY_BOT + BODY_H * 0.5  # +0.142
Z_BODY_TOP = Z_BODY_BOT + BODY_H        # +0.452

# Front bezel & screen geometry (front face at +Y)
Y_FRONT_BEZEL = 0.345        # frontmost rim of the bezel (in local coords, +CY => +0.339 world)
Y_FRONT_SHELL_BACK = 0.120   # parting seam between front bezel shell and rear chassis
Y_REAR_MID = -0.175          # rear main housing back face
Y_REAR_NECK = -0.355         # tapered CRT electron-gun neck housing back face

# Screen aperture (4:3 aspect, centered slightly above body midpoint to leave room for 1991 control strip)
SCR_W = 0.456
SCR_H = 0.342
SCR_Z_CTR = Z_BODY_BOT + 0.358  # +0.190 (aligns with terminal.tscn ScreenPhosphor at z=0.186!)
Y_GLASS_BASE = Y_FRONT_BEZEL - 0.048  # recessed behind bezel rim
GLASS_BULGE = 0.028                   # authentic 1991 bulbous curved CRT glass (apex at +0.325 local = +0.319 world)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0


def make_material(name, base_color, roughness=0.5, metallic=0.0, specular=0.5, coat=0.0, emission=None, emission_strength=0.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = specular
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
    if emission is not None and "Emission Color" in bsdf.inputs:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def create_materials():
    """Create period-accurate 1991 institutional CRT base materials."""
    return {
        # Sun-aged warm institutional beige/putty ABS front bezel (classic 1989-1991 Sony/Panasonic/NEC)
        "bezel": make_material("M_BezelABS_1991", (0.56, 0.52, 0.44), roughness=0.52, metallic=0.0),
        # Slightly darker warm putty-grey rear molded chassis
        "rear": make_material("M_RearShell_1991", (0.45, 0.42, 0.36), roughness=0.58, metallic=0.0),
        # Dark slate-charcoal recessed inner screen mask & lower control strip
        "trim": make_material("M_ControlTrim_1991", (0.11, 0.115, 0.12), roughness=0.46, metallic=0.0),
        # Smoked anti-glare curved CRT phosphor glass (dark olive-charcoal tint)
        "glass": make_material("M_CRTGlass_1991", (0.045, 0.062, 0.055), roughness=0.12, metallic=0.0, specular=0.65, coat=0.35),
        # Brushed aluminum / anodized metal (badge plate, rear spec plate, knob caps)
        "metal": make_material("M_BrushedMetal_1991", (0.64, 0.63, 0.60), roughness=0.34, metallic=0.92),
        # Nickel-plated BNC connectors & rear screws
        "nickel": make_material("M_NickelBNC_1991", (0.76, 0.75, 0.72), roughness=0.22, metallic=0.98),
        # Dark vulcanized rubber (feet, power inlet housing, CRT gasket)
        "rubber": make_material("M_DarkRubber_1991", (0.06, 0.06, 0.062), roughness=0.78, metallic=0.0),
        # Tactile power button (warm off-white/slate) & rotary knobs
        "knob": make_material("M_RotaryKnob_1991", (0.17, 0.17, 0.175), roughness=0.40, metallic=0.0),
        # Amber/green institutional power LED lens (subtle unlit/low-glow emerald-amber)
        "led": make_material("M_PowerLED_1991", (0.18, 0.55, 0.24), roughness=0.18, metallic=0.0, emission=(0.18, 0.85, 0.32), emission_strength=1.2),
        # Deep dark interior recess behind vents/ports (prevents light leaks)
        "vent_dark": make_material("M_VentInterior_1991", (0.03, 0.03, 0.032), roughness=0.90, metallic=0.0),
    }


def link_bm(name, bm, mat, smooth=True, sharp_angle_deg=35.0):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    if mat is not None:
        me.materials.append(mat)
    # Apply smooth shading + sharp edges by angle
    if smooth:
        me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
        sh = me.attributes.get("sharp_edge") or me.attributes.new("sharp_edge", "BOOLEAN", "EDGE")
        bm_tmp = bmesh.new()
        bm_tmp.from_mesh(me)
        bm_tmp.edges.ensure_lookup_table()
        rad = math.radians(sharp_angle_deg)
        flags = [False] * len(bm_tmp.edges)
        for i, e in enumerate(bm_tmp.edges):
            if len(e.link_faces) == 2:
                if e.calc_face_angle(0.0) > rad:
                    flags[i] = True
            else:
                flags[i] = True
        bm_tmp.free()
        sh.data.foreach_set("value", flags)
    return ob


def add_beveled_box(bm, center, size, bevel=0.008, segments=2):
    """Create a closed beveled box inside bm."""
    sx, sy, sz = size
    mat = Matrix.Translation(Vector(center)) @ Matrix.Diagonal((sx, sy, sz, 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    verts = ret["verts"]
    edges = list({e for v in verts for e in v.link_edges})
    if bevel > 0.0:
        bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=bevel,
            offset_type="OFFSET",
            segments=segments,
            profile=0.5,
            affect="EDGES",
            clamp_overlap=True,
        )
    return ret


def build_front_bezel_frame(mats):
    """Build the thick 1991 injection-molded front bezel with a true recessed 4:3 CRT opening.

    Built as a watertight lofted ring (outer chamfered profile -> inner recessed CRT aperture)
    so there is zero z-fighting and authentic deep bezel walls framing the curved glass.
    """
    bm = bmesh.new()

    # Outer rectangle half-dims
    ox = BODY_W * 0.5
    oz_bot = Z_BODY_BOT
    oz_top = Z_BODY_TOP

    # Inner screen aperture half-dims
    ix = SCR_W * 0.5
    iz_bot = SCR_Z_CTR - SCR_H * 0.5
    iz_top = SCR_Z_CTR + SCR_H * 0.5

    def rounded_rect_pts(x_min, x_max, z_min, z_max, r, segs=4):
        """Counter-clockwise 2D (x, z) points for a rounded rectangle."""
        pts = []
        corners = [
            (x_max - r, z_max - r, 0.0, math.pi * 0.5),
            (x_min + r, z_max - r, math.pi * 0.5, math.pi),
            (x_min + r, z_min + r, math.pi, math.pi * 1.5),
            (x_max - r, z_min + r, math.pi * 1.5, math.pi * 2.0),
        ]
        for cx, cz, a0, a1 in corners:
            for k in range(segs + 1):
                a = a0 + (a1 - a0) * (k / segs)
                pts.append((cx + math.cos(a) * r, cz + math.sin(a) * r))
        return pts

    # Cross-section stations along the ring (all share exact same vertex count for clean quad bridging):
    # 0: back seam outer perimeter
    # 1: front-side outer shoulder (slightly inset chamfer)
    # 2: front face outer edge
    # 3: front face inner bezel edge (around screen)
    # 4: recessed inner bezel step (sloped inward toward CRT glass)
    # 5: deep inner lip behind glass perimeter (sealed closed by back cap)
    # 6: back inner wall connecting back to station 0 (watertight!)
    segs = 4
    rings_spec = [
        # (x_min, x_max, z_min, z_max, r, y)
        (-ox, ox, oz_bot, oz_top, 0.022, Y_FRONT_SHELL_BACK),                   # 0: rear seam outer
        (-ox, ox, oz_bot, oz_top, 0.022, Y_FRONT_BEZEL - 0.016),                # 1: outer front shoulder
        (-ox + 0.012, ox - 0.012, oz_bot + 0.012, oz_top - 0.012, 0.018, Y_FRONT_BEZEL),  # 2: front face outer
        (-ix - 0.016, ix + 0.016, iz_bot - 0.014, iz_top + 0.014, 0.022, Y_FRONT_BEZEL),  # 3: front face inner lip
        (-ix, ix, iz_bot, iz_top, 0.028, Y_GLASS_BASE + 0.008),                 # 4: sloped inner bezel wall
        (-ix + 0.008, ix - 0.008, iz_bot + 0.008, iz_top - 0.008, 0.024, Y_GLASS_BASE - 0.015),  # 5: behind glass edge
        (-ox + 0.028, ox - 0.028, oz_bot + 0.028, oz_top - 0.028, 0.018, Y_FRONT_SHELL_BACK),    # 6: inner back rim
    ]

    rings = []
    for x0, x1, z0, z1, r, y in rings_spec:
        pts = rounded_rect_pts(x0, x1, z0, z1, r, segs=segs)
        ring = [bm.verts.new((px + CX, y + CY, pz)) for (px, pz) in pts]
        rings.append(ring)

    n = len(rings[0])
    m = len(rings)
    for r_idx in range(m):
        rA = rings[r_idx]
        rB = rings[(r_idx + 1) % m]
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((rA[i], rA[j], rB[j], rB[i]))

    return link_bm("CRT_FrontBezel", bm, mats["bezel"], smooth=True, sharp_angle_deg=38.0)


def build_curved_crt_glass(mats):
    """Build a genuine 1991 pillow-curved 4:3 CRT glass tube (closed watertight shell)."""
    bm = bmesh.new()
    nx, nz = 18, 14
    half_w = SCR_W * 0.5 + 0.012
    half_h = SCR_H * 0.5 + 0.012

    front_grid = []
    back_grid = []
    for iz in range(nz + 1):
        v = (iz / nz) * 2.0 - 1.0  # -1..+1
        f_row = []
        b_row = []
        for ix in range(nx + 1):
            u = (ix / nx) * 2.0 - 1.0  # -1..+1
            # Classic 1991 spherical/pillow CRT bulge (stronger curvature near corners)
            r2 = u * u * 0.85 + v * v * 0.85
            bulge = GLASS_BULGE * max(0.0, 1.0 - 0.58 * r2 - 0.14 * (u * u * v * v))
            px = u * half_w + CX
            pz = SCR_Z_CTR + v * half_h
            py_front = Y_GLASS_BASE + bulge + CY
            py_back = Y_GLASS_BASE - 0.025 + CY
            f_row.append(bm.verts.new((px, py_front, pz)))
            b_row.append(bm.verts.new((px, py_back, pz)))
        front_grid.append(f_row)
        back_grid.append(b_row)

    # Front curved surface
    for iz in range(nz):
        for ix in range(nx):
            bm.faces.new((
                front_grid[iz][ix],
                front_grid[iz][ix + 1],
                front_grid[iz + 1][ix + 1],
                front_grid[iz + 1][ix],
            ))
    # Back cap (keeps tube manifold & blocks light)
    for iz in range(nz):
        for ix in range(nx):
            bm.faces.new((
                back_grid[iz][ix],
                back_grid[iz + 1][ix],
                back_grid[iz + 1][ix + 1],
                back_grid[iz][ix + 1],
            ))
    # Stitch perimeter
    for ix in range(nx):
        bm.faces.new((front_grid[0][ix], back_grid[0][ix], back_grid[0][ix + 1], front_grid[0][ix + 1]))
        bm.faces.new((front_grid[nz][ix + 1], back_grid[nz][ix + 1], back_grid[nz][ix], front_grid[nz][ix]))
    for iz in range(nz):
        bm.faces.new((front_grid[iz + 1][0], back_grid[iz + 1][0], back_grid[iz][0], front_grid[iz][0]))
        bm.faces.new((front_grid[iz][nx], back_grid[iz][nx], back_grid[iz + 1][nx], front_grid[iz + 1][nx]))

    return link_bm("CRT_GlassTube", bm, mats["glass"], smooth=True, sharp_angle_deg=55.0)


def build_rear_chassis(mats):
    """Build the iconic 1991 stepped, tapered rear CRT enclosure with parting seam & neck butt."""
    bm = bmesh.new()

    def rounded_rect_pts(x_min, x_max, z_min, z_max, r, segs=4):
        pts = []
        corners = [
            (x_max - r, z_max - r, 0.0, math.pi * 0.5),
            (x_min + r, z_max - r, math.pi * 0.5, math.pi),
            (x_min + r, z_min + r, math.pi, math.pi * 1.5),
            (x_max - r, z_min + r, math.pi * 1.5, math.pi * 2.0),
        ]
        for cx, cz, a0, a1 in corners:
            for k in range(segs + 1):
                a = a0 + (a1 - a0) * (k / segs)
                pts.append((cx + math.cos(a) * r, cz + math.sin(a) * r))
        return pts

    ox = BODY_W * 0.5
    oz_bot = Z_BODY_BOT
    oz_top = Z_BODY_TOP

    # Multi-station loft from front parting seam -> main body -> stepped taper -> CRT gun butt
    stations = [
        # Slight recessed parting groove at seam
        (-ox + 0.004, ox - 0.004, oz_bot + 0.004, oz_top - 0.004, 0.020, Y_FRONT_SHELL_BACK + 0.004),
        (-ox + 0.006, ox - 0.006, oz_bot + 0.006, oz_top - 0.006, 0.020, Y_FRONT_SHELL_BACK - 0.006),
        # Main rear shell shoulder (tapers gently backward)
        (-ox + 0.002, ox - 0.002, oz_bot + 0.002, oz_top - 0.002, 0.022, Y_FRONT_SHELL_BACK - 0.018),
        (-ox + 0.022, ox - 0.022, oz_bot + 0.016, oz_top - 0.024, 0.024, Y_REAR_MID + 0.015),
        (-ox + 0.036, ox - 0.036, oz_bot + 0.026, oz_top - 0.040, 0.024, Y_REAR_MID),
        # Stepped shoulder into CRT neck housing ("butt")
        (-0.205, 0.205, oz_bot + 0.075, oz_top - 0.105, 0.024, Y_REAR_MID - 0.010),
        (-0.185, 0.185, oz_bot + 0.095, oz_top - 0.125, 0.026, Y_REAR_NECK + 0.020),
        (-0.165, 0.165, oz_bot + 0.110, oz_top - 0.142, 0.022, Y_REAR_NECK),
    ]

    rings = []
    for x0, x1, z0, z1, r, y in stations:
        pts = rounded_rect_pts(x0, x1, z0, z1, r, segs=4)
        rings.append([bm.verts.new((px + CX, y + CY, pz)) for (px, pz) in pts])

    n = len(rings[0])
    for r_idx in range(len(rings) - 1):
        rA = rings[r_idx]
        rB = rings[r_idx + 1]
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((rA[i], rB[i], rB[j], rA[j]))

    # Cap front & rear ends so the rear chassis is completely watertight
    bm.faces.new(rings[0])
    bm.faces.new(list(reversed(rings[-1])))

    return link_bm("CRT_RearChassis", bm, mats["rear"], smooth=True, sharp_angle_deg=35.0)


def build_control_panel_and_hardware(mats):
    """Build 1991 tactile lower-front control strip: rotary knobs, chunky power switch, LED, speaker grille, badge."""
    objs = []

    # 1. Recessed dark control strip bar along lower front bezel
    strip_z = Z_BODY_BOT + 0.056
    strip_w = 0.540
    strip_h = 0.068
    strip_d = 0.024
    bm_strip = bmesh.new()
    add_beveled_box(
        bm_strip,
        (CX, Y_FRONT_BEZEL - 0.004 + CY, strip_z),
        (strip_w, strip_d, strip_h),
        bevel=0.004,
        segments=2,
    )
    objs.append(link_bm("CRT_ControlStrip", bm_strip, mats["trim"], smooth=True))

    # 2. Left-side slotted speaker grille bars (viewer's left = +X when facing +Y screen)
    bm_spk = bmesh.new()
    for i in range(9):
        sx = 0.235 - i * 0.011
        add_beveled_box(
            bm_spk,
            (sx + CX, Y_FRONT_BEZEL + 0.008 + CY, strip_z),
            (0.0055, 0.006, 0.044),
            bevel=0.001,
            segments=1,
        )
    objs.append(link_bm("CRT_SpeakerGrille", bm_spk, mats["vent_dark"], smooth=True))

    # 3. Metallic institutional model badge plate (viewer's left-center)
    bm_badge = bmesh.new()
    add_beveled_box(
        bm_badge,
        (0.085 + CX, Y_FRONT_BEZEL + 0.009 + CY, strip_z + 0.004),
        (0.082, 0.005, 0.022),
        bevel=0.0015,
        segments=1,
    )
    objs.append(link_bm("CRT_ModelBadge", bm_badge, mats["metal"], smooth=True))

    # 4. Four 1991 knurled rotary analog knobs (BRIGHT, CONTRAST, H-HOLD, V-HOLD) with tuned tick marks
    bm_knobs = bmesh.new()
    bm_caps = bmesh.new()
    knob_specs = [
        (-0.020, 28.0),
        (-0.064, -15.0),
        (-0.108, 8.0),
        (-0.152, -32.0),
    ]
    for kx, tick_deg in knob_specs:
        # Outer knurled cylinder pointing along +Y
        mat_cyl = (
            Matrix.Translation((kx + CX, Y_FRONT_BEZEL + 0.014 + CY, strip_z))
            @ Matrix.Rotation(math.radians(90.0), 4, "X")
        )
        bmesh.ops.create_cone(
            bm_knobs,
            cap_ends=True,
            cap_tris=False,
            segments=16,
            radius1=0.0135,
            radius2=0.0120,
            depth=0.020,
            matrix=mat_cyl,
        )
        # Brushed aluminum face cap (embedded 2mm into knob front to avoid back-to-back face warning)
        mat_cap = (
            Matrix.Translation((kx + CX, Y_FRONT_BEZEL + 0.0235 + CY, strip_z))
            @ Matrix.Rotation(math.radians(90.0), 4, "X")
        )
        bmesh.ops.create_cone(
            bm_caps,
            cap_ends=True,
            cap_tris=False,
            segments=16,
            radius1=0.0095,
            radius2=0.0090,
            depth=0.005,
            matrix=mat_cap,
        )
        # Indicator notch bar on the knob face
        ang = math.radians(tick_deg)
        tx = kx + CX + math.sin(ang) * 0.0042
        tz = strip_z + math.cos(ang) * 0.0042
        mat_tick = (
            Matrix.Translation((tx, Y_FRONT_BEZEL + 0.0260 + CY, tz))
            @ Matrix.Rotation(-ang, 4, "Y")
            @ Matrix.Diagonal((0.0020, 0.0022, 0.0065, 1.0))
        )
        bmesh.ops.create_cube(bm_knobs, size=1.0, matrix=mat_tick)
    objs.append(link_bm("CRT_RotaryKnobs", bm_knobs, mats["knob"], smooth=True))
    objs.append(link_bm("CRT_RotaryKnobCaps", bm_caps, mats["metal"], smooth=True))

    # 5. Chunky 1991 square mechanical push-button power switch + bezel surround (viewer's right = -X)
    bm_pwr = bmesh.new()
    # Surround collar
    add_beveled_box(
        bm_pwr,
        (-0.228 + CX, Y_FRONT_BEZEL + 0.009 + CY, strip_z),
        (0.036, 0.008, 0.036),
        bevel=0.002,
        segments=1,
    )
    # Push button plunger
    add_beveled_box(
        bm_pwr,
        (-0.228 + CX, Y_FRONT_BEZEL + 0.017 + CY, strip_z),
        (0.025, 0.014, 0.025),
        bevel=0.0025,
        segments=2,
    )
    objs.append(link_bm("CRT_PowerSwitch", bm_pwr, mats["bezel"], smooth=True))

    # 6. Recessed emerald/amber power indicator LED lens next to power switch
    bm_led = bmesh.new()
    mat_led = (
        Matrix.Translation((-0.194 + CX, Y_FRONT_BEZEL + 0.010 + CY, strip_z))
        @ Matrix.Rotation(math.radians(90.0), 4, "X")
    )
    bmesh.ops.create_cone(
        bm_led,
        cap_ends=True,
        cap_tris=False,
        segments=12,
        radius1=0.0055,
        radius2=0.0045,
        depth=0.008,
        matrix=mat_led,
    )
    objs.append(link_bm("CRT_PowerLED", bm_led, mats["led"], smooth=True))

    return objs


def build_cooling_vents_and_rear_io(mats):
    """Build top/side cooling vent louver fins + recessed rear BNC/IEC I/O bay & 1991 spec plate."""
    objs = []

    # 1. Top & side cooling vent louver bays aligned to the rear chassis taper angles
    top_slope = math.atan2(0.022, 0.262)  # ~4.8 deg downward toward -Y
    side_slope = math.atan2(0.020, 0.262)  # ~4.4 deg inward toward -Y

    def add_oriented_box(bm_t, center, size, rot_euler, bevel=0.0015, segments=1):
        sx, sy, sz = size
        rx, ry, rz = rot_euler
        mat = (
            Matrix.Translation(Vector(center))
            @ Matrix.Rotation(rz, 4, "Z")
            @ Matrix.Rotation(ry, 4, "Y")
            @ Matrix.Rotation(rx, 4, "X")
            @ Matrix.Diagonal((sx, sy, sz, 1.0))
        )
        ret = bmesh.ops.create_cube(bm_t, size=1.0, matrix=mat)
        if bevel > 0.0:
            edges = list({e for v in ret["verts"] for e in v.link_edges})
            bmesh.ops.bevel(
                bm_t, geom=edges, offset=bevel, offset_type="OFFSET",
                segments=segments, profile=0.5, affect="EDGES", clamp_overlap=True,
            )

    bm_vents = bmesh.new()
    # Top dark vent backing plate tilted flush with top slope
    add_oriented_box(
        bm_vents,
        (CX, -0.025 + CY, Z_BODY_TOP - 0.017),
        (0.415, 0.185, 0.016),
        (top_slope, 0.0, 0.0),
        bevel=0.002,
    )
    # Left & right side vent backing plates tilted flush with side taper
    for side in (-1.0, 1.0):
        add_oriented_box(
            bm_vents,
            (side * (BODY_W * 0.5 - 0.016) + CX, -0.025 + CY, Z_BODY_MID + 0.065),
            (0.018, 0.172, 0.236),
            (0.0, 0.0, side * side_slope),
            bevel=0.002,
        )
    objs.append(link_bm("CRT_VentBacking", bm_vents, mats["vent_dark"], smooth=True))

    # Raised louvers over top & side vent bays following the exact taper
    bm_louvers = bmesh.new()
    for i in range(9):
        dy = 0.075 - i * 0.019
        vy = -0.025 + dy
        vz = (Z_BODY_TOP - 0.011) + dy * math.tan(top_slope)
        add_oriented_box(
            bm_louvers,
            (CX, vy + CY, vz),
            (0.405, 0.0075, 0.010),
            (top_slope, 0.0, 0.0),
            bevel=0.0012,
        )
    for side in (-1.0, 1.0):
        for i in range(10):
            vz = Z_BODY_MID - 0.038 + i * 0.0225
            add_oriented_box(
                bm_louvers,
                (side * (BODY_W * 0.5 - 0.010) + CX, -0.025 + CY, vz),
                (0.010, 0.162, 0.0075),
                (0.0, 0.0, side * side_slope),
                bevel=0.0012,
            )
    objs.append(link_bm("CRT_VentLouvers", bm_louvers, mats["rear"], smooth=True))

    # 2. Recessed rear I/O panel bay on the back of the CRT neck butt
    io_z = Z_BODY_BOT + 0.215
    bm_io = bmesh.new()
    add_beveled_box(
        bm_io,
        (CX, Y_REAR_NECK + 0.004 + CY, io_z),
        (0.240, 0.018, 0.125),
        bevel=0.003,
        segments=1,
    )
    objs.append(link_bm("CRT_RearIOPanel", bm_io, mats["trim"], smooth=True))

    # 3. Dual nickel-plated BNC composite video IN / LOOP-OUT connectors (embedded cleanly into I/O panel)
    bm_bnc = bmesh.new()
    for bx in (-0.075, -0.032):
        # Hex nut collar
        mat_hex = (
            Matrix.Translation((bx + CX, Y_REAR_NECK - 0.006 + CY, io_z + 0.018))
            @ Matrix.Rotation(math.radians(90.0), 4, "X")
        )
        bmesh.ops.create_cone(
            bm_bnc, cap_ends=True, cap_tris=False, segments=6,
            radius1=0.010, radius2=0.010, depth=0.012, matrix=mat_hex
        )
        # BNC barrel
        mat_bar = (
            Matrix.Translation((bx + CX, Y_REAR_NECK - 0.018 + CY, io_z + 0.018))
            @ Matrix.Rotation(math.radians(90.0), 4, "X")
        )
        bmesh.ops.create_cone(
            bm_bnc, cap_ends=True, cap_tris=False, segments=12,
            radius1=0.0068, radius2=0.0065, depth=0.020, matrix=mat_bar
        )
    # 75-ohm toggle stud
    mat_tog = (
        Matrix.Translation((0.008 + CX, Y_REAR_NECK - 0.010 + CY, io_z + 0.018))
        @ Matrix.Rotation(math.radians(90.0), 4, "X")
    )
    bmesh.ops.create_cone(
        bm_bnc, cap_ends=True, cap_tris=False, segments=8,
        radius1=0.004, radius2=0.003, depth=0.018, matrix=mat_tog
    )
    # Four rear chassis corner screw heads (classic 1991 Philips service screws)
    for sx in (-0.235, 0.235):
        for sz in (Z_BODY_BOT + 0.060, Z_BODY_TOP - 0.075):
            mat_scr = (
                Matrix.Translation((sx + CX, Y_REAR_MID - 0.001 + CY, sz))
                @ Matrix.Rotation(math.radians(90.0), 4, "X")
            )
            bmesh.ops.create_cone(
                bm_bnc, cap_ends=True, cap_tris=False, segments=8,
                radius1=0.0075, radius2=0.0065, depth=0.008, matrix=mat_scr
            )
    objs.append(link_bm("CRT_BNCConnectors", bm_bnc, mats["nickel"], smooth=True))

    # 4. AC IEC C14 power inlet shroud (right side of rear I/O bay, embedded 3mm into panel)
    bm_iec = bmesh.new()
    add_beveled_box(
        bm_iec,
        (0.068 + CX, Y_REAR_NECK - 0.006 + CY, io_z + 0.012),
        (0.044, 0.020, 0.030),
        bevel=0.002,
        segments=1,
    )
    objs.append(link_bm("CRT_PowerInlet", bm_iec, mats["rubber"], smooth=True))

    # 5. Stamped brushed-metal rear serial/spec plate (1991 institutional asset plate)
    bm_spec = bmesh.new()
    add_beveled_box(
        bm_spec,
        (CX, Y_REAR_NECK - 0.006 + CY, io_z - 0.036),
        (0.155, 0.005, 0.032),
        bevel=0.001,
        segments=1,
    )
    objs.append(link_bm("CRT_RearSpecPlate", bm_spec, mats["metal"], smooth=True))

    return objs


def build_swivel_pedestal(mats):
    """Build a heavy-duty 1991 tilt-and-swivel CRT pedestal base resting solidly at z = Z_BASE."""
    objs = []

    # 1. Wide sculpted circular swivel base plate (sits at Z_BASE + 0.008 rubber feet clearance)
    bm_ped = bmesh.new()
    base_z = Z_BASE + 0.008
    # Lower swivel disc
    mat_disc = Matrix.Translation((CX, 0.020 + CY, base_z + 0.018))
    bmesh.ops.create_cone(
        bm_ped, cap_ends=True, cap_tris=False, segments=32,
        radius1=0.225, radius2=0.200, depth=0.036, matrix=mat_disc
    )
    # Central swivel collar
    mat_col = Matrix.Translation((CX, 0.020 + CY, base_z + 0.052))
    bmesh.ops.create_cone(
        bm_ped, cap_ends=True, cap_tris=False, segments=28,
        radius1=0.145, radius2=0.125, depth=0.040, matrix=mat_col
    )
    # Upper tilt cradle saddle embedded cleanly into underside of monitor body (overlap >= 12mm so zero floating)
    add_beveled_box(
        bm_ped,
        (CX, 0.020 + CY, Z_BODY_BOT - 0.012),
        (0.320, 0.280, 0.056),
        bevel=0.008,
        segments=2,
    )
    objs.append(link_bm("CRT_SwivelPedestal", bm_ped, mats["rear"], smooth=True, sharp_angle_deg=35.0))

    # 2. Four dark vulcanized rubber feet contacting the desk plane at exactly Z_BASE (-0.283)
    bm_feet = bmesh.new()
    foot_r = 0.178
    for ang_deg in (45, 135, 225, 315):
        a = math.radians(ang_deg)
        fx = CX + math.cos(a) * foot_r
        fy = 0.020 + CY + math.sin(a) * foot_r
        mat_f = Matrix.Translation((fx, fy, Z_BASE + 0.007))
        bmesh.ops.create_cone(
            bm_feet, cap_ends=True, cap_tris=False, segments=12,
            radius1=0.024, radius2=0.022, depth=0.014, matrix=mat_f
        )
    objs.append(link_bm("CRT_RubberFeet", bm_feet, mats["rubber"], smooth=True))

    return objs


def main():
    clear_scene()
    mats = create_materials()

    objs = []
    objs.append(build_front_bezel_frame(mats))
    objs.append(build_curved_crt_glass(mats))
    objs.append(build_rear_chassis(mats))
    objs.extend(build_control_panel_and_hardware(mats))
    objs.extend(build_cooling_vents_and_rear_io(mats))
    objs.extend(build_swivel_pedestal(mats))

    # Apply transforms cleanly on all parts
    bpy.ops.object.select_all(action="DESELECT")
    for ob in objs:
        ob.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Save base blend
    base_blend = os.path.join(ART, "crt_monitor_base.blend")
    bpy.ops.wm.save_as_mainfile(filepath=base_blend)

    # Run QA check on base geometry
    names = [o.name for o in objs]
    qa = qa_check.run(objects=names, profile="game")
    with open(os.path.join(ART, "qa_base.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)

    # Render base review sheets (random color per part + wireframe)
    review_shots.run(objects=names, out=os.path.join(ART, "review_base_random.png"), mode="random", res=512)
    review_shots.run(objects=names, out=os.path.join(ART, "review_base_wire.png"), mode="wire", res=512)

    # Compute overall bounding box & tri count
    all_bb = [o.matrix_world @ Vector(c) for o in objs for c in o.bound_box]
    mins = [round(min(v[i] for v in all_bb), 4) for i in range(3)]
    maxs = [round(max(v[i] for v in all_bb), 4) for i in range(3)]
    dims = [round(maxs[i] - mins[i], 4) for i in range(3)]
    total_tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in objs)

    summary = {
        "ok": True,
        "base_blend": base_blend,
        "objects": len(objs),
        "total_tris": total_tris,
        "min": mins,
        "max": maxs,
        "dims": dims,
        "qa_pass": qa["pass"],
        "qa_errors": qa["errors"],
        "qa_warnings": qa["warnings"],
    }
    print("@@JSON@@" + json.dumps(summary))


if __name__ == "__main__":
    main()
