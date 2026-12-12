import math
import os
import sys
import json
import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ART = os.path.join(ROOT, "artifacts", "floor_checkered")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in ("blender-texture-baking", "blender-pbr-materials", "blender-asset-qa"):
    p = os.path.join(ROOT, ".agent", "skills", sub, "scripts")
    if os.path.isdir(p) and p not in sys.path:
        sys.path.insert(0, p)

import qa_check


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    return scene


def create_plane(name, size=1.6, uv_repeat=1.0, location=(0.0, 0.0, 0.0)):
    mesh = bpy.data.meshes.new(name + "_Mesh")
    half = size * 0.5
    verts = [
        (-half, -half, 0.0),
        (half, -half, 0.0),
        (half, half, 0.0),
        (-half, half, 0.0),
    ]
    faces = [(0, 1, 2, 3)]
    mesh.from_pydata(verts, [], faces)
    uv_layer = mesh.uv_layers.new(name="UVMap")
    uvs = [(0.0, 0.0), (uv_repeat, 0.0), (uv_repeat, uv_repeat), (0.0, uv_repeat)]
    for loop_idx, uv in enumerate(uvs):
        uv_layer.data[loop_idx].uv = uv
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    ob.location = location
    bpy.context.scene.collection.objects.link(ob)
    return ob


def make_torus_4d_group(name="NG_Torus4D"):
    """Maps 2D UV (0..1) seamlessly onto a 4D torus (X, Y, Z, W) so 4D Noise/Voronoi tiles 100% seamlessly."""
    if name in bpy.data.node_groups:
        bpy.data.node_groups.remove(bpy.data.node_groups[name])
    ng = bpy.data.node_groups.new(name, "ShaderNodeTree")
    ng.interface.new_socket(name="UV", in_out="INPUT", socket_type="NodeSocketVector")
    ng.interface.new_socket(name="Radius", in_out="INPUT", socket_type="NodeSocketFloat").default_value = 1.0
    ng.interface.new_socket(name="XYZ", in_out="OUTPUT", socket_type="NodeSocketVector")
    ng.interface.new_socket(name="W", in_out="OUTPUT", socket_type="NodeSocketFloat")

    n_in = ng.nodes.new("NodeGroupInput")
    n_out = ng.nodes.new("NodeGroupOutput")
    sep = ng.nodes.new("ShaderNodeSeparateXYZ")
    ng.links.new(n_in.outputs["UV"], sep.inputs["Vector"])

    two_pi = 2.0 * math.pi

    def angle_node(src_sock):
        m = ng.nodes.new("ShaderNodeMath")
        m.operation = "MULTIPLY"
        m.inputs[1].default_value = two_pi
        ng.links.new(src_sock, m.inputs[0])
        return m.outputs[0]

    ang_u = angle_node(sep.outputs["X"])
    ang_v = angle_node(sep.outputs["Y"])

    def trig_scaled(ang_sock, op):
        t = ng.nodes.new("ShaderNodeMath")
        t.operation = op
        ng.links.new(ang_sock, t.inputs[0])
        s = ng.nodes.new("ShaderNodeMath")
        s.operation = "MULTIPLY"
        ng.links.new(t.outputs[0], s.inputs[0])
        ng.links.new(n_in.outputs["Radius"], s.inputs[1])
        return s.outputs[0]

    cx = trig_scaled(ang_u, "COSINE")
    sy = trig_scaled(ang_u, "SINE")
    cz = trig_scaled(ang_v, "COSINE")
    sw = trig_scaled(ang_v, "SINE")

    comb = ng.nodes.new("ShaderNodeCombineXYZ")
    ng.links.new(cx, comb.inputs["X"])
    ng.links.new(sy, comb.inputs["Y"])
    ng.links.new(cz, comb.inputs["Z"])

    ng.links.new(comb.outputs["Vector"], n_out.inputs["XYZ"])
    ng.links.new(sw, n_out.inputs["W"])
    return ng


def add_4d_noise(nt, torus_xyz, torus_w, scale=4.0, detail=8.0, roughness=0.58, distortion=0.0, w_offset=0.0):
    n = nt.nodes.new("ShaderNodeTexNoise")
    n.noise_dimensions = "4D"
    n.inputs["Scale"].default_value = scale
    n.inputs["Detail"].default_value = detail
    n.inputs["Roughness"].default_value = roughness
    n.inputs["Distortion"].default_value = distortion
    nt.links.new(torus_xyz, n.inputs["Vector"])
    if abs(w_offset) > 1e-6:
        add_w = nt.nodes.new("ShaderNodeMath")
        add_w.operation = "ADD"
        add_w.inputs[1].default_value = w_offset
        nt.links.new(torus_w, add_w.inputs[0])
        nt.links.new(add_w.outputs[0], n.inputs["W"])
    else:
        nt.links.new(torus_w, n.inputs["W"])
    return n


def add_math(nt, op, a=None, b=None, clamp=False):
    m = nt.nodes.new("ShaderNodeMath")
    m.operation = op
    m.use_clamp = clamp
    if isinstance(a, (int, float)):
        m.inputs[0].default_value = float(a)
    elif a is not None:
        nt.links.new(a, m.inputs[0])
    if isinstance(b, (int, float)):
        m.inputs[1].default_value = float(b)
    elif b is not None:
        nt.links.new(b, m.inputs[1])
    return m.outputs[0]


def add_map_range(nt, val, fmin, fmax, tmin, tmax, clamp=True, interp="LINEAR"):
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.clamp = clamp
    mr.interpolation_type = interp
    nt.links.new(val, mr.inputs["Value"])
    mr.inputs["From Min"].default_value = fmin
    mr.inputs["From Max"].default_value = fmax
    mr.inputs["To Min"].default_value = tmin
    mr.inputs["To Max"].default_value = tmax
    return mr.outputs["Result"]


def add_mix_color(nt, fac, col_a, col_b, blend_type="MIX", clamp=True):
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = blend_type
    mx.clamp_factor = clamp
    mx.clamp_result = clamp
    if isinstance(fac, (int, float)):
        mx.inputs["Factor"].default_value = float(fac)
    else:
        nt.links.new(fac, mx.inputs["Factor"])
    if isinstance(col_a, tuple):
        mx.inputs["A"].default_value = col_a
    else:
        nt.links.new(col_a, mx.inputs["A"])
    if isinstance(col_b, tuple):
        mx.inputs["B"].default_value = col_b
    else:
        nt.links.new(col_b, mx.inputs["B"])
    return mx.outputs["Result"]


def add_mix_float(nt, fac, a, b, clamp=True):
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "FLOAT"
    mx.clamp_factor = clamp
    mx.clamp_result = clamp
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


def build_checkered_marble_material(name="M_Floor_Checkered_Palace"):
    """
    4x4 seamless checkered palace marble (each tile = 40cm x 40cm, total patch = 1.6m x 1.6m).
    Style: Aged 1998 Indonesian Palace dark charcoal-nero & warm muted cream marble,
    semi-matte dusty finish, recessed gritty grout, micro-beveled tile edges, subtle per-tile
    lippage, organic domain-warped marble veining, micro-scratches, and occasional hairline cracks.
    """
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")

    # UV coordinates
    tc = nt.nodes.new("ShaderNodeTexCoord")
    uv = tc.outputs["UV"]

    # 4D Torus mapping for 100% seamless world-continuous noise (dust, scuffs, edge wobble)
    torus_ng = make_torus_4d_group()
    torus = nt.nodes.new("ShaderNodeGroup")
    torus.node_tree = torus_ng
    torus.inputs["Radius"].default_value = 1.0
    nt.links.new(uv, torus.inputs["UV"])
    t_xyz = torus.outputs["XYZ"]
    t_w = torus.outputs["W"]

    # Tile grid: 4 x 4 tiles (each tile = 0.40m in a 1.60m patch)
    sep_uv = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep_uv.inputs["Vector"])
    u4 = add_math(nt, "MULTIPLY", sep_uv.outputs["X"], 4.0)
    v4 = add_math(nt, "MULTIPLY", sep_uv.outputs["Y"], 4.0)

    # Tile integer IDs (0..3, 0..3) and local fractional UVs (0..1)
    id_x = add_math(nt, "FLOOR", u4)
    id_y = add_math(nt, "FLOOR", v4)
    fx = add_math(nt, "FRACT", u4)
    fy = add_math(nt, "FRACT", v4)

    # Checkerboard mask: (id_x + id_y) % 2 -> 0 = dark marble, 1 = cream marble
    id_sum = add_math(nt, "ADD", id_x, id_y)
    is_light = add_math(nt, "MODULO", id_sum, 2.0)

    # Per-tile deterministic random hashes using White Noise on (id_x, id_y, 0)
    tile_id_vec = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(id_x, tile_id_vec.inputs["X"])
    nt.links.new(id_y, tile_id_vec.inputs["Y"])
    tile_id_vec.inputs["Z"].default_value = 1.37

    wn = nt.nodes.new("ShaderNodeTexWhiteNoise")
    wn.noise_dimensions = "3D"
    nt.links.new(tile_id_vec.outputs["Vector"], wn.inputs["Vector"])
    sep_hash = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(wn.outputs["Color"], sep_hash.inputs["Color"])
    h_r = sep_hash.outputs["Red"]    # 0..1 per-tile tone & vein offset X
    h_g = sep_hash.outputs["Green"]  # 0..1 per-tile vein offset Y & lippage
    h_b = sep_hash.outputs["Blue"]   # 0..1 per-tile crack gate & rotation

    # --- Grout & Micro-bevel ---
    # Subtle organic stone-edge wobble (seamless 4D)
    edge_noise = add_4d_noise(nt, t_xyz, t_w, scale=18.0, detail=6.0, roughness=0.65, w_offset=2.1)
    wobble = add_map_range(nt, edge_noise.outputs["Fac"], 0.0, 1.0, -0.0014, 0.0014)

    dx_edge = add_math(nt, "MINIMUM", fx, add_math(nt, "SUBTRACT", 1.0, fx))
    dy_edge = add_math(nt, "MINIMUM", fy, add_math(nt, "SUBTRACT", 1.0, fy))
    d_edge_raw = add_math(nt, "MINIMUM", dx_edge, dy_edge)
    d_edge = add_math(nt, "ADD", d_edge_raw, wobble, clamp=True)

    # Grout width ~3.6mm out of 400mm => half-width ~0.0045; bevel spans 0.0045..0.015 (~4.2mm chamfer)
    tile_mask = add_map_range(nt, d_edge, 0.0042, 0.0068, 0.0, 1.0, clamp=True, interp="SMOOTHSTEP")
    bevel_h = add_map_range(nt, d_edge, 0.0042, 0.0165, 0.0, 1.0, clamp=True, interp="SMOOTHSTEP")
    # Edge grime halo near joints
    edge_grime = add_map_range(nt, d_edge, 0.005, 0.065, 1.0, 0.0, clamp=True, interp="SMOOTHSTEP")

    # --- Per-Tile Marble Veining (cut stone: each slab has its own shifted & rotated 3D coordinates) ---
    # Local coords centered at 0.5, rotated by per-tile angle, shifted by per-tile hash
    cx = add_math(nt, "SUBTRACT", fx, 0.5)
    cy = add_math(nt, "SUBTRACT", fy, 0.5)
    angle = add_math(nt, "MULTIPLY", h_b, 6.28318)
    ca = add_math(nt, "COSINE", angle)
    sa = add_math(nt, "SINE", angle)
    rx = add_math(nt, "SUBTRACT", add_math(nt, "MULTIPLY", cx, ca), add_math(nt, "MULTIPLY", cy, sa))
    ry = add_math(nt, "ADD", add_math(nt, "MULTIPLY", cx, sa), add_math(nt, "MULTIPLY", cy, ca))

    off_x = add_math(nt, "MULTIPLY", h_r, 17.3)
    off_y = add_math(nt, "MULTIPLY", h_g, 19.7)
    off_z = add_math(nt, "MULTIPLY", wn.outputs["Value"], 11.1)

    slab_coord = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(add_math(nt, "ADD", rx, off_x), slab_coord.inputs["X"])
    nt.links.new(add_math(nt, "ADD", ry, off_y), slab_coord.inputs["Y"])
    nt.links.new(off_z, slab_coord.inputs["Z"])

    # Domain warp for organic calcite/marble veins
    warp1 = nt.nodes.new("ShaderNodeTexNoise")
    warp1.noise_dimensions = "3D"
    warp1.inputs["Scale"].default_value = 2.6
    warp1.inputs["Detail"].default_value = 8.0
    warp1.inputs["Roughness"].default_value = 0.62
    nt.links.new(slab_coord.outputs["Vector"], warp1.inputs["Vector"])

    warp2 = nt.nodes.new("ShaderNodeTexNoise")
    warp2.noise_dimensions = "3D"
    warp2.inputs["Scale"].default_value = 6.5
    warp2.inputs["Detail"].default_value = 6.0
    warp2.inputs["Roughness"].default_value = 0.55
    nt.links.new(slab_coord.outputs["Vector"], warp2.inputs["Vector"])

    # Primary diagonal marble bands distorted by warp1 + warp2
    diag = add_math(nt, "ADD", add_math(nt, "MULTIPLY", rx, 2.2), add_math(nt, "MULTIPLY", ry, 1.4))
    phase1 = add_math(
        nt,
        "ADD",
        add_math(nt, "MULTIPLY", diag, 2.8),
        add_math(nt, "ADD", add_math(nt, "MULTIPLY", warp1.outputs["Fac"], 5.2), add_math(nt, "MULTIPLY", warp2.outputs["Fac"], 1.8)),
    )
    vein_sin = add_math(nt, "ABSOLUTE", add_math(nt, "SINE", phase1))
    vein_primary = add_math(nt, "POWER", add_math(nt, "SUBTRACT", 1.0, vein_sin, clamp=True), 7.5)

    # Secondary finer secondary spider veins
    phase2 = add_math(
        nt,
        "ADD",
        add_math(nt, "MULTIPLY", add_math(nt, "SUBTRACT", rx, ry), 4.5),
        add_math(nt, "MULTIPLY", warp2.outputs["Fac"], 6.0),
    )
    vein_sin2 = add_math(nt, "ABSOLUTE", add_math(nt, "SINE", phase2))
    vein_fine = add_math(nt, "POWER", add_math(nt, "SUBTRACT", 1.0, vein_sin2, clamp=True), 14.0)

    # Cloudy mineral mottling inside each slab
    mottle = nt.nodes.new("ShaderNodeTexNoise")
    mottle.noise_dimensions = "3D"
    mottle.inputs["Scale"].default_value = 3.8
    mottle.inputs["Detail"].default_value = 6.0
    mottle.inputs["Roughness"].default_value = 0.58
    nt.links.new(slab_coord.outputs["Vector"], mottle.inputs["Vector"])

    # --- Occasional Subtle Hairline Cracks (only ~20% of tiles: h_b > 0.80) ---
    crack_gate = add_map_range(nt, h_b, 0.78, 0.82, 0.0, 1.0, clamp=True)
    vor_crack = nt.nodes.new("ShaderNodeTexVoronoi")
    vor_crack.voronoi_dimensions = "3D"
    vor_crack.feature = "DISTANCE_TO_EDGE"
    vor_crack.inputs["Scale"].default_value = 2.4
    # Warp crack slightly with warp2
    crack_vec = nt.nodes.new("ShaderNodeVectorMath")
    crack_vec.operation = "ADD"
    nt.links.new(slab_coord.outputs["Vector"], crack_vec.inputs[0])
    crack_w_scale = nt.nodes.new("ShaderNodeVectorMath")
    crack_w_scale.operation = "SCALE"
    crack_w_scale.inputs["Scale"].default_value = 0.14
    nt.links.new(warp2.outputs["Color"], crack_w_scale.inputs[0])
    nt.links.new(crack_w_scale.outputs["Vector"], crack_vec.inputs[1])
    nt.links.new(crack_vec.outputs["Vector"], vor_crack.inputs["Vector"])

    crack_raw = add_map_range(nt, vor_crack.outputs["Distance"], 0.002, 0.011, 1.0, 0.0, clamp=True, interp="SMOOTHSTEP")
    # Fade cracks near tile center/edge smoothly and gate to rare tiles
    crack_mask = add_math(nt, "MULTIPLY", crack_raw, add_math(nt, "MULTIPLY", crack_gate, tile_mask))

    # --- Seamless World-Continuous Dust, Foot-Traffic & Micro-Scratches (4D Torus) ---
    dust_macro = add_4d_noise(nt, t_xyz, t_w, scale=1.6, detail=7.0, roughness=0.62, w_offset=5.3)
    dust_detail = add_4d_noise(nt, t_xyz, t_w, scale=6.2, detail=8.0, roughness=0.68, w_offset=9.7)
    dust_blend = add_mix_float(nt, 0.42, dust_macro.outputs["Fac"], dust_detail.outputs["Fac"])
    dust_mask = add_map_range(nt, dust_blend, 0.40, 0.78, 0.0, 0.62, clamp=True, interp="SMOOTHSTEP")

    # Fine micro-scratches & scuffs (high-frequency distorted 4D noise)
    scuff_n = add_4d_noise(nt, t_xyz, t_w, scale=14.0, detail=5.0, roughness=0.55, distortion=1.8, w_offset=13.4)
    scuff_mask = add_map_range(nt, scuff_n.outputs["Fac"], 0.62, 0.86, 0.0, 1.0, clamp=True, interp="SMOOTHSTEP")

    # Fine stone micro-grain / pores
    grain_n = add_4d_noise(nt, t_xyz, t_w, scale=42.0, detail=6.0, roughness=0.70, w_offset=17.9)

    # --- Albedo Synthesis (Physically Plausible Dielectric Linear Values) ---
    # Per-tile brightness jitter: 0.91 .. 1.09
    tile_var = add_map_range(nt, h_r, 0.0, 1.0, 0.91, 1.09)

    # DARK MARBLE (Aged Palace Nero / Charcoal): linear ~0.028 - 0.055 base, calcite cream-grey veins
    dark_base = add_mix_color(
        nt,
        mottle.outputs["Fac"],
        (0.024, 0.026, 0.030, 1.0),
        (0.048, 0.049, 0.052, 1.0),
    )
    dark_with_v1 = add_mix_color(nt, add_math(nt, "MULTIPLY", vein_primary, 0.48), dark_base, (0.20, 0.185, 0.165, 1.0))
    dark_marble = add_mix_color(nt, add_math(nt, "MULTIPLY", vein_fine, 0.35), dark_with_v1, (0.30, 0.27, 0.22, 1.0))

    # LIGHT MARBLE (Aged 1998 Palace Cream / Crema Marfil): linear ~0.32 - 0.45 base, warm taupe/grey veins
    light_base = add_mix_color(
        nt,
        mottle.outputs["Fac"],
        (0.32, 0.295, 0.245, 1.0),
        (0.45, 0.42, 0.36, 1.0),
    )
    light_with_v1 = add_mix_color(nt, add_math(nt, "MULTIPLY", vein_primary, 0.45), light_base, (0.17, 0.155, 0.135, 1.0))
    light_marble = add_mix_color(nt, add_math(nt, "MULTIPLY", vein_fine, 0.28), light_with_v1, (0.12, 0.11, 0.098, 1.0))

    # Combine checkerboard
    marble_raw = add_mix_color(nt, is_light, dark_marble, light_marble)
    # Apply subtle per-tile tonal variation
    marble_toned = add_mix_color(nt, 0.85, marble_raw, add_mix_color(nt, 1.0, marble_raw, (0.0, 0.0, 0.0, 1.0)), blend_type="MIX")
    # Multiply by tile_var cleanly via VectorMath/RGB multiply
    var_col = nt.nodes.new("ShaderNodeCombineColor")
    nt.links.new(tile_var, var_col.inputs["Red"])
    nt.links.new(tile_var, var_col.inputs["Green"])
    nt.links.new(tile_var, var_col.inputs["Blue"])
    marble_toned = add_mix_color(nt, 1.0, marble_raw, var_col.outputs["Color"], blend_type="MULTIPLY")

    # Apply subtle edge grime halo near grout
    grime_strength = add_math(nt, "MULTIPLY", edge_grime, add_map_range(nt, dust_detail.outputs["Fac"], 0.2, 0.8, 0.18, 0.48))
    marble_grimy = add_mix_color(nt, grime_strength, marble_toned, (0.075, 0.070, 0.062, 1.0))

    # Apply settled dust film
    marble_dusty = add_mix_color(nt, add_math(nt, "MULTIPLY", dust_mask, 0.38), marble_grimy, (0.16, 0.152, 0.138, 1.0))

    # Darken inside hairline cracks
    marble_cracked = add_mix_color(nt, add_math(nt, "MULTIPLY", crack_mask, 0.72), marble_dusty, (0.025, 0.023, 0.021, 1.0))

    # Grout color (dark dusty aged mortar with sandy grain)
    grout_col = add_mix_color(
        nt,
        grain_n.outputs["Fac"],
        (0.032, 0.030, 0.028, 1.0),
        (0.068, 0.064, 0.058, 1.0),
    )
    final_albedo = add_mix_color(nt, tile_mask, grout_col, marble_cracked)

    # --- Roughness Synthesis (Semi-matte dusty marble: ~0.26 clean spots -> ~0.58 dusty, grout ~0.90) ---
    # Light marble slightly softer sheen than dark marble, plus per-tile polish wear
    base_r = add_mix_float(nt, is_light, 0.27, 0.31)
    tile_r_jit = add_map_range(nt, h_g, 0.0, 1.0, -0.03, 0.04)
    r_marble = add_math(nt, "ADD", base_r, tile_r_jit)
    # Dust raises roughness noticeably
    r_marble = add_math(nt, "ADD", r_marble, add_math(nt, "MULTIPLY", dust_mask, 0.34))
    # Edge grime raises roughness
    r_marble = add_math(nt, "ADD", r_marble, add_math(nt, "MULTIPLY", grime_strength, 0.24))
    # Micro-scratches & scuffs add patchy matte trails
    r_marble = add_math(nt, "ADD", r_marble, add_math(nt, "MULTIPLY", scuff_mask, 0.14))
    # Veins slightly smoother/harder mineral
    r_marble = add_math(nt, "SUBTRACT", r_marble, add_math(nt, "MULTIPLY", vein_primary, 0.03))
    # Fine surface grain breakup
    r_marble = add_math(nt, "ADD", r_marble, add_map_range(nt, grain_n.outputs["Fac"], 0.0, 1.0, -0.025, 0.025))
    # Cracks are rough
    r_marble = add_mix_float(nt, crack_mask, r_marble, 0.85)
    # Clamp marble roughness to realistic semi-matte range
    r_marble = add_map_range(nt, r_marble, 0.22, 0.85, 0.22, 0.85, clamp=True)

    grout_r = add_map_range(nt, grain_n.outputs["Fac"], 0.0, 1.0, 0.86, 0.95, clamp=True)
    final_rough = add_mix_float(nt, tile_mask, grout_r, r_marble)

    # --- Height & Normal Synthesis ---
    # Subtle per-tile height offset (lippage) + micro tilt
    lippage = add_map_range(nt, h_g, 0.0, 1.0, -0.04, 0.04)
    tilt_x = add_math(nt, "MULTIPLY", cx, add_map_range(nt, h_r, 0.0, 1.0, -0.03, 0.03))
    tilt_y = add_math(nt, "MULTIPLY", cy, add_map_range(nt, h_b, 0.0, 1.0, -0.03, 0.03))
    tile_plane_h = add_math(nt, "ADD", 0.85, add_math(nt, "ADD", lippage, add_math(nt, "ADD", tilt_x, tilt_y)))

    # Stone micro-relief: veins + tiny pores + hairline cracks
    stone_micro = add_math(
        nt,
        "ADD",
        add_map_range(nt, grain_n.outputs["Fac"], 0.0, 1.0, -0.015, 0.015),
        add_math(nt, "MULTIPLY", vein_primary, -0.025),
    )
    stone_h = add_math(nt, "SUBTRACT", add_math(nt, "ADD", tile_plane_h, stone_micro), add_math(nt, "MULTIPLY", crack_mask, 0.24))

    # Grout recessed base with sandy roughness
    grout_h = add_map_range(nt, grain_n.outputs["Fac"], 0.0, 1.0, 0.05, 0.22)
    final_height = add_mix_float(nt, bevel_h, grout_h, stone_h)

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.85
    bump.inputs["Distance"].default_value = 0.0045  # 4.5 mm real-world max relief depth
    nt.links.new(final_height, bump.inputs["Height"])

    # --- Ambient Occlusion (Procedural crevice AO for grout, bevel trough & hairline cracks) ---
    ao_grout = add_map_range(nt, d_edge, 0.003, 0.022, 0.42, 1.0, clamp=True, interp="SMOOTHSTEP")
    ao_crack = add_math(nt, "SUBTRACT", 1.0, add_math(nt, "MULTIPLY", crack_mask, 0.55), clamp=True)
    ao_grain = add_map_range(nt, grain_n.outputs["Fac"], 0.0, 1.0, 0.88, 1.0, clamp=True)
    final_ao = add_math(nt, "MULTIPLY", ao_grout, add_math(nt, "MULTIPLY", ao_crack, add_mix_float(nt, tile_mask, ao_grain, 1.0)))

    # Wire Principled BSDF
    nt.links.new(final_albedo, bsdf.inputs["Base Color"])
    bsdf.inputs["Metallic"].default_value = 0.0
    nt.links.new(final_rough, bsdf.inputs["Roughness"])
    bsdf.inputs["IOR"].default_value = 1.52  # Polished marble/calcite IOR ~1.52
    bsdf.inputs["Specular IOR Level"].default_value = 0.5
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    # Store AO output socket on a named Reroute so the baker can read it cleanly
    ao_rr = nt.nodes.new("NodeReroute")
    ao_rr.name = "AO_OUT"
    ao_rr.label = "AO_OUT"
    nt.links.new(final_ao, ao_rr.inputs[0])

    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def bake_pass(ob, mat, img_name, filepath, res, pass_type, colorspace, samples=16, emit_source=None):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.render.bake.margin = 0  # Exact 0..1 seamless plane: 0 margin avoids edge smearing
    scene.render.bake.use_clear = True

    img = bpy.data.images.new(img_name, width=res, height=res, alpha=False, float_buffer=(colorspace == "Non-Color"))
    img.colorspace_settings.name = colorspace
    img.filepath_raw = filepath
    img.file_format = "PNG"

    nt = mat.node_tree
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    tex_node = nt.nodes.new("ShaderNodeTexImage")
    tex_node.image = img
    for n in nt.nodes:
        n.select = False
    tex_node.select = True
    nt.nodes.active = tex_node

    orig_links = [(l.from_socket, l.to_socket) for l in out.inputs["Surface"].links]
    temp_emit = None
    try:
        if emit_source is not None:
            temp_emit = nt.nodes.new("ShaderNodeEmission")
            nt.links.new(emit_source, temp_emit.inputs["Color"])
            for l in list(out.inputs["Surface"].links):
                nt.links.remove(l)
            nt.links.new(temp_emit.outputs["Emission"], out.inputs["Surface"])
            bake_type = "EMIT"
        else:
            bake_type = pass_type

        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob

        if bake_type == "NORMAL":
            scene.render.bake.normal_space = "TANGENT"
            scene.render.bake.normal_r = "POS_X"
            scene.render.bake.normal_g = "POS_Y"  # OpenGL +Y for Godot
            scene.render.bake.normal_b = "POS_Z"
        bpy.ops.object.bake(type=bake_type)
        # Save with Standard view transform so raw colors/data are never tonemapped
        prev_vt = scene.view_settings.view_transform
        prev_look = scene.view_settings.look
        scene.view_settings.view_transform = "Standard"
        scene.view_settings.look = "None"
        img.save()
        scene.view_settings.view_transform = prev_vt
        scene.view_settings.look = prev_look
    finally:
        if temp_emit is not None:
            for l in list(out.inputs["Surface"].links):
                nt.links.remove(l)
            for fs, ts in orig_links:
                nt.links.new(fs, ts)
            nt.nodes.remove(temp_emit)
        nt.nodes.remove(tex_node)

    return filepath


def build_baked_material(name, bc_path, n_path, r_path, ao_path):
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    def load_tex(path, cs):
        im = bpy.data.images.load(path, check_existing=True)
        im.colorspace_settings.name = cs
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = im
        return t

    t_bc = load_tex(bc_path, "sRGB")
    t_n = load_tex(n_path, "Non-Color")
    t_r = load_tex(r_path, "Non-Color")
    t_ao = load_tex(ao_path, "Non-Color")

    # Multiply subtle AO into Base Color for lookdev preview (raw BC stays clean in file)
    mx = add_mix_color(nt, 0.35, t_bc.outputs["Color"], t_ao.outputs["Color"], blend_type="MULTIPLY")
    nt.links.new(mx, bsdf.inputs["Base Color"])
    nt.links.new(t_r.outputs["Color"], bsdf.inputs["Roughness"])
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["IOR"].default_value = 1.52

    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.space = "TANGENT"
    nm.inputs["Strength"].default_value = 1.0
    nt.links.new(t_n.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def render_preview_shots(preview_ob, out_dir):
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

    # Subtle dark horror world ambient
    world = bpy.data.worlds.new("W_Preview")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.04, 0.045, 0.055, 1.0)
    bg.inputs["Strength"].default_value = 0.35

    # Flashlight-like key spot at grazing angle to prove specular/roughness/normal response
    spot_data = bpy.data.lights.new("L_Flashlight", type="SPOT")
    spot_data.energy = 280.0
    spot_data.color = (1.0, 0.94, 0.84)
    spot_data.spot_size = math.radians(52.0)
    spot_data.spot_blend = 0.45
    spot_data.shadow_soft_size = 0.08
    spot = bpy.data.objects.new("L_Flashlight", spot_data)
    spot.location = (-1.6, -1.8, 1.35)
    direction = Vector((0.35, 0.35, 0.0)) - spot.location
    spot.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(spot)

    # Cool palace hall fill light
    fill_data = bpy.data.lights.new("L_HallFill", type="AREA")
    fill_data.energy = 65.0
    fill_data.color = (0.72, 0.80, 0.95)
    fill_data.size = 2.5
    fill = bpy.data.objects.new("L_HallFill", fill_data)
    fill.location = (1.8, 1.4, 2.6)
    fdir = Vector((0.0, 0.0, 0.0)) - fill.location
    fill.rotation_euler = fdir.to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(fill)

    cam_data = bpy.data.cameras.new("Cam_Preview")
    cam_data.lens = 35.0
    cam = bpy.data.objects.new("Cam_Preview", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    shots = [
        ("preview_raking.png", (-1.55, -1.65, 0.95), (0.15, 0.15, 0.0), 35.0),
        ("preview_top_tiled.png", (0.0, 0.0, 3.8), (0.0, 0.0, 0.0), 38.0),
        ("preview_closeup.png", (-0.55, -0.60, 0.42), (0.05, 0.05, 0.0), 50.0),
    ]
    out_paths = []
    for fname, loc, target, lens in shots:
        cam.location = Vector(loc)
        cam_data.lens = lens
        cdir = Vector(target) - cam.location
        cam.rotation_euler = cdir.to_track_quat("-Z", "Y").to_euler()
        path = os.path.join(out_dir, fname)
        scene.render.filepath = path
        bpy.ops.render.render(write_still=True)
        out_paths.append(path)
    return out_paths


def main():
    clear_scene()

    # 1. Build 1.6m x 1.6m (4x4 tiles @ 40cm) bake plane
    patch = create_plane("SM_FloorCheckered_Patch", size=1.6, uv_repeat=1.0)
    mat_proc = build_checkered_marble_material("M_Floor_Checkered_Palace")
    patch.data.materials.append(mat_proc)

    # Save procedural .blend
    proc_blend = os.path.join(ART, "floor_checkered_procedural.blend")
    bpy.ops.wm.save_as_mainfile(filepath=proc_blend)

    # 2. Bake seamless 2048x2048 PBR maps
    res = 2048
    nt = mat_proc.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    ao_rr = nt.nodes["AO_OUT"]

    bc_path = os.path.join(TEX, "T_FloorCheckered_BC.png")
    r_path = os.path.join(TEX, "T_FloorCheckered_R.png")
    n_path = os.path.join(TEX, "T_FloorCheckered_N.png")
    ao_path = os.path.join(TEX, "T_FloorCheckered_AO.png")

    bake_pass(patch, mat_proc, "T_FloorCheckered_BC", bc_path, res, "EMIT", "sRGB", samples=8, emit_source=bsdf.inputs["Base Color"].links[0].from_socket)
    bake_pass(patch, mat_proc, "T_FloorCheckered_R", r_path, res, "EMIT", "Non-Color", samples=8, emit_source=bsdf.inputs["Roughness"].links[0].from_socket)
    bake_pass(patch, mat_proc, "T_FloorCheckered_AO", ao_path, res, "EMIT", "Non-Color", samples=8, emit_source=ao_rr.outputs[0])
    bake_pass(patch, mat_proc, "T_FloorCheckered_N", n_path, res, "NORMAL", "Non-Color", samples=16, emit_source=None)

    # 3. Build baked material + 2x2 tiled preview mesh (3.2m x 3.2m) to verify zero seams
    mat_baked = build_baked_material("M_Floor_Checkered_Baked", bc_path, n_path, r_path, ao_path)
    patch.data.materials[0] = mat_baked
    patch.hide_render = True
    patch.hide_viewport = True

    tiled = create_plane("SM_FloorCheckered_Tiled2x2", size=3.2, uv_repeat=2.0)
    tiled.data.materials.append(mat_baked)

    # Run QA check on the bake patch
    patch.hide_viewport = False
    qa = qa_check.run(objects=[patch.name], profile="game")
    with open(os.path.join(ART, "qa.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)
    patch.hide_viewport = True

    baked_blend = os.path.join(ART, "floor_checkered.blend")
    bpy.ops.wm.save_as_mainfile(filepath=baked_blend)

    # 4. Render QA preview shots (raking flashlight, top 2x2 seamless check, close-up bevel/veins)
    shots = render_preview_shots(tiled, ART)

    report = {
        "ok": True,
        "patch_dimensions_m": list(patch.dimensions),
        "tile_size_cm": 40.0,
        "tiles_per_patch": "4x4",
        "textures": {
            "basecolor": bc_path,
            "normal": n_path,
            "roughness": r_path,
            "ao": ao_path,
        },
        "previews": shots,
        "qa_pass": qa.get("pass"),
        "qa_errors": qa.get("errors"),
        "qa_warnings": qa.get("warnings"),
        "blend": baked_blend,
    }
    print("@@JSON@@" + json.dumps(report), flush=True)


if __name__ == "__main__":
    main()
