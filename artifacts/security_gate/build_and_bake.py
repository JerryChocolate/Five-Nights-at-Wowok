import math
import os
import sys
import json
import bpy
import bmesh
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ART = os.path.join(ROOT, "artifacts", "security_gate")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in ("blender-texture-baking", "blender-pbr-materials", "blender-asset-qa", "blender-export-pipelines"):
    p = os.path.join(ROOT, ".agent", "skills", sub, "scripts")
    if os.path.isdir(p) and p not in sys.path:
        sys.path.insert(0, p)

import bake_maps
import build_pbr_material
import qa_check


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    return scene


def add_beveled_box(bm, center, size, bevel_w=0.006, segments=1):
    """Create a clean manifold box in bmesh and bevel its edges slightly."""
    mat = Matrix.Translation(center) @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    verts = res["verts"]
    edges = list({e for v in verts for e in v.link_edges})
    if bevel_w > 0.0:
        bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=bevel_w,
            offset_type="OFFSET",
            segments=segments,
            profile=0.5,
            affect="EDGES",
            clamp_overlap=True,
        )


def add_cylinder_y(bm, center, radius, depth, segs=16, bevel_w=0.002):
    """Cylinder aligned along Y axis (depth along Y, circular cross-section in XZ)."""
    rot = Matrix.Rotation(math.radians(90.0), 4, "X")
    mat = Matrix.Translation(center) @ rot
    res = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=radius,
        radius2=radius,
        depth=depth,
        matrix=mat,
    )
    if bevel_w > 0.0:
        verts = res["verts"]
        # Bevel cap rim edges
        cap_edges = [
            e for v in verts for e in v.link_edges
            if len(e.link_faces) == 2 and abs(e.link_faces[0].normal.dot(e.link_faces[1].normal)) < 0.5
        ]
        cap_edges = list(set(cap_edges))
        if cap_edges:
            bmesh.ops.bevel(
                bm,
                geom=cap_edges,
                offset=bevel_w,
                offset_type="OFFSET",
                segments=1,
                profile=0.5,
                affect="EDGES",
                clamp_overlap=True,
            )


def add_hex_bolt_y(bm, center, radius=0.015, depth=0.018):
    """6-sided heavy industrial hex bolt protruding along Y."""
    add_cylinder_y(bm, center, radius=radius, depth=depth, segs=6, bevel_w=0.002)


def add_pierced_peephole_panel(bm, width, z_min, z_max, thickness, hole_z, hole_r, segs=32):
    """
    Constructs a 100% manifold, clean quad/tri steel slab spanning X in [-w/2, +w/2],
    Z in [z_min, z_max], Y in [-t/2, +t/2], with a circular through-hole of radius hole_r
    at (X=0, Z=hole_z). Includes the 4 exact rectangle corner angles so corners are 100% solid!
    """
    hw = width * 0.5
    ht = thickness * 0.5

    # Build sorted angle list: uniform ring angles + the 4 exact rectangle corner angles
    angles = [(2.0 * math.pi * i) / segs for i in range(segs)]
    for cx, cz in ((hw, z_max), (-hw, z_max), (-hw, z_min), (hw, z_min)):
        a = math.atan2(cz - hole_z, cx)
        if a < 0.0:
            a += 2.0 * math.pi
        if all(abs(a - existing) > 0.02 and abs(abs(a - existing) - 2.0 * math.pi) > 0.02 for existing in angles):
            angles.append(a)
    angles.sort()
    n_pts = len(angles)

    inner_f, outer_f, inner_b, outer_b = [], [], [], []
    for ang in angles:
        ca = math.cos(ang)
        sa = math.sin(ang)

        ix = hole_r * ca
        iz = hole_z + hole_r * sa

        t_vals = []
        if ca > 1e-6:
            t_vals.append(hw / ca)
        elif ca < -1e-6:
            t_vals.append(-hw / ca)
        if sa > 1e-6:
            t_vals.append((z_max - hole_z) / sa)
        elif sa < -1e-6:
            t_vals.append((z_min - hole_z) / sa)
        t_hit = min(t_vals)
        ox = t_hit * ca
        oz = hole_z + t_hit * sa

        inner_f.append(bm.verts.new((ix, -ht, iz)))
        outer_f.append(bm.verts.new((ox, -ht, oz)))
        inner_b.append(bm.verts.new((ix, +ht, iz)))
        outer_b.append(bm.verts.new((ox, +ht, oz)))

    for i in range(n_pts):
        ni = (i + 1) % n_pts
        bm.faces.new((inner_f[i], outer_f[i], outer_f[ni], inner_f[ni]))
        bm.faces.new((inner_b[ni], outer_b[ni], outer_b[i], inner_b[i]))
        bm.faces.new((outer_f[i], outer_b[i], outer_b[ni], outer_f[ni]))
        bm.faces.new((inner_f[ni], inner_b[ni], inner_b[i], inner_f[i]))


def add_peephole_bezel_ring(bm, z_center, y_center, inner_r, outer_r, depth, segs=32):
    """Heavy cast-iron circular bezel flange around the peephole."""
    hy = depth * 0.5
    chamfer = 0.008
    # 4 rings per side: inner_front, inner_back, outer_front, outer_back
    v_if, v_ib, v_of, v_ob = [], [], [], []
    for i in range(segs):
        ang = (2.0 * math.pi * i) / segs
        ca, sa = math.cos(ang), math.sin(ang)
        v_if.append(bm.verts.new((inner_r * ca, y_center - hy, z_center + inner_r * sa)))
        v_ib.append(bm.verts.new((inner_r * ca, y_center + hy, z_center + inner_r * sa)))
        v_of.append(bm.verts.new(((outer_r - chamfer) * ca, y_center - hy, z_center + (outer_r - chamfer) * sa)))
        v_ob.append(bm.verts.new((outer_r * ca, y_center + hy, z_center + outer_r * sa)))
    for i in range(segs):
        ni = (i + 1) % segs
        bm.faces.new((v_if[i], v_of[i], v_of[ni], v_if[ni]))
        bm.faces.new((v_ib[ni], v_ob[ni], v_ob[i], v_ib[i]))
        bm.faces.new((v_of[i], v_ob[i], v_ob[ni], v_of[ni]))
        bm.faces.new((v_if[ni], v_ib[ni], v_ib[i], v_if[i]))


def build_gate_leaf_mesh():
    """
    Builds SM_SecurityGate_Leaf:
    - Width: 2.16 m (X: -1.08 .. +1.08)
    - Height: 2.60 m (Z: 0.00 .. +2.60), origin at bottom-center (0, 0, 0)
    - Thickness: 0.16 m base slab, ~0.20 m at ribs/bezel
    - Real pierced circular peephole at Z = 1.58 m (eye height), diameter 0.26 m
    """
    bm = bmesh.new()

    slab_w = 2.02
    slab_t = 0.145

    # Bottom rubber impact bumper (Z: 0.00 .. 0.045)
    add_beveled_box(bm, (0.0, 0.0, 0.0225), (2.14, 0.14, 0.045), bevel_w=0.005)

    # Segment 1: Bottom kickplate with hazard stripe (Z: 0.045 .. 0.56)
    add_beveled_box(bm, (0.0, 0.0, 0.3025), (slab_w, slab_t, 0.515), bevel_w=0.007)

    # Segment 2: Lower-middle panel (Z: 0.58 .. 1.24)
    add_beveled_box(bm, (0.0, 0.0, 0.91), (slab_w, slab_t, 0.66), bevel_w=0.007)

    # Recessed industrial pull handle bar on both faces of Segment 2 (Z = 0.94 m)
    for side in (-1.0, 1.0):
        # Mounting brackets
        for bx in (-0.24, 0.24):
            add_beveled_box(bm, (bx, side * 0.095, 0.94), (0.055, 0.055, 0.08), bevel_w=0.004)
            add_hex_bolt_y(bm, (bx, side * 0.123, 0.962), radius=0.009, depth=0.012)
            add_hex_bolt_y(bm, (bx, side * 0.123, 0.918), radius=0.009, depth=0.012)
        # Horizontal grab bar (aligned along X)
        rot_x = Matrix.Rotation(math.radians(90.0), 4, "Y")
        mat_bar = Matrix.Translation((0.0, side * 0.118, 0.94)) @ rot_x
        bmesh.ops.create_cone(
            bm, cap_ends=True, cap_tris=False, segments=12,
            radius1=0.016, radius2=0.016, depth=0.48, matrix=mat_bar
        )

    # Segment 3: Upper-middle pierced peephole panel (Z: 1.26 .. 1.94), hole at Z = 1.58, R = 0.13
    peep_z = 1.58
    peep_r = 0.13
    add_pierced_peephole_panel(bm, width=slab_w, z_min=1.26, z_max=1.94, thickness=slab_t, hole_z=peep_z, hole_r=peep_r, segs=32)

    # Heavy bolted circular bezel rings on both front (-Y) and back (+Y)
    add_peephole_bezel_ring(bm, z_center=peep_z, y_center=-slab_t * 0.5 - 0.014, inner_r=peep_r - 0.006, outer_r=0.188, depth=0.032, segs=32)
    add_peephole_bezel_ring(bm, z_center=peep_z, y_center=+slab_t * 0.5 + 0.014, inner_r=peep_r - 0.006, outer_r=0.188, depth=0.032, segs=32)
    # 8 hex bolts on each bezel ring
    bolt_ring_r = 0.156
    for i in range(8):
        ang = (2.0 * math.pi * i) / 8.0 + math.pi / 8.0
        bx = bolt_ring_r * math.cos(ang)
        bz = peep_z + bolt_ring_r * math.sin(ang)
        add_hex_bolt_y(bm, (bx, -slab_t * 0.5 - 0.032, bz), radius=0.013, depth=0.016)
        add_hex_bolt_y(bm, (bx, +slab_t * 0.5 + 0.032, bz), radius=0.013, depth=0.016)

    # Segment 4: Top header panel (Z: 1.96 .. 2.58)
    add_beveled_box(bm, (0.0, 0.0, 2.27), (slab_w, slab_t, 0.62), bevel_w=0.007)
    # Top steel cap flange (Z: 2.57 .. 2.60)
    add_beveled_box(bm, (0.0, 0.0, 2.585), (2.14, 0.165, 0.03), bevel_w=0.004)

    # 3 Horizontal Heavy Reinforcement I-Ribs spanning the seams (Z = 0.57, 1.25, 1.95)
    for rz in (0.57, 1.25, 1.95):
        add_beveled_box(bm, (0.0, 0.0, rz), (2.14, 0.185, 0.068), bevel_w=0.005)
        # Rows of oversized rivets on both sides
        for rx in (-0.92, -0.72, -0.52, -0.32, -0.12, 0.12, 0.32, 0.52, 0.72, 0.92):
            add_hex_bolt_y(bm, (rx, -0.095, rz), radius=0.014, depth=0.015)
            add_hex_bolt_y(bm, (rx, +0.095, rz), radius=0.014, depth=0.015)

    # Left & Right Vertical Steel Edge Stiles (X = ±1.04, full height Z: 0.045 .. 2.57)
    for sx in (-1.045, 1.045):
        add_beveled_box(bm, (sx, 0.0, 1.3075), (0.075, 0.175, 2.525), bevel_w=0.005)
        for sz in (0.20, 0.42, 0.76, 1.08, 1.44, 1.76, 2.12, 2.42):
            add_hex_bolt_y(bm, (sx, -0.090, sz), radius=0.012, depth=0.014)
            add_hex_bolt_y(bm, (sx, +0.090, sz), radius=0.012, depth=0.014)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("SM_SecurityGate_Leaf_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()

    ob = bpy.data.objects.new("SM_SecurityGate_Leaf", mesh)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def build_convex_peephole_glass(z_center=1.58, radius=0.126, y_offset=0.078, bulge=0.042):
    """
    Builds SM_Peephole_Glass: double-sided convex spherical glass dome lens sitting inside
    the peephole collar, bulging cleanly outward on both front (-Y) and back (+Y) sides.
    """
    bm = bmesh.new()
    rings = 10
    segs = 32

    for side in (-1.0, 1.0):
        # Create a thin convex shell (outer + inner surface for physical thickness 4mm)
        thick = 0.004
        # Sphere radius R such that at r = radius, sagitta = bulge: R = (r^2 + h^2) / (2h)
        R = (radius * radius + bulge * bulge) / (2.0 * bulge)
        y_sphere_center = side * (y_offset - (R - bulge))

        outer_rings = []
        inner_rings = []
        for ri in range(1, rings + 1):
            frac = ri / rings
            r_curr = radius * frac
            dy = math.sqrt(max(R * R - r_curr * r_curr, 0.0))
            y_out = y_sphere_center + side * dy
            y_in = y_out - side * thick
            ring_o = []
            ring_i = []
            for si in range(segs):
                ang = (2.0 * math.pi * si) / segs
                x = r_curr * math.cos(ang)
                z = z_center + r_curr * math.sin(ang)
                ring_o.append(bm.verts.new((x, y_out, z)))
                ring_i.append(bm.verts.new((x, y_in, z)))
            outer_rings.append(ring_o)
            inner_rings.append(ring_i)

        # Apex vertices
        v_apex_o = bm.verts.new((0.0, y_sphere_center + side * R, z_center))
        v_apex_i = bm.verts.new((0.0, y_sphere_center + side * (R - thick), z_center))

        # Apex fans
        for si in range(segs):
            nsi = (si + 1) % segs
            if side < 0:
                bm.faces.new((v_apex_o, outer_rings[0][si], outer_rings[0][nsi]))
                bm.faces.new((v_apex_i, inner_rings[0][nsi], inner_rings[0][si]))
            else:
                bm.faces.new((v_apex_o, outer_rings[0][nsi], outer_rings[0][si]))
                bm.faces.new((v_apex_i, inner_rings[0][si], inner_rings[0][nsi]))

        # Ring quads
        for ri in range(rings - 1):
            for si in range(segs):
                nsi = (si + 1) % segs
                if side < 0:
                    bm.faces.new((outer_rings[ri][si], outer_rings[ri + 1][si], outer_rings[ri + 1][nsi], outer_rings[ri][nsi]))
                    bm.faces.new((inner_rings[ri][nsi], inner_rings[ri + 1][nsi], inner_rings[ri + 1][si], inner_rings[ri][si]))
                else:
                    bm.faces.new((outer_rings[ri][nsi], outer_rings[ri + 1][nsi], outer_rings[ri + 1][si], outer_rings[ri][si]))
                    bm.faces.new((inner_rings[ri][si], inner_rings[ri + 1][si], inner_rings[ri + 1][nsi], inner_rings[ri][nsi]))

        # Rim seal
        for si in range(segs):
            nsi = (si + 1) % segs
            if side < 0:
                bm.faces.new((outer_rings[-1][si], inner_rings[-1][si], inner_rings[-1][nsi], outer_rings[-1][nsi]))
            else:
                bm.faces.new((outer_rings[-1][nsi], inner_rings[-1][nsi], inner_rings[-1][si], outer_rings[-1][si]))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("SM_Peephole_Glass_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    mesh.update()

    ob = bpy.data.objects.new("SM_Peephole_Glass", mesh)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def build_static_frame_mesh():
    """
    Builds SM_SecurityGate_Frame:
    Static heavy industrial U-channel side guide rails + overhead motorized blast-gate housing.
    Every sub-part is cleanly seated (zero floating bolts, zero coplanar z-fighting faces).
    """
    bm = bmesh.new()

    # Left & Right U-channel guide rails (X = ±1.135, Z: 0.026 .. 2.625)
    for sx in (-1.0, 1.0):
        # Floor steel anchor plate (Z: 0.00 .. 0.030)
        add_beveled_box(bm, (sx * 1.14, 0.0, 0.015), (0.16, 0.30, 0.030), bevel_w=0.003)
        # Back spine of U-channel (outer side, starts inside anchor plate at Z=0.024 -> 2.63)
        add_beveled_box(bm, (sx * 1.158, 0.0, 1.327), (0.064, 0.256, 2.606), bevel_w=0.005)
        # Front & back retaining flanges wrapping the gate edge (offset in Z & Y so zero coplanar faces)
        for sy in (-1.0, 1.0):
            add_beveled_box(bm, (sx * 1.092, sy * 0.118, 1.324), (0.072, 0.030, 2.596), bevel_w=0.004)
            # Wall-mount bolts seated cleanly into flange face (y = ±0.133)
            for bz in (0.18, 0.58, 1.02, 1.46, 1.90, 2.34):
                add_hex_bolt_y(bm, (sx * 1.125, sy * 0.135, bz), radius=0.013, depth=0.016)

    # Overhead motorized blast-gate housing box (Z: 2.62 .. 2.96, width 2.44m, depth 0.30m)
    add_beveled_box(bm, (0.0, 0.0, 2.79), (2.44, 0.30, 0.34), bevel_w=0.008)
    # Front & back header stiffener bars + rivets seated cleanly into header box (y = ±0.150)
    for sy in (-1.0, 1.0):
        add_beveled_box(bm, (0.0, sy * 0.154, 2.67), (2.36, 0.026, 0.06), bevel_w=0.003)
        for bx in (-1.05, -0.70, -0.35, 0.0, 0.35, 0.70, 1.05):
            # Header box face is at y = ±0.150; bolt center at ±0.153 with depth 0.018 seats 6mm into box
            add_hex_bolt_y(bm, (bx, sy * 0.153, 2.88), radius=0.014, depth=0.018)
            # Stiffener bar face is at y = ±0.167; bolt center at ±0.169 with depth 0.014 seats 5mm into bar
            add_hex_bolt_y(bm, (bx, sy * 0.169, 2.67), radius=0.011, depth=0.014)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("SM_SecurityGate_Frame_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()

    ob = bpy.data.objects.new("SM_SecurityGate_Frame", mesh)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def build_aged_steel_procedural_material(name="M_SecurityGate_AgedSteel", with_hazard_stripe=True):
    """
    Procedural 1998 aged FNAF painted charcoal-steel with:
    - Faded dark blue-grey industrial paint + chipped edge wear exposing bare metal (Metallic=1)
    - Orange-brown rust in cavities (AO), lower splash zone, and bolt crevices
    - Vertical rail-scrape wear & oil drip streaks
    - Faded, scratched yellow-black diagonal hazard stripe at Z in [0.06, 0.28] (on leaf)
    - 0 Emission
    """
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")

    tc = nt.nodes.new("ShaderNodeTexCoord")
    obj_co = tc.outputs["Object"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(obj_co, sep.inputs["Vector"])

    def add_math(op, a, b=None, clamp=False):
        m = nt.nodes.new("ShaderNodeMath")
        m.operation = op
        m.use_clamp = clamp
        if isinstance(a, (int, float)):
            m.inputs[0].default_value = float(a)
        else:
            nt.links.new(a, m.inputs[0])
        if b is not None:
            if isinstance(b, (int, float)):
                m.inputs[1].default_value = float(b)
            else:
                nt.links.new(b, m.inputs[1])
        return m.outputs[0]

    def add_map(val, f0, f1, t0, t1, clamp=True):
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.clamp = clamp
        mr.interpolation_type = "SMOOTHSTEP"
        nt.links.new(val, mr.inputs["Value"])
        mr.inputs["From Min"].default_value = f0
        mr.inputs["From Max"].default_value = f1
        mr.inputs["To Min"].default_value = t0
        mr.inputs["To Max"].default_value = t1
        return mr.outputs["Result"]

    def add_mix_col(fac, ca, cb):
        mx = nt.nodes.new("ShaderNodeMix")
        mx.data_type = "RGBA"
        mx.clamp_factor = True
        mx.clamp_result = True
        if isinstance(fac, (int, float)):
            mx.inputs["Factor"].default_value = float(fac)
        else:
            nt.links.new(fac, mx.inputs["Factor"])
        if isinstance(ca, tuple):
            mx.inputs["A"].default_value = ca
        else:
            nt.links.new(ca, mx.inputs["A"])
        if isinstance(cb, tuple):
            mx.inputs["B"].default_value = cb
        else:
            nt.links.new(cb, mx.inputs["B"])
        return mx.outputs["Result"]

    def add_mix_flt(fac, a, b):
        mx = nt.nodes.new("ShaderNodeMix")
        mx.data_type = "FLOAT"
        mx.clamp_factor = True
        mx.clamp_result = True
        if isinstance(fac, (int, float)):
            mx.inputs["Factor"].default_value = float(fac)
        else:
            nt.links.new(fac, mx.inputs["Factor"])
        if isinstance(a, (int, float)):
            mx.inputs["A"].default_value = float(a)
        else:
            nt.links.new(a, mx.inputs["A"])
        if isinstance(b, (int, float)):
            mx.inputs["B"].default_value = float(b)
        else:
            nt.links.new(b, mx.inputs["B"])
        return mx.outputs["Result"]

    # Ambient Occlusion node for realistic crevice grime & rust
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = 4
    ao.inputs["Distance"].default_value = 0.08
    crevice = add_map(ao.outputs["AO"], 0.96, 0.42, 0.0, 1.0)

    # Noise layers
    n_macro = nt.nodes.new("ShaderNodeTexNoise")
    n_macro.inputs["Scale"].default_value = 3.2
    n_macro.inputs["Detail"].default_value = 6.0
    n_macro.inputs["Roughness"].default_value = 0.62
    nt.links.new(obj_co, n_macro.inputs["Vector"])

    n_rust = nt.nodes.new("ShaderNodeTexNoise")
    n_rust.inputs["Scale"].default_value = 9.5
    n_rust.inputs["Detail"].default_value = 7.0
    n_rust.inputs["Roughness"].default_value = 0.68
    nt.links.new(obj_co, n_rust.inputs["Vector"])

    # Vertical scrape & oil drip coordinates (stretched along Z)
    v_stretch = nt.nodes.new("ShaderNodeMapping")
    v_stretch.inputs["Scale"].default_value = (14.0, 14.0, 1.4)
    nt.links.new(obj_co, v_stretch.inputs["Vector"])
    n_streaks = nt.nodes.new("ShaderNodeTexNoise")
    n_streaks.inputs["Scale"].default_value = 2.6
    n_streaks.inputs["Detail"].default_value = 5.0
    n_streaks.inputs["Roughness"].default_value = 0.58
    nt.links.new(v_stretch.outputs["Vector"], n_streaks.inputs["Vector"])
    streak_mask = add_map(n_streaks.outputs["Fac"], 0.56, 0.78, 0.0, 1.0)

    # Lower height splash/rust zone (stronger near bottom floor Z < 0.55)
    low_zone = add_map(sep.outputs["Z"], 0.58, 0.04, 0.0, 0.75)

    # Edge wear / chipped paint mask (high frequency + near edges/crevices)
    n_chip = nt.nodes.new("ShaderNodeTexNoise")
    n_chip.inputs["Scale"].default_value = 22.0
    n_chip.inputs["Detail"].default_value = 5.0
    n_chip.inputs["Roughness"].default_value = 0.65
    nt.links.new(obj_co, n_chip.inputs["Vector"])
    # Side rail friction zones (|X| > 0.94) have heavy vertical bare-metal scrapes
    abs_x = add_math("ABSOLUTE", sep.outputs["X"])
    rail_zone = add_map(abs_x, 0.93, 1.04, 0.0, 0.72)
    bare_metal_mask = add_map(
        add_math("ADD", add_math("MULTIPLY", streak_mask, 0.35), add_math("MULTIPLY", rail_zone, n_chip.outputs["Fac"])),
        0.38, 0.62, 0.0, 1.0
    )

    # Base faded industrial dark steel paint (linear ~0.055 .. 0.095)
    paint_col = add_mix_col(
        n_macro.outputs["Fac"],
        (0.052, 0.058, 0.064, 1.0),
        (0.092, 0.098, 0.102, 1.0),
    )

    # Optional diagonal yellow-black hazard warning stripe along Z in [0.06, 0.28]
    if with_hazard_stripe:
        z_in_band = add_math(
            "MULTIPLY",
            add_map(sep.outputs["Z"], 0.055, 0.062, 0.0, 1.0),
            add_map(sep.outputs["Z"], 0.285, 0.278, 0.0, 1.0),
        )
        # Keep stripe inside inner slab width |X| < 0.99
        x_in_band = add_map(abs_x, 0.995, 0.985, 0.0, 1.0)
        stripe_zone = add_math("MULTIPLY", z_in_band, x_in_band)
        # Diagonal wave (X + Z) * 5.2
        diag = add_math("FRACT", add_math("MULTIPLY", add_math("ADD", sep.outputs["X"], sep.outputs["Z"]), 4.6))
        is_yellow = add_map(diag, 0.48, 0.52, 0.0, 1.0)
        hazard_col = add_mix_col(is_yellow, (0.028, 0.028, 0.030, 1.0), (0.52, 0.34, 0.045, 1.0))
        # Scratches & fading eating into the hazard paint
        hazard_fade = add_math("MULTIPLY", stripe_zone, add_map(n_rust.outputs["Fac"], 0.22, 0.65, 0.55, 1.0))
        paint_col = add_mix_col(hazard_fade, paint_col, hazard_col)

    # Dark rubber bumper at very bottom (Z < 0.045)
    is_rubber = add_map(sep.outputs["Z"], 0.046, 0.041, 0.0, 1.0)

    # Bare worn brushed steel (linear ~0.36 .. 0.48)
    bare_steel_col = add_mix_col(n_chip.outputs["Fac"], (0.30, 0.31, 0.33, 1.0), (0.48, 0.49, 0.51, 1.0))
    col_with_metal = add_mix_col(bare_metal_mask, paint_col, bare_steel_col)

    # Rust mask: crevices + lower splash zone + blotchy rust patches
    rust_raw = add_math(
        "ADD",
        add_math("MULTIPLY", crevice, 0.72),
        add_math("MULTIPLY", add_math("ADD", low_zone, 0.28), n_rust.outputs["Fac"]),
    )
    rust_mask = add_map(rust_raw, 0.54, 0.86, 0.0, 0.92)
    rust_col = add_mix_col(n_chip.outputs["Fac"], (0.14, 0.048, 0.018, 1.0), (0.28, 0.11, 0.035, 1.0))
    col_with_rust = add_mix_col(rust_mask, col_with_metal, rust_col)

    # Oil & grime dark vertical streaks + crevice darkening
    grime_mask = add_math("MULTIPLY", add_math("ADD", add_math("MULTIPLY", streak_mask, 0.45), add_math("MULTIPLY", crevice, 0.65)), 0.75, clamp=True)
    col_grimy = add_mix_col(grime_mask, col_with_rust, (0.026, 0.024, 0.022, 1.0))

    # Apply bottom rubber bumper color
    final_col = add_mix_col(is_rubber, col_grimy, (0.032, 0.032, 0.034, 1.0))

    # Metallic: 0 on paint/rust/rubber, 0.92 on exposed bare steel
    met_steel = add_math("MULTIPLY", bare_metal_mask, add_math("SUBTRACT", 1.0, rust_mask, clamp=True))
    final_met = add_mix_flt(is_rubber, add_math("MULTIPLY", met_steel, 0.92), 0.0)

    # Roughness: aged semi-matte paint (~0.52-0.68), smoother bare steel (~0.28-0.38), rough rust (~0.84-0.94), oily streaks (~0.35), rubber (~0.78)
    r_paint = add_map(n_macro.outputs["Fac"], 0.0, 1.0, 0.48, 0.68)
    r_step1 = add_mix_flt(bare_metal_mask, r_paint, 0.30)
    r_step2 = add_mix_flt(rust_mask, r_step1, 0.88)
    r_step3 = add_mix_flt(add_math("MULTIPLY", streak_mask, 0.45), r_step2, 0.36)
    final_rough = add_mix_flt(is_rubber, r_step3, 0.80)

    # Surface bump: paint pitting, rust roughness, vertical rail scratches
    h_bump = add_math(
        "ADD",
        add_math("MULTIPLY", n_chip.outputs["Fac"], 0.35),
        add_math("ADD", add_math("MULTIPLY", rust_mask, 0.55), add_math("MULTIPLY", streak_mask, -0.25)),
    )
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.42
    bump.inputs["Distance"].default_value = 0.0025
    nt.links.new(h_bump, bump.inputs["Height"])

    nt.links.new(final_col, bsdf.inputs["Base Color"])
    nt.links.new(final_met, bsdf.inputs["Metallic"])
    nt.links.new(final_rough, bsdf.inputs["Roughness"])
    bsdf.inputs["IOR"].default_value = 1.5
    bsdf.inputs["Emission Strength"].default_value = 0.0
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def build_peephole_glass_material(name="M_Peephole_Glass"):
    """Crystal-clear see-through convex glass dome — engine-ready glTF BLENDED with sharp specular curvature."""
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    mat.surface_render_method = "BLENDED"
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.04, 0.06, 0.07, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.06
    bsdf.inputs["IOR"].default_value = 1.52
    bsdf.inputs["Specular IOR Level"].default_value = 0.90
    bsdf.inputs["Coat Weight"].default_value = 0.85
    bsdf.inputs["Coat Roughness"].default_value = 0.04
    bsdf.inputs["Alpha"].default_value = 0.15
    bsdf.inputs["Emission Strength"].default_value = 0.0
    return mat


def prep_uv_and_normals(ob, island_margin=0.006):
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=1e-4)
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=island_margin)
    bpy.ops.object.mode_set(mode="OBJECT")
    # Crisp hard-surface shading: smooth by angle 35 deg
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(35.0))


def render_qa_previews(leaf_ob, glass_ob, frame_ob, out_dir):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = True
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    scene.render.resolution_x = 1024
    scene.render.resolution_y = 1024
    scene.render.image_settings.file_format = "PNG"

    world = bpy.data.worlds.new("W_GatePreview")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.04, 0.045, 0.055, 1.0)
    bg.inputs["Strength"].default_value = 0.45

    # Warm flashlight key + cool rim so metallic/rust/bevel/convex glass all read clearly
    key_d = bpy.data.lights.new("L_Key", type="AREA")
    key_d.energy = 320.0
    key_d.color = (1.0, 0.93, 0.82)
    key_d.size = 1.6
    key = bpy.data.objects.new("L_Key", key_d)
    key.location = (-2.2, -2.6, 2.2)
    key.rotation_euler = (Vector((0.0, 0.0, 1.35)) - key.location).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(key)

    rim_d = bpy.data.lights.new("L_Rim", type="AREA")
    rim_d.energy = 190.0
    rim_d.color = (0.70, 0.82, 1.0)
    rim_d.size = 2.0
    rim = bpy.data.objects.new("L_Rim", rim_d)
    rim.location = (2.2, 2.4, 2.4)
    rim.rotation_euler = (Vector((0.0, 0.0, 1.4)) - rim.location).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(rim)

    cam_d = bpy.data.cameras.new("Cam_Gate")
    cam = bpy.data.objects.new("Cam_Gate", cam_d)
    scene.collection.objects.link(cam)
    scene.camera = cam

    shots = [
        ("preview_front_three_quarter.png", (-2.1, -3.4, 1.55), (0.0, 0.0, 1.38), 35.0),
        ("preview_peephole_closeup.png", (-0.52, -0.82, 1.66), (0.0, 0.0, 1.56), 50.0),
        ("preview_back_view.png", (1.9, 3.2, 1.50), (0.0, 0.0, 1.35), 35.0),
    ]
    paths = []
    for fname, loc, tgt, lens in shots:
        cam.location = Vector(loc)
        cam_d.lens = lens
        cam.rotation_euler = (Vector(tgt) - cam.location).to_track_quat("-Z", "Y").to_euler()
        p = os.path.join(out_dir, fname)
        scene.render.filepath = p
        bpy.ops.render.render(write_still=True)
        paths.append(p)
    return paths


def main():
    clear_scene()

    # 1. Build geometry
    leaf_ob = build_gate_leaf_mesh()
    glass_ob = build_convex_peephole_glass()
    frame_ob = build_static_frame_mesh()

    prep_uv_and_normals(leaf_ob, island_margin=0.005)
    prep_uv_and_normals(frame_ob, island_margin=0.006)

    # Glass: apply transform, create UV map & smooth shading
    bpy.ops.object.select_all(action="DESELECT")
    glass_ob.select_set(True)
    bpy.context.view_layer.objects.active = glass_ob
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.uv.smart_project(island_margin=0.01)
    bpy.ops.object.mode_set(mode="OBJECT")

    # 2. Assign procedural aged steel materials & glass material
    mat_leaf_proc = build_aged_steel_procedural_material("M_SecurityGate_Leaf_Proc", with_hazard_stripe=True)
    mat_frame_proc = build_aged_steel_procedural_material("M_SecurityGate_Frame_Proc", with_hazard_stripe=False)
    mat_glass = build_peephole_glass_material("M_Peephole_Glass")

    leaf_ob.data.materials.append(mat_leaf_proc)
    frame_ob.data.materials.append(mat_frame_proc)
    glass_ob.data.materials.append(mat_glass)

    # Save procedural .blend
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "security_gate_procedural.blend"))

    # 3. Bake PBR maps (2048 for hero leaf, 1024 for static frame)
    rep_leaf = bake_maps.run(
        low=leaf_ob.name,
        maps=["basecolor", "normal", "ao", "roughness", "metallic"],
        res=2048,
        samples=4,
        margin_px=8,
        pack_orm=True,
        out=TEX,
        name="SecurityGateLeaf",
        device="CPU",
    )
    rep_frame = bake_maps.run(
        low=frame_ob.name,
        maps=["basecolor", "normal", "ao", "roughness", "metallic"],
        res=1024,
        samples=4,
        margin_px=8,
        pack_orm=True,
        out=TEX,
        name="SecurityGateFrame",
        device="CPU",
    )

    # 4. Build clean engine-ready baked PBR materials (Image -> Principled only)
    leaf_paths = [os.path.join(TEX, f"T_SecurityGateLeaf_{s}.png") for s in ("BC", "N", "ORM")]
    frame_paths = [os.path.join(TEX, f"T_SecurityGateFrame_{s}.png") for s in ("BC", "N", "ORM")]

    build_pbr_material.run(name="M_SecurityGate_Leaf", textures=leaf_paths, objects=[leaf_ob.name])
    build_pbr_material.run(name="M_SecurityGate_Frame", textures=frame_paths, objects=[frame_ob.name])

    # Clear unused procedural slots
    for ob, mname in ((leaf_ob, "M_SecurityGate_Leaf"), (frame_ob, "M_SecurityGate_Frame")):
        m = bpy.data.materials[mname]
        ob.data.materials.clear()
        ob.data.materials.append(m)
        for poly in ob.data.polygons:
            poly.material_index = 0

    # Pack baked images for self-contained .blend
    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
            img.pack()

    # 5. QA check on leaf+glass and frame
    qa_leaf = qa_check.run(objects=[leaf_ob.name, glass_ob.name], profile="game")
    qa_frame = qa_check.run(objects=[frame_ob.name], profile="game")
    with open(os.path.join(ART, "qa.json"), "w") as f:
        json.dump({"leaf_and_glass": qa_leaf, "frame": qa_frame}, f, indent=2, default=str)

    baked_blend = os.path.join(ART, "security_gate.blend")
    bpy.ops.wm.save_as_mainfile(filepath=baked_blend)

    # 6. Render visual QA preview shots
    previews = render_qa_previews(leaf_ob, glass_ob, frame_ob, ART)

    # 7. Export GLBs to Godot if QA passes
    leaf_glb = os.path.join(ROOT, "godot", "assets", "models", "security_door.glb")
    frame_glb = os.path.join(ROOT, "godot", "assets", "models", "security_door_frame.glb")

    if qa_leaf.get("pass") and qa_frame.get("pass"):
        # Export moving leaf + convex peephole glass together as security_door.glb
        bpy.ops.object.select_all(action="DESELECT")
        leaf_ob.select_set(True)
        glass_ob.select_set(True)
        bpy.context.view_layer.objects.active = leaf_ob
        bpy.ops.export_scene.gltf(
            filepath=leaf_glb,
            export_format="GLB",
            use_selection=True,
            export_tangents=True,
            export_apply=True,
        )

        # Export static steel frame + guide rails as security_door_frame.glb
        bpy.ops.object.select_all(action="DESELECT")
        frame_ob.select_set(True)
        bpy.context.view_layer.objects.active = frame_ob
        bpy.ops.export_scene.gltf(
            filepath=frame_glb,
            export_format="GLB",
            use_selection=True,
            export_tangents=True,
            export_apply=True,
        )

    report = {
        "ok": True,
        "leaf_tris": len(leaf_ob.data.polygons),
        "glass_tris": len(glass_ob.data.polygons),
        "frame_tris": len(frame_ob.data.polygons),
        "leaf_dimensions_m": [round(v, 3) for v in leaf_ob.dimensions],
        "frame_dimensions_m": [round(v, 3) for v in frame_ob.dimensions],
        "qa_leaf_pass": qa_leaf.get("pass"),
        "qa_leaf_errors": qa_leaf.get("errors"),
        "qa_leaf_warnings": qa_leaf.get("warnings"),
        "qa_frame_pass": qa_frame.get("pass"),
        "qa_frame_errors": qa_frame.get("errors"),
        "qa_frame_warnings": qa_frame.get("warnings"),
        "leaf_glb": leaf_glb if os.path.exists(leaf_glb) else None,
        "leaf_glb_bytes": os.path.getsize(leaf_glb) if os.path.exists(leaf_glb) else 0,
        "frame_glb": frame_glb if os.path.exists(frame_glb) else None,
        "frame_glb_bytes": os.path.getsize(frame_glb) if os.path.exists(frame_glb) else 0,
        "previews": previews,
        "bake_leaf": rep_leaf,
        "bake_frame": rep_frame,
    }
    print("@@JSON@@" + json.dumps(report), flush=True)


if __name__ == "__main__":
    main()
