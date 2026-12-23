import bpy
import bmesh
import math
import os
import json
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "server_rack")
os.makedirs(ART, exist_ok=True)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0


def make_mat(name, color, metallic=0.0, roughness=0.5, emission=None, emission_strength=0.0, alpha=1.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if alpha < 1.0:
        bsdf.inputs["Alpha"].default_value = alpha
    if emission is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def add_box(bm, center, size, mat_idx=0, bevel=0.0, bevel_segs=1):
    """Create a manifold box at center=(x,y,z) with size=(sx,sy,sz)."""
    cx, cy, cz = center
    sx, sy, sz = size
    mat = Matrix.Translation((cx, cy, cz)) @ Matrix.Diagonal((sx, sy, sz, 1.0))
    ret = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    verts = ret["verts"]
    vset = set(verts)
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
        # Re-assign material index to newly created bevel faces
        for f in bm.faces:
            if f.material_index == 0 and mat_idx != 0 and any(v in vset for v in f.verts):
                f.material_index = mat_idx
    return verts


def add_cylinder(bm, center, radius, depth, segments=12, axis="Z", mat_idx=0):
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
        radius2=radius,
        depth=depth,
        matrix=mat,
    )
    vset = set(ret["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
    return ret["verts"]


def add_tube_along_points(bm, points, radius=0.008, segments=6, mat_idx=0):
    """Build a closed manifold tube along a 3D polyline (for patch cables)."""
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

    # Side quads
    for i in range(len(rings) - 1):
        r0 = rings[i]
        r1 = rings[i + 1]
        for s in range(segments):
            s_next = (s + 1) % segments
            f = bm.faces.new((r0[s], r0[s_next], r1[s_next], r1[s]))
            f.material_index = mat_idx

    # End caps (fan-triangulated to avoid n-gons)
    c0 = sum((v.co for v in rings[0]), Vector()) / len(rings[0])
    v_c0 = bm.verts.new(c0)
    for s in range(segments):
        s_next = (s + 1) % segments
        f = bm.faces.new((v_c0, rings[0][s_next], rings[0][s]))
        f.material_index = mat_idx
    c1 = sum((v.co for v in rings[-1]), Vector()) / len(rings[-1])
    v_c1 = bm.verts.new(c1)
    for s in range(segments):
        s_next = (s + 1) % segments
        f = bm.faces.new((v_c1, rings[-1][s], rings[-1][s_next]))
        f.material_index = mat_idx


def create_mesh_obj(name, bm, materials):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in materials:
        me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    # Smooth shading with angle-based sharp edges
    for p in me.polygons:
        p.use_smooth = False
    return ob


def build_server_rack():
    clear_scene()

    # Materials (indices 0..10)
    m_cabinet = make_mat("M_CabinetSteel", (0.14, 0.16, 0.18), metallic=0.38, roughness=0.52)
    m_cabinet_dark = make_mat("M_CabinetDark", (0.08, 0.09, 0.10), metallic=0.30, roughness=0.58)
    m_beige = make_mat("M_BeigeChassis", (0.64, 0.59, 0.49), metallic=0.05, roughness=0.54)
    m_server_grey = make_mat("M_ServerDarkGrey", (0.20, 0.22, 0.25), metallic=0.45, roughness=0.46)
    m_bare_metal = make_mat("M_BareMetal", (0.55, 0.58, 0.61), metallic=0.88, roughness=0.35)
    m_rubber = make_mat("M_DarkRubber", (0.05, 0.05, 0.055), metallic=0.0, roughness=0.82)
    m_cable_blue = make_mat("M_CableBlue", (0.14, 0.25, 0.42), metallic=0.0, roughness=0.62)
    m_cable_yellow = make_mat("M_CableYellow", (0.68, 0.56, 0.22), metallic=0.0, roughness=0.62)
    m_led_green = make_mat("M_LED_Green", (0.12, 0.95, 0.25), metallic=0.0, roughness=0.2,
                           emission=(0.10, 1.0, 0.22), emission_strength=4.5)
    m_led_amber = make_mat("M_LED_Amber", (1.0, 0.62, 0.08), metallic=0.0, roughness=0.2,
                           emission=(1.0, 0.55, 0.05), emission_strength=4.2)
    m_led_red = make_mat("M_LED_Red", (0.95, 0.10, 0.08), metallic=0.0, roughness=0.2,
                         emission=(1.0, 0.08, 0.06), emission_strength=4.8)
    m_led_cyan = make_mat("M_LED_Cyan", (0.12, 0.85, 0.98), metallic=0.0, roughness=0.2,
                          emission=(0.10, 0.88, 1.0), emission_strength=4.2)
    m_label = make_mat("M_AssetLabel", (0.76, 0.72, 0.60), metallic=0.05, roughness=0.65)

    mats = [
        m_cabinet,       # 0
        m_cabinet_dark,  # 1
        m_beige,         # 2
        m_server_grey,   # 3
        m_bare_metal,    # 4
        m_rubber,        # 5
        m_cable_blue,    # 6
        m_cable_yellow,  # 7
        m_led_green,     # 8
        m_led_amber,     # 9
        m_led_red,       # 10
        m_led_cyan,      # 11
        m_label,         # 12
    ]

    bm = bmesh.new()

    # Overall dimensions (meters): W=0.84, D=0.98, H=2.18, front faces -Y
    W = 0.84
    D = 0.98
    H = 2.18
    HALF_W = W * 0.5   # 0.42
    HALF_D = D * 0.5   # 0.49

    # ------------------------------------------------------------------
    # 1. BASE PLINTH & 4 INDUSTRIAL LEVELING FEET (Z = 0.00 to 0.095)
    # ------------------------------------------------------------------
    foot_xs = (-0.35, 0.35)
    foot_ys = (-0.41, 0.41)
    for fx in foot_xs:
        for fy in foot_ys:
            # Rubber pad touching Z=0.0
            add_cylinder(bm, (fx, fy, 0.012), radius=0.036, depth=0.024, segments=12, axis="Z", mat_idx=5)
            # Threaded steel stem connecting into plinth
            add_cylinder(bm, (fx, fy, 0.038), radius=0.014, depth=0.034, segments=8, axis="Z", mat_idx=4)

    # Heavy welded base plinth (Z = 0.045 to 0.105)
    add_box(bm, (0.0, 0.0, 0.075), (W - 0.014, D - 0.014, 0.060), mat_idx=1, bevel=0.004)
    # Recessed lower skirt kick-plate (proud on front of plinth)
    add_box(bm, (0.0, -HALF_D + 0.004, 0.075), (W - 0.08, 0.014, 0.042), mat_idx=0)

    # ------------------------------------------------------------------
    # 2. MAIN CABINET OUTER FRAME, ROOF, SIDE PANELS & REAR DOOR
    # ------------------------------------------------------------------
    post_w = 0.052
    post_d = 0.052
    frame_z0 = 0.105
    frame_z1 = 2.125
    frame_h = frame_z1 - frame_z0
    frame_zc = (frame_z0 + frame_z1) * 0.5

    # 4 vertical corner posts (slight Z overlap into plinth & roof for solid contact, no coplanar faces)
    for sx in (-1, 1):
        for sy in (-1, 1):
            px = sx * (HALF_W - post_w * 0.5)
            py = sy * (HALF_D - post_d * 0.5)
            add_box(bm, (px, py, frame_zc), (post_w, post_d, frame_h + 0.012), mat_idx=0, bevel=0.004)

    # Top horizontal structural cap & roof (Z = 2.125 to 2.180)
    add_box(bm, (0.0, 0.0, 2.152), (W + 0.008, D + 0.008, 0.055), mat_idx=0, bevel=0.005)
    # Top exhaust fan housing tray (Z = 2.178 to 2.194)
    add_box(bm, (0.0, -0.05, 2.184), (0.58, 0.44, 0.018), mat_idx=1, bevel=0.003)
    # 2 top exhaust fan rings + hub + cross guard (offset Z slightly so bars never coplanar-overlap)
    for fx in (-0.15, 0.15):
        add_cylinder(bm, (fx, -0.05, 2.192), radius=0.105, depth=0.010, segments=16, axis="Z", mat_idx=3)
        add_cylinder(bm, (fx, -0.05, 2.204), radius=0.030, depth=0.020, segments=12, axis="Z", mat_idx=1)
        add_box(bm, (fx, -0.05, 2.200), (0.195, 0.012, 0.004), mat_idx=4)
        add_box(bm, (fx, -0.05, 2.206), (0.012, 0.195, 0.004), mat_idx=4)
    # Top rear cable entry port
    add_box(bm, (0.0, 0.34, 2.184), (0.34, 0.12, 0.018), mat_idx=5, bevel=0.003)

    # Left & Right Side Panels (slightly inset in X from corner posts to prevent coplanar faces)
    panel_t = 0.018
    panel_d = D - 2 * post_d + 0.016
    for sx in (-1, 1):
        px = sx * (HALF_W - 0.016)
        add_box(bm, (px, 0.0, frame_zc), (panel_t, panel_d, frame_h - 0.006), mat_idx=0)
        # Side panel recessed handle
        add_box(bm, (sx * (HALF_W - 0.005), 0.0, 1.15), (0.012, 0.12, 0.032), mat_idx=1, bevel=0.002)
        # Upper & lower side louver ribs (6 ribs each)
        for z_base in (0.28, 1.72):
            for i in range(6):
                lz = z_base + i * 0.036
                add_box(bm, (sx * (HALF_W - 0.004), 0.0, lz), (0.012, 0.56, 0.014), mat_idx=1)

    # Rear Door Panel (slightly inset in Y from corner posts)
    rear_w = W - 2 * post_w + 0.016
    add_box(bm, (0.0, HALF_D - 0.018, frame_zc), (rear_w, 0.022, frame_h - 0.006), mat_idx=0)
    # Rear vertical vent louver columns (upper & lower)
    for z_base in (0.26, 1.24):
        for i in range(12):
            lz = z_base + i * 0.042
            add_box(bm, (0.0, HALF_D - 0.005, lz), (0.54, 0.012, 0.015), mat_idx=1)
    # Rear door handle (embedded cleanly into rear door panel)
    add_box(bm, (-0.28, HALF_D - 0.002, 1.12), (0.036, 0.024, 0.13), mat_idx=1, bevel=0.003)

    # ------------------------------------------------------------------
    # 3. FRONT DOOR FRAME (PERIMETER STEEL + HINGES + SWING HANDLE)
    # ------------------------------------------------------------------
    # Door sits proud of corner posts at Y = -HALF_D - 0.018 to -HALF_D + 0.010
    door_y = -HALF_D - 0.006
    door_t = 0.028
    stile_w = 0.088   # Left/right metal frame width around glass
    top_rail_h = 0.105
    bot_rail_h = 0.095

    # Left & Right stiles
    for sx in (-1, 1):
        add_box(bm, (sx * (HALF_W - stile_w * 0.5), door_y, frame_zc),
                (stile_w, door_t, frame_h), mat_idx=0, bevel=0.004)
    # Top & Bottom horizontal door rails (slightly recessed 3mm in Y thickness so no coplanar overlap with stiles)
    inner_win_w = W - 2 * stile_w  # 0.664 m
    add_box(bm, (0.0, door_y, frame_z1 - top_rail_h * 0.5),
            (inner_win_w + 0.012, door_t - 0.004, top_rail_h), mat_idx=0, bevel=0.003)
    add_box(bm, (0.0, door_y, frame_z0 + bot_rail_h * 0.5),
            (inner_win_w + 0.012, door_t - 0.004, bot_rail_h), mat_idx=0, bevel=0.003)

    # Rubber glass gasket frame around inner window opening (non-overlapping corners)
    win_z0 = frame_z0 + bot_rail_h
    win_z1 = frame_z1 - top_rail_h
    win_h = win_z1 - win_z0
    win_zc = (win_z0 + win_z1) * 0.5
    gasket_t = 0.014
    for sx in (-1, 1):
        add_box(bm, (sx * (inner_win_w * 0.5 - gasket_t * 0.5), door_y, win_zc),
                (gasket_t, door_t + 0.006, win_h - 2 * gasket_t + 0.004), mat_idx=5)
    for zz in (win_z0 + gasket_t * 0.5, win_z1 - gasket_t * 0.5):
        add_box(bm, (0.0, door_y, zz),
                (inner_win_w + 0.004, door_t + 0.004, gasket_t), mat_idx=5)

    # 3 heavy barrel hinges on the left edge (X = -HALF_W - 0.006)
    for hz in (0.32, 1.11, 1.90):
        add_cylinder(bm, (-HALF_W - 0.008, door_y, hz), radius=0.010, depth=0.068, segments=10, axis="Z", mat_idx=4)
        add_box(bm, (-HALF_W + 0.006, door_y, hz), (0.024, 0.018, 0.044), mat_idx=1)

    # Industrial locking swing-handle on right stile (X = +HALF_W - 0.042)
    hx = HALF_W - 0.042
    hy = door_y - door_t * 0.5
    add_box(bm, (hx, hy - 0.008, 1.12), (0.042, 0.020, 0.165), mat_idx=1, bevel=0.003)
    add_box(bm, (hx, hy - 0.022, 1.10), (0.022, 0.016, 0.110), mat_idx=4, bevel=0.003)
    add_cylinder(bm, (hx, hy - 0.019, 1.175), radius=0.011, depth=0.012, segments=12, axis="Y", mat_idx=4)

    # 1998 asset/inventory nameplate on top door rail
    add_box(bm, (-0.18, hy - 0.002, frame_z1 - top_rail_h * 0.5), (0.14, 0.008, 0.036), mat_idx=12)
    add_box(bm, (0.20, hy - 0.002, frame_z1 - top_rail_h * 0.5), (0.09, 0.008, 0.028), mat_idx=4)

    # ------------------------------------------------------------------
    # 4. INTERIOR 19-INCH MOUNTING RAILS & VERTICAL CABLE MANAGERS
    # ------------------------------------------------------------------
    rail_y = -0.375
    rail_x = 0.258  # 19-inch rack outer ear spacing ~0.483m + rail flange
    for sx in (-1, 1):
        # Front vertical mounting rail (spans into plinth & roof)
        add_box(bm, (sx * rail_x, rail_y, frame_zc), (0.028, 0.036, frame_h + 0.010), mat_idx=4)
        # Rear vertical mounting rail
        add_box(bm, (sx * rail_x, 0.30, frame_zc), (0.028, 0.036, frame_h + 0.010), mat_idx=4)
        # Side horizontal support depth beams (3 levels, cleanly seated inside side panels)
        for bz in (0.20, 1.10, 2.00):
            add_box(bm, (sx * (rail_x + 0.070), -0.04, bz), (0.14, 0.72, 0.032), mat_idx=1)
        # Vertical cable management D-rings on left/right side of front rail (no shared coplanar faces)
        for rz in (0.48, 0.88, 1.28, 1.68, 1.92):
            add_box(bm, (sx * 0.305, rail_y - 0.026, rz), (0.062, 0.012, 0.018), mat_idx=1)
            add_box(bm, (sx * 0.340, rail_y - 0.006, rz), (0.014, 0.040, 0.012), mat_idx=1)

    # ------------------------------------------------------------------
    # 5. RACK-MOUNTED 1998 SERVER HARDWARE (BOTTOM TO TOP)
    # ------------------------------------------------------------------
    face_y = rail_y - 0.018   # -0.393
    chassis_d = 0.64
    chassis_yc = face_y + chassis_d * 0.5  # -0.073
    rack_w = 0.494

    def add_rack_unit(z_bot, height, body_mat, bezel_mat, ears=True, handles=False):
        zc = z_bot + height * 0.5
        # Main recessed steel chassis body (extends slightly into faceplate for solid contact)
        add_box(bm, (0.0, chassis_yc + 0.004, zc), (0.448, chassis_d, height - 0.008), mat_idx=body_mat)
        # Front faceplate / bezel (overlaps mounting rails on left/right)
        add_box(bm, (0.0, face_y, zc), (rack_w, 0.026, height - 0.004), mat_idx=bezel_mat, bevel=0.002)
        if ears:
            for sx in (-1, 1):
                add_cylinder(bm, (sx * 0.232, face_y - 0.015, zc + height * 0.25), 0.005, 0.008, 6, "Y", mat_idx=4)
                add_cylinder(bm, (sx * 0.232, face_y - 0.015, zc - height * 0.25), 0.005, 0.008, 6, "Y", mat_idx=4)
        if handles:
            for sx in (-1, 1):
                hx_u = sx * 0.214
                add_box(bm, (hx_u, face_y - 0.020, zc + height * 0.24), (0.008, 0.024, 0.008), mat_idx=4)
                add_box(bm, (hx_u, face_y - 0.020, zc - height * 0.24), (0.008, 0.024, 0.008), mat_idx=4)
                add_box(bm, (hx_u, face_y - 0.034, zc), (0.014, 0.010, height * 0.58), mat_idx=4)
        return zc

    def add_led(x, z, mat_idx, size=0.010, y_off=-0.015):
        add_box(bm, (x, face_y + y_off, z), (size, 0.010, size * 0.75), mat_idx=mat_idx)

    # --- A. Bottom 5U Heavy UPS / Battery Unit (Z = 0.15 to 0.37) ---
    zc = add_rack_unit(0.15, 0.22, body_mat=1, bezel_mat=1, ears=True, handles=True)
    # Front intake grille slats (left side)
    for i in range(6):
        add_box(bm, (-0.10, face_y - 0.014, 0.19 + i * 0.026), (0.18, 0.008, 0.012), mat_idx=3)
    # Status bezel + analog/LCD load meter + rocker switch (right side)
    add_box(bm, (0.10, face_y - 0.014, zc + 0.025), (0.13, 0.010, 0.068), mat_idx=3)
    add_box(bm, (0.10, face_y - 0.017, zc + 0.025), (0.09, 0.008, 0.032), mat_idx=11)  # Cyan backlit UPS LCD
    add_box(bm, (0.12, face_y - 0.016, zc - 0.048), (0.028, 0.014, 0.038), mat_idx=10) # Red breaker switch
    # UPS LEDs
    add_led(0.04, zc - 0.045, 8, 0.012)  # Green mains OK
    add_led(0.065, zc - 0.045, 9, 0.012) # Amber battery
    add_led(0.090, zc - 0.045, 10, 0.012) # Red overload

    # --- B. Two Retro 1998 Beige 4U Rackmount Servers (Z = 0.40..0.58 and 0.60..0.78) ---
    for idx, zb in enumerate((0.40, 0.60)):
        zc = add_rack_unit(zb, 0.175, body_mat=3, bezel_mat=2, ears=True, handles=True)
        # Left intake louver block
        for i in range(5):
            add_box(bm, (-0.12, face_y - 0.014, zb + 0.032 + i * 0.025), (0.15, 0.008, 0.012), mat_idx=1)
        # 5.25" CD-ROM & DAT tape bay bezels (center-right)
        for bi, bz in enumerate((zc + 0.042, zc + 0.002, zc - 0.038)):
            add_box(bm, (0.045, face_y - 0.015, bz), (0.148, 0.010, 0.032), mat_idx=2, bevel=0.001)
            add_box(bm, (0.045, face_y - 0.019, bz), (0.122, 0.006, 0.008), mat_idx=1) # Tray slot
        # 3.5" floppy bay & power button on far right
        add_box(bm, (0.165, face_y - 0.016, zc + 0.032), (0.044, 0.012, 0.028), mat_idx=1)
        add_box(bm, (0.165, face_y - 0.017, zc - 0.035), (0.024, 0.012, 0.024), mat_idx=3)
        # Classic green power + amber HDD LEDs
        add_led(0.155, zc - 0.005, 8, 0.011)
        add_led(0.178, zc - 0.005, 9 if idx == 0 else 8, 0.011)

    # --- C. 3U SCSI Hot-Swap Storage / Tape Array (Z = 0.81 to 0.945) ---
    zc = add_rack_unit(0.81, 0.132, body_mat=1, bezel_mat=3, ears=True, handles=True)
    # 6 vertical SCSI drive caddies
    for i in range(6):
        dx = -0.165 + i * 0.066
        add_box(bm, (dx, face_y - 0.016, zc), (0.056, 0.014, 0.105), mat_idx=1, bevel=0.002)
        add_box(bm, (dx, face_y - 0.024, zc - 0.032), (0.044, 0.008, 0.014), mat_idx=4) # Latch tab
        add_led(dx - 0.014, zc + 0.034, 8, 0.009, y_off=-0.024)
        if i in (1, 4):
            add_led(dx + 0.012, zc + 0.034, 9, 0.009, y_off=-0.024)
        elif i == 3:
            add_led(dx + 0.012, zc + 0.034, 10, 0.009, y_off=-0.024)

    # --- D. 1U Stowed KVM Console Drawer (Z = 0.97 to 1.015) ---
    zc = add_rack_unit(0.97, 0.044, body_mat=1, bezel_mat=2, ears=True, handles=False)
    add_box(bm, (0.0, face_y - 0.020, zc), (0.16, 0.016, 0.016), mat_idx=1) # Center pull handle
    add_led(0.17, zc, 8, 0.009)

    # --- E. 4× 2U & 1U Industrial Rackmount Servers (Z = 1.04 to 1.48) ---
    server_specs = [
        (1.04, 0.088, 3, [8, 8, 9, 8]),
        (1.14, 0.088, 1, [8, 11, 8, 9]),
        (1.24, 0.088, 2, [8, 8, 10, 8]),  # Another retro beige 2U server
        (1.34, 0.044, 3, [8, 9, 8]),
        (1.395, 0.044, 1, [8, 11, 9]),
    ]
    for zb, sh, bmat, leds in server_specs:
        zc = add_rack_unit(zb, sh, body_mat=1, bezel_mat=bmat, ears=True, handles=False)
        # Front ventilation slots
        add_box(bm, (-0.06, face_y - 0.014, zc), (0.24, 0.008, sh * 0.56), mat_idx=1)
        # LED cluster on right
        for li, lmat in enumerate(leds):
            add_led(0.105 + li * 0.022, zc, lmat, 0.010)

    # --- F. Network Switch + Patch Panels + 3D Patch Cables (Z = 1.48 to 1.82) ---
    # 2U Network Switch (Z = 1.48..1.568)
    zc_sw = add_rack_unit(1.48, 0.088, body_mat=1, bezel_mat=3, ears=True, handles=False)
    for b in range(3):
        bx = -0.13 + b * 0.115
        add_box(bm, (bx, face_y - 0.015, zc_sw - 0.012), (0.095, 0.010, 0.030), mat_idx=1)
        # Tiny link LEDs above each port bank
        for k in range(3):
            add_led(bx - 0.030 + k * 0.030, zc_sw + 0.020, 8 if (b + k) % 3 != 0 else 9, 0.008)
    add_led(0.18, zc_sw + 0.018, 11, 0.011)
    add_led(0.18, zc_sw - 0.016, 8, 0.011)

    # 1U Cable Brush / Organizer (Z = 1.585..1.628)
    zc_org = add_rack_unit(1.585, 0.042, body_mat=1, bezel_mat=1, ears=True, handles=False)
    for rx in (-0.15, -0.05, 0.05, 0.15):
        add_box(bm, (rx, face_y - 0.026, zc_org), (0.014, 0.028, 0.032), mat_idx=4)

    # 2U Patch Panel (Z = 1.645..1.733)
    zc_pp = add_rack_unit(1.645, 0.088, body_mat=1, bezel_mat=1, ears=True, handles=False)
    for b in range(4):
        bx = -0.155 + b * 0.103
        add_box(bm, (bx, face_y - 0.015, zc_pp + 0.014), (0.082, 0.010, 0.022), mat_idx=3)
        add_box(bm, (bx, face_y - 0.015, zc_pp - 0.016), (0.082, 0.010, 0.022), mat_idx=3)
        add_box(bm, (bx, face_y - 0.016, zc_pp + 0.032), (0.076, 0.006, 0.010), mat_idx=12) # Label strip

    # 3D Cat5 Patch Cables arcing cleanly from Patch Panel to Switch & Side Cable Managers
    cable_routes = [
        # (points, mat_idx)
        ([(-0.16, face_y - 0.012, zc_pp - 0.014), (-0.18, face_y - 0.048, zc_pp - 0.04),
          (-0.27, face_y - 0.052, zc_org), (-0.28, face_y - 0.045, zc_sw - 0.01),
          (-0.15, face_y - 0.012, zc_sw - 0.012)], 6),
        ([(-0.12, face_y - 0.012, zc_pp + 0.014), (-0.14, face_y - 0.055, zc_pp - 0.02),
          (-0.29, face_y - 0.058, zc_org - 0.02), (-0.30, face_y - 0.048, zc_sw - 0.02),
          (-0.10, face_y - 0.012, zc_sw - 0.012)], 7),
        ([(-0.04, face_y - 0.012, zc_pp - 0.014), (-0.05, face_y - 0.046, zc_org),
          (-0.02, face_y - 0.012, zc_sw - 0.012)], 6),
        ([(0.05, face_y - 0.012, zc_pp + 0.014), (0.08, face_y - 0.052, zc_org),
          (0.01, face_y - 0.012, zc_sw - 0.012)], 2),
        ([(0.14, face_y - 0.012, zc_pp - 0.014), (0.22, face_y - 0.050, zc_org),
          (0.28, face_y - 0.048, zc_sw - 0.01), (0.11, face_y - 0.012, zc_sw - 0.012)], 6),
        ([(0.17, face_y - 0.012, zc_pp + 0.014), (0.29, face_y - 0.054, zc_pp - 0.03),
          (0.30, face_y - 0.040, 1.28), (0.29, face_y - 0.032, 0.88),
          (0.24, face_y + 0.010, 0.72)], 7),
        ([(-0.18, face_y - 0.012, zc_pp + 0.014), (-0.30, face_y - 0.046, zc_pp - 0.02),
          (-0.31, face_y - 0.032, 1.28), (-0.30, face_y - 0.028, 0.50),
          (-0.24, face_y + 0.010, 0.36)], 5),
    ]
    for pts, cmat in cable_routes:
        add_tube_along_points(bm, pts, radius=0.0065, segments=6, mat_idx=cmat)

    # --- G. Top 2U Cooling Fan Panel + 1U PDU Strip (Z = 1.78 to 2.02) ---
    zc_pdu = add_rack_unit(1.78, 0.044, body_mat=1, bezel_mat=1, ears=True, handles=False)
    add_box(bm, (-0.17, face_y - 0.016, zc_pdu), (0.028, 0.012, 0.022), mat_idx=10) # Red illuminated PDU switch
    for i in range(6):
        add_box(bm, (-0.09 + i * 0.048, face_y - 0.015, zc_pdu), (0.028, 0.008, 0.024), mat_idx=3)

    zc_fan = add_rack_unit(1.85, 0.132, body_mat=1, bezel_mat=3, ears=True, handles=False)
    for fx in (-0.14, 0.0, 0.14):
        add_cylinder(bm, (fx, face_y - 0.014, zc_fan), radius=0.048, depth=0.010, segments=14, axis="Y", mat_idx=1)
        add_cylinder(bm, (fx, face_y - 0.019, zc_fan), radius=0.016, depth=0.010, segments=10, axis="Y", mat_idx=4)
    # Top status header LED strip (subtle green/cyan/amber)
    add_led(-0.18, 2.035, 8, 0.012)
    add_led(-0.15, 2.035, 11, 0.012)
    add_led(-0.12, 2.035, 9, 0.012)
    # Top blanking panel (Z = 2.00..2.07)
    add_rack_unit(2.00, 0.070, body_mat=1, bezel_mat=0, ears=True, handles=False)

    # Clean up tiny floating/duplicate verts if any
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    body_ob = create_mesh_obj("ServerRack_Body", bm, mats)

    # ------------------------------------------------------------------
    # 6. FRONT SMOKED/DUSTY ACRYLIC GLASS WINDOW (SEPARATE OBJECT)
    # ------------------------------------------------------------------
    bm_glass = bmesh.new()
    m_glass = make_mat("M_ServerRack_AcrylicGlass", (0.14, 0.17, 0.18), metallic=0.05, roughness=0.22, alpha=0.28)
    # Inset cleanly inside the rubber gasket opening
    glass_w = inner_win_w - 2 * gasket_t + 0.004
    glass_h = win_h - 2 * gasket_t + 0.004
    add_box(bm_glass, (0.0, door_y, win_zc), (glass_w, 0.006, glass_h), mat_idx=0)
    glass_ob = create_mesh_obj("ServerRack_Glass", bm_glass, [m_glass])

    # Apply transforms, triangulate cleanly, and unwrap UVs
    bpy.context.view_layer.update()
    for ob in (body_ob, glass_ob):
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.quads_convert_to_tris()
        bpy.ops.uv.smart_project(island_margin=0.004)
        bpy.ops.object.mode_set(mode="OBJECT")

    # Compute stats
    body_tris = sum(len(p.vertices) - 2 for p in body_ob.data.polygons)
    glass_tris = sum(len(p.vertices) - 2 for p in glass_ob.data.polygons)
    out_blend = os.path.join(ART, "server_rack_base.blend")
    bpy.ops.wm.save_as_mainfile(filepath=out_blend)

    print("@@JSON@@" + json.dumps({
        "ok": True,
        "blend": out_blend,
        "body_tris": body_tris,
        "glass_tris": glass_tris,
        "total_tris": body_tris + glass_tris,
        "body_dim": [round(x, 3) for x in body_ob.dimensions],
        "glass_dim": [round(x, 3) for x in glass_ob.dimensions],
        "materials": len(mats) + 1,
    }))


if __name__ == "__main__":
    build_server_rack()
