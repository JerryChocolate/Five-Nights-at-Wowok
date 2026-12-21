import bpy
import bmesh
import math
import os
import json
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "generator")
os.makedirs(ART, exist_ok=True)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0


def make_mat(name, color, metallic=0.0, roughness=0.5, emission=None, emission_strength=0.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if emission is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def add_box(bm, center, size, mat_idx=0, bevel=0.0, bevel_segs=1, rot_euler=None):
    cx, cy, cz = center
    sx, sy, sz = size
    rot = Matrix.Identity(4)
    if rot_euler:
        rx, ry, rz = rot_euler
        rot = (
            Matrix.Rotation(rz, 4, "Z")
            @ Matrix.Rotation(ry, 4, "Y")
            @ Matrix.Rotation(rx, 4, "X")
        )
    mat = Matrix.Translation((cx, cy, cz)) @ rot @ Matrix.Diagonal((sx, sy, sz, 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    vset = set(ret["verts"])
    faces = [f for f in bm.faces if all(v in vset for v in f.verts)]
    for f in faces:
        f.material_index = mat_idx
    if bevel > 0.0:
        edges = list({e for f in faces for e in f.edges})
        bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=bevel,
            offset_type="OFFSET",
            segments=bevel_segs,
            profile=0.5,
            affect="EDGES",
            clamp_overlap=True,
        )
        for f in bm.faces:
            if f.material_index == 0 and mat_idx != 0 and any(v in vset for v in f.verts):
                f.material_index = mat_idx
    return ret["verts"]


def add_cylinder(bm, center, radius, depth, segments=16, axis="Z", mat_idx=0, radius2=None):
    if radius2 is None:
        radius2 = radius
    if axis == "Z":
        rot = Matrix.Identity(4)
    elif axis == "Y":
        rot = Matrix.Rotation(math.radians(90), 4, "X")
    elif axis == "X":
        rot = Matrix.Rotation(math.radians(90), 4, "Y")
    else:
        rot = Matrix.Identity(4)
    mat = Matrix.Translation(center) @ rot
    ret = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=True,
        segments=segments,
        radius1=radius,
        radius2=radius2,
        depth=depth,
        matrix=mat,
    )
    vset = set(ret["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
    return ret["verts"]


def add_tube(bm, points, radius=0.018, segments=8, mat_idx=0):
    """Build a closed manifold tube along a 3D polyline."""
    if len(points) < 2:
        return
    pts = [Vector(p) for p in points]
    rings = []
    for i, p in enumerate(pts):
        if i == 0:
            tangent = (pts[1] - pts[0]).normalized()
        elif i == len(pts) - 1:
            tangent = (pts[-1] - pts[-2]).normalized()
        else:
            t1 = (pts[i] - pts[i - 1]).normalized()
            t2 = (pts[i + 1] - pts[i]).normalized()
            tangent = (t1 + t2).normalized()
            if tangent.length < 1e-4:
                tangent = t1
        up = Vector((0, 0, 1)) if abs(tangent.z) < 0.9 else Vector((1, 0, 0))
        side = tangent.cross(up).normalized()
        binorm = side.cross(tangent).normalized()
        ring = []
        for s in range(segments):
            ang = 2.0 * math.pi * s / segments
            offset = (side * math.cos(ang) + binorm * math.sin(ang)) * radius
            ring.append(bm.verts.new(p + offset))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for s in range(segments):
            sn = (s + 1) % segments
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = mat_idx

    c0 = sum((v.co for v in rings[0]), Vector()) / len(rings[0])
    vc0 = bm.verts.new(c0)
    for s in range(segments):
        sn = (s + 1) % segments
        f = bm.faces.new((vc0, rings[0][sn], rings[0][s]))
        f.material_index = mat_idx

    c1 = sum((v.co for v in rings[-1]), Vector()) / len(rings[-1])
    vc1 = bm.verts.new(c1)
    for s in range(segments):
        sn = (s + 1) % segments
        f = bm.faces.new((vc1, rings[-1][s], rings[-1][sn]))
        f.material_index = mat_idx


def build_generator():
    clear_scene()

    # Material palette for realistic 1998 industrial diesel generator
    mats = [
        make_mat("M_CageYellow", (0.68, 0.48, 0.10), metallic=0.25, roughness=0.48),       # 0: Industrial yellow-ochre steel
        make_mat("M_SkidDarkSteel", (0.10, 0.11, 0.12), metallic=0.45, roughness=0.55),    # 1: Heavy black/charcoal skid & fuel tank
        make_mat("M_CastIron", (0.14, 0.15, 0.17), metallic=0.72, roughness=0.56),         # 2: Oiled cast-iron diesel block
        make_mat("M_AlternatorGreen", (0.14, 0.22, 0.20), metallic=0.35, roughness=0.46),  # 3: Industrial slate-green dynamo & control box
        make_mat("M_ExhaustRust", (0.24, 0.15, 0.10), metallic=0.52, roughness=0.68),      # 4: Heat-oxidized exhaust & muffler
        make_mat("M_Aluminum", (0.58, 0.60, 0.62), metallic=0.88, roughness=0.36),         # 5: Brushed aluminum/steel fittings
        make_mat("M_BrassCopper", (0.64, 0.45, 0.18), metallic=0.90, roughness=0.34),      # 6: Brass fuel cap / copper lines
        make_mat("M_Rubber", (0.045, 0.048, 0.052), metallic=0.0, roughness=0.84),         # 7: Hoses, anti-vib pads, battery case
        make_mat("M_RedIndustrial", (0.62, 0.10, 0.08), metallic=0.15, roughness=0.42),    # 8: Oil filter, E-stop button, battery + cap
        make_mat("M_GaugeGlow", (0.95, 0.78, 0.42), metallic=0.0, roughness=0.2,
                 emission=(1.0, 0.76, 0.35), emission_strength=1.0),                       # 9: Warm vintage backlit analog gauges
        make_mat("M_HazardPlate", (0.76, 0.62, 0.14), metallic=0.1, roughness=0.52),       # 10: Warning nameplate
    ]

    bm = bmesh.new()

    # Target dimensions (Blender meters):
    # X: -0.45 to +0.45 (0.90 m wide; +X = control panel facing East in Godot)
    # Y: -0.78 to +0.78 (1.56 m long along Godot Z; -Y = radiator front, +Y = alternator rear)
    # Z:  0.00 to  1.14 (1.14 m tall, ground at Z=0.0)

    # ------------------------------------------------------------------
    # 1. ANTI-VIBRATION RUBBER PADS, SKID BASE & BELLY FUEL TANK
    # ------------------------------------------------------------------
    for sx in (-0.36, 0.36):
        for sy in (-0.64, 0.64):
            add_box(bm, (sx, sy, 0.016), (0.11, 0.14, 0.032), mat_idx=7, bevel=0.003)

    # Twin longitudinal skid beams (Z = 0.032 to 0.132)
    for sx in (-0.37, 0.37):
        add_box(bm, (sx, 0.0, 0.082), (0.095, 1.54, 0.100), mat_idx=1, bevel=0.005)
    # Front & rear skid cross-beams (inset 4mm in Z height to avoid coplanar z-fighting)
    for sy in (-0.72, 0.72):
        add_box(bm, (0.0, sy, 0.082), (0.68, 0.085, 0.090), mat_idx=1, bevel=0.004)
    # Integrated belly diesel fuel tank between skids (Z = 0.045 to 0.215)
    add_box(bm, (0.0, 0.0, 0.130), (0.66, 1.34, 0.170), mat_idx=1, bevel=0.006)
    # Fuel filler neck & brass cap on +X front-side
    add_cylinder(bm, (0.28, -0.52, 0.245), radius=0.036, depth=0.070, segments=14, axis="Z", mat_idx=1)
    add_cylinder(bm, (0.28, -0.52, 0.288), radius=0.044, depth=0.022, segments=14, axis="Z", mat_idx=6)
    # Fuel sight gauge strip on +X side of belly tank
    add_box(bm, (0.338, -0.34, 0.145), (0.018, 0.036, 0.105), mat_idx=5)

    # ------------------------------------------------------------------
    # 2. INDUSTRIAL YELLOW ROLL-CAGE PROTECTIVE FRAME (Z = 0.13 to 1.07)
    # ------------------------------------------------------------------
    cage_x = 0.405
    cage_y = 0.735
    tube_r = 0.022
    # 4 corner upright posts (Z = 0.12 to 1.05)
    for sx in (-1, 1):
        for sy in (-1, 1):
            add_cylinder(bm, (sx * cage_x, sy * cage_y, 0.585), radius=tube_r, depth=0.94, segments=10, axis="Z", mat_idx=0)
    # Top longitudinal rails (along Y, slightly larger Z center)
    for sx in (-1, 1):
        add_cylinder(bm, (sx * cage_x, 0.0, 1.055), radius=tube_r, depth=cage_y * 2.0 + 0.02, segments=10, axis="Y", mat_idx=0)
    # Top cross rails (front, mid-lift, rear)
    for sy in (-cage_y, 0.02, cage_y):
        add_cylinder(bm, (0.0, sy, 1.055), radius=tube_r * 0.92, depth=cage_x * 2.0 + 0.01, segments=10, axis="X", mat_idx=0)
    # Mid-height side bumper guard rail on -X side
    add_cylinder(bm, (-cage_x, 0.0, 0.56), radius=0.016, depth=cage_y * 2.0 - 0.02, segments=8, axis="Y", mat_idx=0)
    # Central top steel lifting eye bracket (Z = 1.055 to 1.135)
    add_box(bm, (0.0, 0.02, 1.082), (0.14, 0.042, 0.036), mat_idx=0, bevel=0.003)
    add_cylinder(bm, (0.0, 0.02, 1.116), radius=0.028, depth=0.022, segments=12, axis="Y", mat_idx=5)

    # ------------------------------------------------------------------
    # 3. FRONT RADIATOR & COOLING SHROUD (Y = -0.68 to -0.52, Z = 0.21..0.95)
    # ------------------------------------------------------------------
    rad_y = -0.60
    # Outer yellow radiator housing frame
    add_box(bm, (0.0, rad_y, 0.58), (0.64, 0.15, 0.72), mat_idx=0, bevel=0.008)
    # Dark radiator core recessed slightly proud on front (-Y)
    add_box(bm, (0.0, rad_y - 0.072, 0.57), (0.54, 0.020, 0.60), mat_idx=1)
    # Horizontal radiator protective grille slats (11 slats)
    for i in range(11):
        gz = 0.30 + i * 0.054
        add_box(bm, (0.0, rad_y - 0.084, gz), (0.56, 0.012, 0.014), mat_idx=1)
    # Top radiator pressure cap
    add_cylinder(bm, (-0.16, rad_y, 0.955), radius=0.034, depth=0.034, segments=12, axis="Z", mat_idx=5)
    # Fan shroud cone connecting radiator to engine front
    add_cylinder(bm, (0.0, -0.47, 0.54), radius=0.22, radius2=0.17, depth=0.14, segments=16, axis="Y", mat_idx=1)

    # ------------------------------------------------------------------
    # 4. 4-CYLINDER CAST-IRON DIESEL ENGINE BLOCK (Y = -0.42 to +0.16)
    # ------------------------------------------------------------------
    # Oil pan / sump sitting on rubber engine mounts (Z = 0.21 to 0.35)
    add_box(bm, (0.0, -0.14, 0.28), (0.36, 0.56, 0.14), mat_idx=2, bevel=0.006)
    for sx in (-0.22, 0.22):
        for sy in (-0.34, 0.06):
            add_box(bm, (sx, sy, 0.24), (0.10, 0.07, 0.06), mat_idx=1)
    # Lower cast-iron crankcase block (Z = 0.34 to 0.62)
    add_box(bm, (0.0, -0.14, 0.48), (0.34, 0.54, 0.29), mat_idx=2, bevel=0.008)
    # Side cooling/stiffening ribs on engine block
    for i in range(5):
        rz = 0.38 + i * 0.048
        add_box(bm, (0.0, -0.14, rz), (0.37, 0.48, 0.014), mat_idx=2)
    # Cylinder head (Z = 0.61 to 0.74)
    add_box(bm, (0.0, -0.14, 0.675), (0.32, 0.52, 0.135), mat_idx=2, bevel=0.006)
    # Bolted aluminum rocker/valve cover (Z = 0.735 to 0.835)
    add_box(bm, (0.0, -0.14, 0.785), (0.25, 0.48, 0.105), mat_idx=5, bevel=0.010)
    # Oil filler cap on top of valve cover
    add_cylinder(bm, (0.0, -0.28, 0.850), radius=0.030, depth=0.032, segments=12, axis="Z", mat_idx=7)
    # 4 cylinder head bolt bosses along valve cover
    for sy in (-0.32, -0.20, -0.08, 0.04):
        add_cylinder(bm, (0.0, sy, 0.840), radius=0.011, depth=0.016, segments=6, axis="Z", mat_idx=2)

    # Front pulley & belt drive (Y = -0.44)
    add_cylinder(bm, (0.0, -0.43, 0.44), radius=0.085, depth=0.045, segments=16, axis="Y", mat_idx=1)
    add_cylinder(bm, (0.0, -0.43, 0.60), radius=0.055, depth=0.045, segments=14, axis="Y", mat_idx=5)

    # Coolant hoses (upper & lower) from radiator to engine
    add_tube(bm, [(0.12, -0.54, 0.76), (0.14, -0.46, 0.78), (0.10, -0.36, 0.71)], radius=0.022, segments=8, mat_idx=7)
    add_tube(bm, [(-0.15, -0.54, 0.34), (-0.18, -0.44, 0.34), (-0.14, -0.35, 0.40)], radius=0.022, segments=8, mat_idx=7)

    # Spin-on RED industrial oil filter + fuel filter + copper fuel lines (+X / -X sides)
    add_cylinder(bm, (0.22, -0.28, 0.44), radius=0.048, depth=0.145, segments=14, axis="Z", mat_idx=8)
    add_box(bm, (0.18, -0.28, 0.515), (0.09, 0.08, 0.035), mat_idx=5)
    add_cylinder(bm, (0.21, -0.14, 0.46), radius=0.038, depth=0.130, segments=12, axis="Z", mat_idx=5)
    add_box(bm, (0.18, -0.14, 0.530), (0.08, 0.07, 0.030), mat_idx=2)
    # Brass/copper injection pump & 4 fuel injector tubes
    add_box(bm, (0.19, -0.02, 0.52), (0.08, 0.16, 0.09), mat_idx=6, bevel=0.004)
    for sy in (-0.30, -0.20, -0.10, 0.00):
        add_tube(bm, [(0.20, sy * 0.5 - 0.02, 0.56), (0.23, sy, 0.66), (0.14, sy, 0.71)], radius=0.0055, segments=6, mat_idx=6)

    # Cylindrical air filter canister on -X side + rubber intake duct
    add_cylinder(bm, (-0.27, -0.24, 0.74), radius=0.092, depth=0.28, segments=16, axis="Y", mat_idx=1)
    add_cylinder(bm, (-0.27, -0.385, 0.74), radius=0.055, depth=0.032, segments=14, axis="Y", mat_idx=7)
    add_tube(bm, [(-0.27, -0.10, 0.74), (-0.25, -0.02, 0.74), (-0.14, -0.04, 0.70)], radius=0.032, segments=8, mat_idx=7)

    # ------------------------------------------------------------------
    # 5. EXHAUST MANIFOLD, HEAT-SHIELDED MUFFLER & VERTICAL STACK
    # ------------------------------------------------------------------
    # 4 exhaust runners from -X cylinder head into collector
    for sy in (-0.30, -0.20, -0.10, 0.00):
        add_tube(bm, [(-0.15, sy, 0.67), (-0.24, sy, 0.67), (-0.25, sy, 0.62)], radius=0.020, segments=8, mat_idx=4)
    add_cylinder(bm, (-0.25, -0.15, 0.61), radius=0.034, depth=0.38, segments=12, axis="Y", mat_idx=4)
    # Riser pipe up to horizontal muffler
    add_tube(bm, [(-0.25, 0.03, 0.61), (-0.24, 0.08, 0.74), (-0.14, 0.08, 0.93)], radius=0.030, segments=10, mat_idx=4)
    # Large cylindrical industrial muffler (Z = 0.93, along Y)
    add_cylinder(bm, (-0.14, -0.18, 0.94), radius=0.098, depth=0.52, segments=16, axis="Y", mat_idx=4)
    # Muffler mounting strap bands
    for sy in (-0.34, -0.02):
        add_cylinder(bm, (-0.14, sy, 0.94), radius=0.104, depth=0.024, segments=16, axis="Y", mat_idx=5)
        add_box(bm, (-0.14, sy, 0.855), (0.026, 0.016, 0.08), mat_idx=5)
    # Exhaust outlet pipe with angled tailpipe + rain flapper
    add_tube(bm, [(-0.14, -0.44, 0.94), (-0.14, -0.50, 1.04), (-0.14, -0.52, 1.12)], radius=0.028, segments=10, mat_idx=4)
    add_cylinder(bm, (-0.14, -0.52, 1.121), radius=0.036, depth=0.008, segments=12, axis="Z", mat_idx=5)

    # ------------------------------------------------------------------
    # 6. HEAVY AC ALTERNATOR / DYNAMO HEAD (Y = +0.14 to +0.66)
    # ------------------------------------------------------------------
    # Flywheel bellhousing coupling (Y = +0.16)
    add_cylinder(bm, (0.0, 0.17, 0.49), radius=0.235, depth=0.12, segments=20, axis="Y", mat_idx=2)
    # Main cylindrical dynamo body (slate-green enamel)
    add_cylinder(bm, (0.0, 0.41, 0.49), radius=0.215, depth=0.38, segments=20, axis="Y", mat_idx=3)
    # Alternator cooling ribs (4 circumferential rings)
    for sy in (0.28, 0.36, 0.44, 0.52):
        add_cylinder(bm, (0.0, sy, 0.49), radius=0.226, depth=0.018, segments=20, axis="Y", mat_idx=3)
    # Rear vented end-bell cap
    add_cylinder(bm, (0.0, 0.625, 0.49), radius=0.185, radius2=0.135, depth=0.08, segments=18, axis="Y", mat_idx=1)
    # Alternator support pedestal onto skid
    add_box(bm, (0.0, 0.42, 0.25), (0.34, 0.28, 0.12), mat_idx=1, bevel=0.004)
    # Top terminal junction box on dynamo
    add_box(bm, (0.0, 0.40, 0.745), (0.24, 0.22, 0.11), mat_idx=3, bevel=0.005)
    # Armored power cable conduit from dynamo box to control panel
    add_tube(bm, [(0.11, 0.40, 0.74), (0.26, 0.34, 0.74), (0.31, 0.16, 0.72)], radius=0.020, segments=8, mat_idx=7)

    # ------------------------------------------------------------------
    # 7. 12V STARTER BATTERY & CABLES (-X REAR CORNER)
    # ------------------------------------------------------------------
    add_box(bm, (-0.25, 0.48, 0.23), (0.20, 0.28, 0.03), mat_idx=1)  # Steel tray
    add_box(bm, (-0.25, 0.48, 0.34), (0.175, 0.25, 0.195), mat_idx=7, bevel=0.005)  # Battery case
    add_box(bm, (-0.25, 0.48, 0.448), (0.188, 0.264, 0.024), mat_idx=1)  # Battery top lid
    # Positive (red) & negative (metal) terminal posts
    add_cylinder(bm, (-0.20, 0.40, 0.468), radius=0.013, depth=0.026, segments=10, axis="Z", mat_idx=8)
    add_cylinder(bm, (-0.20, 0.56, 0.468), radius=0.013, depth=0.026, segments=10, axis="Z", mat_idx=5)
    # Heavy battery cables routed to engine starter
    add_tube(bm, [(-0.20, 0.40, 0.47), (-0.24, 0.30, 0.42), (-0.17, 0.16, 0.38)], radius=0.010, segments=6, mat_idx=8)
    add_tube(bm, [(-0.20, 0.56, 0.47), (-0.28, 0.48, 0.36), (-0.24, 0.22, 0.24)], radius=0.010, segments=6, mat_idx=7)

    # ------------------------------------------------------------------
    # 8. CONTROL & FUSE BOX PANEL (+X EAST SIDE, FACING PLAYER)
    # ------------------------------------------------------------------
    # Positioned so Godot's StatusLamp at local (0.40, 0.32, 0) -> world Z=0.895 sits flush!
    px = 0.355
    add_box(bm, (px, 0.0, 0.775), (0.11, 0.48, 0.46), mat_idx=3, bevel=0.006)
    # Mounting brackets from control box to roll cage & skid
    add_box(bm, (px - 0.02, 0.0, 0.42), (0.045, 0.38, 0.26), mat_idx=1)
    # Recessed dark faceplate on +X side (X = +0.412)
    face_x = px + 0.056
    add_box(bm, (face_x, 0.0, 0.775), (0.012, 0.43, 0.41), mat_idx=1, bevel=0.002)

    # Top bezel frame surrounding StatusLamp slot (around Z = 0.895, Y = -0.17..+0.17)
    add_box(bm, (face_x + 0.008, 0.0, 0.955), (0.016, 0.36, 0.018), mat_idx=5)
    add_box(bm, (face_x + 0.008, 0.0, 0.835), (0.016, 0.36, 0.018), mat_idx=5)

    # 3 Round Analog Gauges (Voltmeter, Frequency Hz, Oil Pressure) at Z = 0.755
    for gy in (-0.135, 0.0, 0.135):
        add_cylinder(bm, (face_x + 0.008, gy, 0.755), radius=0.044, depth=0.016, segments=16, axis="X", mat_idx=5)
        add_cylinder(bm, (face_x + 0.015, gy, 0.755), radius=0.036, depth=0.006, segments=16, axis="X", mat_idx=9)

    # Fuse & Breaker row at Z = 0.645
    # Red emergency stop mushroom button (Y = -0.14)
    add_box(bm, (face_x + 0.008, -0.14, 0.645), (0.016, 0.068, 0.068), mat_idx=10)
    add_cylinder(bm, (face_x + 0.022, -0.14, 0.645), radius=0.022, depth=0.024, segments=14, axis="X", mat_idx=8)
    # Heavy industrial main breaker toggle block (Y = 0.0)
    add_box(bm, (face_x + 0.012, 0.0, 0.645), (0.024, 0.095, 0.078), mat_idx=7, bevel=0.003)
    add_box(bm, (face_x + 0.028, 0.0, 0.662), (0.022, 0.056, 0.018), mat_idx=8)
    # Key ignition cylinder + 2 toggle switches (Y = +0.13)
    add_cylinder(bm, (face_x + 0.012, 0.125, 0.655), radius=0.018, depth=0.018, segments=12, axis="X", mat_idx=5)
    add_box(bm, (face_x + 0.014, 0.175, 0.655), (0.016, 0.014, 0.030), mat_idx=5)
    # High-voltage warning nameplate on lower bezel
    add_box(bm, (face_x + 0.007, 0.0, 0.585), (0.008, 0.24, 0.030), mat_idx=10)

    # Clean up & convert to mesh
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    me = bpy.data.meshes.new("Generator_Mesh")
    bm.to_mesh(me)
    bm.free()
    for m in mats:
        me.materials.append(m)
    ob = bpy.data.objects.new("EmergencyGenerator", me)
    bpy.context.scene.collection.objects.link(ob)

    # Apply transforms, triangulate cleanly, and unwrap UVs
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.uv.smart_project(island_margin=0.004)
    bpy.ops.object.mode_set(mode="OBJECT")

    tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    out_blend = os.path.join(ART, "generator_base.blend")
    bpy.ops.wm.save_as_mainfile(filepath=out_blend)

    print("@@JSON@@" + json.dumps({
        "ok": True,
        "blend": out_blend,
        "tris": tris,
        "dim": [round(x, 3) for x in ob.dimensions],
        "materials": len(mats),
    }))


if __name__ == "__main__":
    build_generator()
