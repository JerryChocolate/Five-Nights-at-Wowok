import bpy
import bmesh
import math
import os
import json
import random
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "planters")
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


def add_box(bm, center, size, mat_idx=0, bevel=0.0, rot_euler=None):
    cx, cy, cz = center
    sx, sy, sz = size
    rot = Matrix.Identity(4)
    if rot_euler:
        rx, ry, rz = rot_euler
        rot = Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(ry, 4, "Y") @ Matrix.Rotation(rx, 4, "X")
    mat = Matrix.Translation((cx, cy, cz)) @ rot @ Matrix.Diagonal((sx, sy, sz, 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    vset = set(ret["verts"])
    faces = [f for f in bm.faces if all(v in vset for v in f.verts)]
    for f in faces:
        f.material_index = mat_idx
    if bevel > 0.0:
        edges = list({e for f in faces for e in f.edges})
        bmesh.ops.bevel(
            bm, geom=edges, offset=bevel, offset_type="OFFSET",
            segments=1, profile=0.5, affect="EDGES", clamp_overlap=True,
        )
        for f in bm.faces:
            if f.material_index == 0 and mat_idx != 0 and any(v in vset for v in f.verts):
                f.material_index = mat_idx
    return ret["verts"]


def add_cylinder(bm, center, radius, depth, segments=12, axis="Z", mat_idx=0, radius2=None, rot_euler=None):
    if radius2 is None:
        radius2 = radius
    if rot_euler is not None:
        rx, ry, rz = rot_euler
        rot = Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(ry, 4, "Y") @ Matrix.Rotation(rx, 4, "X")
    elif axis == "Z":
        rot = Matrix.Identity(4)
    elif axis == "Y":
        rot = Matrix.Rotation(math.radians(90), 4, "X")
    elif axis == "X":
        rot = Matrix.Rotation(math.radians(90), 4, "Y")
    else:
        rot = Matrix.Identity(4)
    mat = Matrix.Translation(center) @ rot
    ret = bmesh.ops.create_cone(
        bm, cap_ends=True, cap_tris=True, segments=segments,
        radius1=radius, radius2=radius2, depth=depth, matrix=mat,
    )
    vset = set(ret["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
    return ret["verts"]


def add_tapered_tube(bm, points, radii, segments=7, mat_idx=0):
    """Closed manifold tapered tube along a 3D polyline (trunks, stems, branches)."""
    pts = [Vector(p) for p in points]
    rings = []
    for i, (p, rad) in enumerate(zip(pts, radii)):
        if i == 0:
            tan = (pts[1] - pts[0]).normalized()
        elif i == len(pts) - 1:
            tan = (pts[-1] - pts[-2]).normalized()
        else:
            t1 = (pts[i] - pts[i - 1]).normalized()
            t2 = (pts[i + 1] - pts[i]).normalized()
            tan = (t1 + t2).normalized()
            if tan.length < 1e-4:
                tan = t1
        up = Vector((0, 0, 1)) if abs(tan.z) < 0.92 else Vector((1, 0, 0))
        side = tan.cross(up).normalized()
        binorm = side.cross(tan).normalized()
        ring = []
        for s in range(segments):
            ang = 2.0 * math.pi * s / segments
            ring.append(bm.verts.new(p + (side * math.cos(ang) + binorm * math.sin(ang)) * rad))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for s in range(segments):
            sn = (s + 1) % segments
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = mat_idx

    # Bottom cap
    c0 = sum((v.co for v in rings[0]), Vector()) / segments
    vc0 = bm.verts.new(c0)
    for s in range(segments):
        sn = (s + 1) % segments
        f = bm.faces.new((vc0, rings[0][sn], rings[0][s]))
        f.material_index = mat_idx

    # Top cap
    c1 = sum((v.co for v in rings[-1]), Vector()) / segments
    vc1 = bm.verts.new(c1)
    for s in range(segments):
        sn = (s + 1) % segments
        f = bm.faces.new((vc1, rings[-1][s], rings[-1][sn]))
        f.material_index = mat_idx


def add_solid_leaf_blade(bm, origin, direction, length, max_width, arch=0.25, droop=0.15,
                         thickness=0.008, steps=5, twist=0.0, mat_idx=6):
    """Create a watertight, solid 3D arched leaf blade (zero open boundary edges, zero z-fighting)."""
    d = Vector(direction).normalized()
    up = Vector((0, 0, 1))
    side = d.cross(up)
    if side.length < 1e-4:
        side = Vector((1, 0, 0))
    else:
        side.normalize()
    local_up = side.cross(d).normalized()
    orig = Vector(origin)

    # Cross-section rings: 4 verts per ring (left, top-mid, right, bot-mid) -> solid diamond profile
    rings = []
    for i in range(steps):
        t = i / float(steps)  # 0 .. <1
        # Width profile: narrow base -> wide middle -> pointed tip
        w = max_width * math.sin(math.pi * (0.12 + 0.85 * t))
        w = max(w, 0.006)
        th = thickness * (1.0 - 0.5 * t)
        pos = orig + d * (length * t) + local_up * (arch * math.sin(math.pi * t) - droop * (t * t))
        if twist != 0.0:
            rot = Matrix.Rotation(twist * t, 3, d)
            s_dir = rot @ side
            u_dir = rot @ local_up
        else:
            s_dir = side
            u_dir = local_up
        v_l = bm.verts.new(pos - s_dir * (w * 0.5))
        v_t = bm.verts.new(pos + u_dir * (th * 0.5))
        v_r = bm.verts.new(pos + s_dir * (w * 0.5))
        v_b = bm.verts.new(pos - u_dir * (th * 0.5))
        rings.append((v_l, v_t, v_r, v_b))

    tip_pos = orig + d * length + local_up * (-droop)
    v_tip = bm.verts.new(tip_pos)

    # Base cap
    b0 = rings[0]
    f_base = bm.faces.new((b0[0], b0[3], b0[2], b0[1]))
    f_base.material_index = mat_idx

    # Connect rings
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for k in range(4):
            kn = (k + 1) % 4
            f = bm.faces.new((r0[k], r0[kn], r1[kn], r1[k]))
            f.material_index = mat_idx

    # Tip pyramid (4 tris closing to v_tip)
    rl = rings[-1]
    for k in range(4):
        kn = (k + 1) % 4
        f = bm.faces.new((rl[k], rl[kn], v_tip))
        f.material_index = mat_idx


def add_pebble(bm, center, rx, ry, rz, mat_idx=5, rot_euler=None):
    ret = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
    vset = set(ret["verts"])
    c = Vector(center)
    rot = Matrix.Identity(3)
    if rot_euler:
        rot = (Matrix.Rotation(rot_euler[2], 3, "Z")
               @ Matrix.Rotation(rot_euler[1], 3, "Y")
               @ Matrix.Rotation(rot_euler[0], 3, "X"))
    for v in ret["verts"]:
        v.co = rot @ Vector((v.co.x * rx, v.co.y * ry, v.co.z * rz)) + c
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx


def build_planter_base(bm, rng):
    """Shared 1998 Indonesian government monumental marble & brass planter box (2.10 x 2.10 x 0.86m)."""
    # 0: M_MarbleCream, 1: M_MarbleDarkGreen, 2: M_BrassPatina, 3: M_SoilDark, 4: M_UplightGlow, 5: M_RiverPebble
    W = 2.08
    # 1. Dark green-black marble stepped kick plinth (Z = 0.00 to 0.14)
    add_box(bm, (0, 0, 0.07), (W - 0.06, W - 0.06, 0.14), mat_idx=1, bevel=0.006)
    # 2. Lower brass accent strip (Z = 0.14 to 0.175)
    add_box(bm, (0, 0, 0.157), (W - 0.01, W - 0.01, 0.036), mat_idx=2, bevel=0.004)
    # 3. Main cream-veined marble body (Z = 0.17 to 0.78)
    add_box(bm, (0, 0, 0.475), (W - 0.03, W - 0.03, 0.61), mat_idx=0, bevel=0.008)

    # Architectural corner pilasters & recessed molding frames on all 4 sides
    pil_off = (W - 0.03) * 0.5 - 0.07
    for sx in (-1, 1):
        for sy in (-1, 1):
            add_box(bm, (sx * (pil_off + 0.015), sy * (pil_off + 0.015), 0.475),
                    (0.16, 0.16, 0.59), mat_idx=1, bevel=0.006)
    # Raised decorative panel frames on the 4 faces
    face_off = (W - 0.03) * 0.5 + 0.006
    for s in (-1, 1):
        add_box(bm, (0, s * face_off, 0.475), (1.46, 0.024, 0.44), mat_idx=0, bevel=0.004)
        add_box(bm, (s * face_off, 0, 0.475), (0.024, 1.46, 0.44), mat_idx=0, bevel=0.004)
        # Inner thin brass inlay frame
        add_box(bm, (0, s * (face_off + 0.010), 0.475), (1.32, 0.014, 0.34), mat_idx=2, bevel=0.002)
        add_box(bm, (s * (face_off + 0.010), 0, 0.475), (0.014, 1.32, 0.34), mat_idx=2, bevel=0.002)
        # Center dark marble medallion panel
        add_box(bm, (0, s * (face_off + 0.014), 0.475), (1.24, 0.014, 0.28), mat_idx=1, bevel=0.002)
        add_box(bm, (s * (face_off + 0.014), 0, 0.475), (0.014, 1.24, 0.28), mat_idx=1, bevel=0.002)

    # 4. Top coping ledge: tarnished brass rim (Z = 0.772 to 0.848) seated solidly onto marble body
    rim_w = 0.16
    outer = 2.14
    for s in (-1, 1):
        add_box(bm, (0, s * (outer * 0.5 - rim_w * 0.5), 0.812), (outer, rim_w, 0.076), mat_idx=2, bevel=0.006)
        add_box(bm, (s * (outer * 0.5 - rim_w * 0.5), 0, 0.810), (rim_w - 0.006, outer - 2 * rim_w + 0.012, 0.068), mat_idx=2, bevel=0.005)

    # 5. Dark damp soil bed recessed cleanly inside coping (Z = 0.715 to 0.795)
    add_box(bm, (0, 0, 0.755), (1.84, 1.84, 0.08), mat_idx=3)
    # Slight soil mound in center
    add_cylinder(bm, (0, 0, 0.785), radius=0.72, radius2=0.45, depth=0.07, segments=14, axis="Z", mat_idx=3)

    # 6. Two angled brass landscape uplight fixtures at opposite soil corners
    for sx, sy, yaw in ((-0.68, -0.68, math.radians(45)), (0.68, 0.68, math.radians(225))):
        add_cylinder(bm, (sx, sy, 0.805), radius=0.048, depth=0.04, segments=12, axis="Z", mat_idx=2)
        add_cylinder(bm, (sx, sy, 0.855), radius=0.040, depth=0.085, segments=12, mat_idx=2,
                     rot_euler=(math.radians(28), 0, yaw))
        # Warm emissive lens slightly proud of housing
        lx = sx - math.sin(yaw) * 0.022
        ly = sy + math.cos(yaw) * 0.022
        add_cylinder(bm, (lx, ly, 0.892), radius=0.031, depth=0.012, segments=12, mat_idx=4,
                     rot_euler=(math.radians(28), 0, yaw))

    # 7. Scattered smooth river pebbles seated solidly into soil surface
    for _ in range(28):
        px = rng.uniform(-0.78, 0.78)
        py = rng.uniform(-0.78, 0.78)
        if abs(px) > 0.56 and abs(py) > 0.56 and (px * py > 0):
            continue  # Avoid uplight fixtures
        pz = 0.784 + (0.022 if (px * px + py * py) < 0.30 else 0.0)
        rx = rng.uniform(0.035, 0.075)
        ry = rng.uniform(0.030, 0.065)
        rz = rng.uniform(0.022, 0.036)
        add_pebble(bm, (px, py, pz), rx, ry, rz, mat_idx=5,
                   rot_euler=(rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), rng.uniform(0, math.tau)))

    # 8. A few fallen dry leaves seated directly onto the soil with natural tilt
    for _ in range(7):
        fx = rng.uniform(-0.68, 0.68)
        fy = rng.uniform(-0.68, 0.68)
        ang = rng.uniform(0, math.tau)
        fz = 0.784 + (0.020 if (fx * fx + fy * fy) < 0.25 else 0.0) + rng.uniform(-0.004, 0.004)
        add_solid_leaf_blade(
            bm, (fx, fy, fz), (math.cos(ang), math.sin(ang), rng.uniform(0.14, 0.24)),
            length=rng.uniform(0.16, 0.24), max_width=rng.uniform(0.045, 0.072),
            arch=0.025, droop=0.04, thickness=0.009, steps=3, twist=rng.uniform(-0.3, 0.3), mat_idx=9,
        )


def build_variant_palm(bm, rng):
    """Variant 1 (NW): Palem Kuning / Areca Palm — multi-stem golden-green canes + arching pinnate fronds."""
    # 6: M_FoliageDeep, 7: M_FoliageBright, 8: M_WoodBark, 9: M_DryLeaf
    cane_specs = [
        ((0.0, 0.0), 1.45, 0.042, (0.06, 0.04)),
        ((-0.22, 0.16), 1.32, 0.036, (-0.18, 0.14)),
        ((0.24, -0.15), 1.25, 0.035, (0.20, -0.14)),
        ((-0.18, -0.24), 1.10, 0.032, (-0.16, -0.20)),
        ((0.16, 0.25), 1.18, 0.032, (0.14, 0.22)),
        ((0.02, -0.30), 0.92, 0.028, (0.04, -0.26)),
        ((-0.30, -0.02), 0.98, 0.028, (-0.26, 0.02)),
    ]
    for (bx, by), h, r0, (lean_x, lean_y) in cane_specs:
        z0 = 0.755 + rng.uniform(-0.008, 0.008)
        pts = [
            (bx, by, z0),
            (bx + lean_x * 0.35, by + lean_y * 0.35, z0 + h * 0.35),
            (bx + lean_x * 0.72, by + lean_y * 0.72, z0 + h * 0.70),
            (bx + lean_x, by + lean_y, z0 + h),
        ]
        radii = [r0, r0 * 0.85, r0 * 0.70, r0 * 0.55]
        add_tapered_tube(bm, pts, radii, segments=7, mat_idx=7)

        crown = Vector(pts[-1])
        # 5-6 graceful arching palm fronds per cane
        n_fronds = 6 if h > 1.2 else 5
        base_yaw = rng.uniform(0, math.tau)
        for fi in range(n_fronds):
            yaw = base_yaw + fi * (math.tau / n_fronds) + rng.uniform(-0.22, 0.22)
            elev = rng.uniform(0.32, 0.68)
            flen = rng.uniform(0.72, 1.02)
            d_xy = Vector((math.cos(yaw), math.sin(yaw), 0.0))
            f_dir = (d_xy + Vector((0, 0, elev))).normalized()
            # Central rachis stem
            r_pts = [
                crown - Vector((0, 0, 0.04)),
                crown + f_dir * (flen * 0.38) + Vector((0, 0, 0.08)),
                crown + f_dir * (flen * 0.75) + Vector((0, 0, 0.02)),
                crown + f_dir * flen - Vector((0, 0, 0.14)),
            ]
            add_tapered_tube(bm, r_pts, [0.011, 0.008, 0.005, 0.003], segments=5, mat_idx=7)
            # Paired leaflets along actual piecewise rachis segments (solidly attached, non-overlapping)
            side = Vector((-math.sin(yaw), math.cos(yaw), 0.0))
            for li in range(1, 6):
                t = li / 6.0
                # Sample exact point on piecewise rachis (r_pts[1] -> r_pts[2] -> r_pts[3])
                u = t * 2.0
                if u <= 1.0:
                    p_orig = r_pts[1].lerp(r_pts[2], u)
                else:
                    p_orig = r_pts[2].lerp(r_pts[3], u - 1.0)
                lw = 0.055 * (1.0 - 0.45 * abs(t - 0.45))
                llen = 0.28 * (1.0 - 0.35 * t)
                for sgn in (-1, 1):
                    ldir = (d_xy * 0.55 + side * (sgn * 0.85) + Vector((0, 0, 0.15 - 0.25 * t))).normalized()
                    add_solid_leaf_blade(
                        bm, p_orig + side * (sgn * 0.002) + Vector((0, 0, sgn * 0.001)), ldir,
                        length=llen, max_width=lw, arch=0.04, droop=0.08, thickness=0.006, steps=3,
                        mat_idx=6 if (li + fi) % 2 == 0 else 7,
                    )

    # Low fern understory around base
    for i in range(12):
        ang = i * (math.tau / 12.0) + rng.uniform(-0.15, 0.15)
        ox = math.cos(ang) * rng.uniform(0.32, 0.56)
        oy = math.sin(ang) * rng.uniform(0.32, 0.56)
        add_solid_leaf_blade(
            bm, (ox, oy, 0.775 + rng.uniform(-0.008, 0.008)), (math.cos(ang), math.sin(ang), 0.55),
            length=rng.uniform(0.36, 0.52), max_width=0.10, arch=0.12, droop=0.16,
            thickness=0.007, steps=4, mat_idx=6,
        )


def build_variant_sansevieria(bm, rng):
    """Variant 2 (NE): Lidah Mertua (Sansevieria) & Tall Dracaena Canes — sharp architectural 90s office silhouette."""
    # 3 Tall woody Dracaena canes with starburst rosette leaf crowns
    canes = [
        ((-0.18, -0.12), 1.55, 0.048, (-0.10, -0.06)),
        ((0.20, 0.14), 1.28, 0.042, (0.12, 0.08)),
        ((-0.08, 0.26), 1.02, 0.036, (-0.06, 0.14)),
    ]
    for (bx, by), h, r0, (lx, ly) in canes:
        pts = [
            (bx, by, 0.76),
            (bx + lx * 0.4, by + ly * 0.4, 0.76 + h * 0.45),
            (bx + lx, by + ly, 0.76 + h),
        ]
        add_tapered_tube(bm, pts, [r0, r0 * 0.88, r0 * 0.75], segments=8, mat_idx=8)
        top = Vector(pts[-1])
        # Starburst rosette of 14 strap leaves
        for tier, (z_off, elev, llen) in enumerate(((-0.08, 0.15, 0.52), (0.0, 0.48, 0.48), (0.05, 0.85, 0.36))):
            n_l = 6 if tier < 2 else 5
            for i in range(n_l):
                ang = i * (math.tau / n_l) + tier * 0.55 + rng.uniform(-0.15, 0.15)
                ldir = Vector((math.cos(ang), math.sin(ang), elev)).normalized()
                add_solid_leaf_blade(
                    bm, top + Vector((0, 0, z_off + rng.uniform(-0.008, 0.008))), ldir,
                    length=llen, max_width=0.075, arch=0.09, droop=0.18,
                    thickness=0.007, steps=4, twist=rng.uniform(-0.25, 0.25),
                    mat_idx=6 if tier == 0 else 7,
                )

    # Dense clusters of upright twisted Sansevieria (Lidah Mertua) sword blades
    clusters = [
        (0.32, -0.28), (-0.42, 0.22), (0.05, -0.45), (-0.36, -0.34), (0.42, 0.26), (0.12, 0.44),
    ]
    for cx, cy in clusters:
        n_blades = rng.randint(6, 9)
        for i in range(n_blades):
            ang = i * (math.tau / n_blades) + rng.uniform(-0.3, 0.3)
            ox = cx + math.cos(ang) * rng.uniform(0.03, 0.13)
            oy = cy + math.sin(ang) * rng.uniform(0.03, 0.13)
            tilt = rng.uniform(0.10, 0.28)
            ldir = Vector((math.cos(ang) * tilt, math.sin(ang) * tilt, 1.0)).normalized()
            add_solid_leaf_blade(
                bm, (ox, oy, 0.768 + rng.uniform(-0.010, 0.010)), ldir,
                length=rng.uniform(0.55, 0.96), max_width=rng.uniform(0.085, 0.125),
                arch=0.03, droop=0.04, thickness=0.010, steps=4,
                twist=rng.uniform(-0.55, 0.55),
                mat_idx=7 if i % 3 == 0 else 6,
            )


def build_variant_ficus(bm, rng):
    """Variant 3 (SW): Ficus / Beringin Indoor & Boston Ferns — sculptural gnarled trunk + layered broad canopy."""
    # Main twisted woody trunk splitting into 4 major limbs
    trunk_pts = [
        (0.0, 0.0, 0.76),
        (0.06, -0.05, 1.15),
        (-0.04, 0.04, 1.55),
        (0.02, -0.02, 1.88),
    ]
    add_tapered_tube(bm, trunk_pts, [0.095, 0.078, 0.062, 0.045], segments=9, mat_idx=8)
    # Surface buttress roots into soil
    for i in range(4):
        ang = i * (math.tau / 4.0) + 0.4
        r_pts = [
            (math.cos(ang) * 0.06, math.sin(ang) * 0.06, 0.91 + i * 0.008),
            (math.cos(ang) * 0.22, math.sin(ang) * 0.22, 0.82 + i * 0.005),
            (math.cos(ang) * 0.36, math.sin(ang) * 0.36, 0.752 + i * 0.006),
        ]
        add_tapered_tube(bm, r_pts, [0.036, 0.024, 0.014], segments=6, mat_idx=8)

    # 6 spreading branches with dense broad Ficus leaf clusters
    branches = [
        (Vector((0.04, -0.04, 1.48)), Vector((0.55, -0.45, 2.05))),
        (Vector((-0.03, 0.03, 1.56)), Vector((-0.58, 0.40, 2.15))),
        (Vector((0.0, 0.02, 1.68)), Vector((-0.45, -0.52, 2.30))),
        (Vector((0.02, -0.02, 1.75)), Vector((0.48, 0.50, 2.38))),
        (Vector((0.02, -0.02, 1.85)), Vector((0.12, -0.18, 2.68))),
        (Vector((-0.02, 0.02, 1.80)), Vector((-0.18, 0.22, 2.62))),
    ]
    for p0, p1 in branches:
        mid = p0.lerp(p1, 0.5) + Vector((rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08), 0.12))
        add_tapered_tube(bm, [p0, mid, p1], [0.036, 0.024, 0.012], segments=6, mat_idx=8)
        # Leaf canopy clusters staggered along the branch segment (solidly attached, zero overlap)
        for li in range(16):
            t_b = 0.25 + 0.75 * (li / 15.0)
            anchor = mid.lerp(p1, t_b)
            ang = li * 2.39996 + rng.uniform(-0.18, 0.18)  # Golden angle spiral around branch
            elev = rng.uniform(-0.15, 0.65)
            ldir = Vector((math.cos(ang), math.sin(ang), elev)).normalized()
            add_solid_leaf_blade(
                bm, anchor, ldir,
                length=rng.uniform(0.24, 0.36), max_width=rng.uniform(0.11, 0.16),
                arch=rng.uniform(0.03, 0.11), droop=rng.uniform(0.06, 0.13),
                thickness=0.009, steps=3, twist=rng.uniform(-0.45, 0.45),
                mat_idx=6 if li % 3 != 0 else 7,
            )

    # Lush spreading fern ring around soil base
    for i in range(18):
        ang = i * (math.tau / 18.0) + rng.uniform(-0.12, 0.12)
        ox = math.cos(ang) * rng.uniform(0.24, 0.55)
        oy = math.sin(ang) * rng.uniform(0.24, 0.55)
        add_solid_leaf_blade(
            bm, (ox, oy, 0.775 + rng.uniform(-0.010, 0.010)), (math.cos(ang), math.sin(ang), rng.uniform(0.35, 0.75)),
            length=rng.uniform(0.42, 0.62), max_width=0.11, arch=0.14, droop=0.22,
            thickness=0.007, steps=4, mat_idx=7 if i % 2 == 0 else 6,
        )


def build_variant_philodendron(bm, rng):
    """Variant 4 (SE): Philodendron / Kuping Gajah & Slightly Wilting 1998 Palm — dramatic horror corner."""
    # Large dramatic broad-leaf Philodendron / Elephant Ear stems radiating from center
    for i in range(14):
        ang = i * (math.tau / 14.0) + rng.uniform(-0.18, 0.18)
        h = rng.uniform(0.55, 1.15)
        spread = rng.uniform(0.38, 0.72)
        ox = math.cos(ang) * rng.uniform(0.04, 0.22)
        oy = math.sin(ang) * rng.uniform(0.04, 0.22)
        tip = Vector((ox + math.cos(ang) * spread, oy + math.sin(ang) * spread, 0.76 + h))
        mid = Vector((ox + math.cos(ang) * spread * 0.45, oy + math.sin(ang) * spread * 0.45, 0.76 + h * 0.62))
        add_tapered_tube(bm, [(ox, oy, 0.76), mid, tip], [0.018, 0.013, 0.009], segments=6, mat_idx=6)
        # Huge broad elephant-ear leaf drooping outward
        ldir = Vector((math.cos(ang), math.sin(ang), -0.35)).normalized()
        is_yellow = (i in (2, 7, 11))
        add_solid_leaf_blade(
            bm, tip - Vector((0, 0, 0.01)), ldir,
            length=rng.uniform(0.46, 0.66), max_width=rng.uniform(0.28, 0.40),
            arch=0.08, droop=0.18, thickness=0.009, steps=4,
            mat_idx=9 if is_yellow else (6 if i % 2 == 0 else 7),
        )

    # 3 taller, slightly leaning/neglected palm stems rising from behind with drooping/yellowing fronds
    for bx, by, h, lean in ((-0.24, -0.22, 1.48, (-0.18, -0.14)), (0.20, 0.20, 1.35, (0.16, 0.14)), (-0.10, 0.24, 1.15, (-0.10, 0.20))):
        pts = [
            (bx, by, 0.76),
            (bx + lean[0] * 0.5, by + lean[1] * 0.5, 0.76 + h * 0.5),
            (bx + lean[0], by + lean[1], 0.76 + h),
        ]
        add_tapered_tube(bm, pts, [0.036, 0.028, 0.020], segments=7, mat_idx=8)
        top = Vector(pts[-1])
        for fi in range(5):
            yaw = fi * (math.tau / 5.0) + rng.uniform(-0.25, 0.25)
            d_xy = Vector((math.cos(yaw), math.sin(yaw), 0.0))
            is_dry = (fi % 2 == 1)
            add_solid_leaf_blade(
                bm, top - Vector((0, 0, 0.02)), (d_xy + Vector((0, 0, 0.22 if not is_dry else -0.05))).normalized(),
                length=rng.uniform(0.68, 0.92), max_width=0.16,
                arch=0.14, droop=0.38 if is_dry else 0.24,
                thickness=0.008, steps=5, mat_idx=9 if is_dry else 6,
            )


VARIANTS = [
    ("planter_palm", "Planter_Palm", 19985, build_variant_palm),
    ("planter_sansevieria", "Planter_Sansevieria", 19982, build_variant_sansevieria),
    ("planter_ficus", "Planter_Ficus", 19993, build_variant_ficus),
    ("planter_philodendron", "Planter_Philodendron", 19984, build_variant_philodendron),
]


def build_all():
    results = []
    for slug, obj_name, seed, plant_fn in VARIANTS:
        clear_scene()
        rng = random.Random(seed)
        mats = [
            make_mat("M_MarbleCream", (0.74, 0.70, 0.62), metallic=0.0, roughness=0.34),         # 0
            make_mat("M_MarbleDarkGreen", (0.09, 0.14, 0.11), metallic=0.0, roughness=0.30),     # 1
            make_mat("M_BrassPatina", (0.58, 0.44, 0.18), metallic=0.84, roughness=0.38),        # 2
            make_mat("M_SoilDark", (0.08, 0.06, 0.045), metallic=0.0, roughness=0.92),           # 3
            make_mat("M_UplightGlow", (1.0, 0.84, 0.52), metallic=0.0, roughness=0.2,
                     emission=(1.0, 0.82, 0.46), emission_strength=1.0),                         # 4
            make_mat("M_RiverPebble", (0.34, 0.33, 0.30), metallic=0.0, roughness=0.68),         # 5
            make_mat("M_FoliageDeep", (0.08, 0.22, 0.08), metallic=0.0, roughness=0.42),         # 6
            make_mat("M_FoliageBright", (0.16, 0.34, 0.11), metallic=0.0, roughness=0.40),       # 7
            make_mat("M_WoodBark", (0.20, 0.14, 0.09), metallic=0.0, roughness=0.82),            # 8
            make_mat("M_DryLeaf", (0.34, 0.24, 0.10), metallic=0.0, roughness=0.78),             # 9
        ]

        bm = bmesh.new()
        build_planter_base(bm, rng)
        plant_fn(bm, rng)

        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

        me = bpy.data.meshes.new(f"{obj_name}_Mesh")
        bm.to_mesh(me)
        bm.free()
        for m in mats:
            me.materials.append(m)
        ob = bpy.data.objects.new(obj_name, me)
        bpy.context.scene.collection.objects.link(ob)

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
        out_blend = os.path.join(ART, f"{slug}_base.blend")
        bpy.ops.wm.save_as_mainfile(filepath=out_blend)
        results.append({
            "slug": slug,
            "object": obj_name,
            "tris": tris,
            "dim": [round(x, 3) for x in ob.dimensions],
            "blend": out_blend,
        })

    print("@@JSON@@" + json.dumps({"ok": True, "variants": results}))


if __name__ == "__main__":
    build_all()
