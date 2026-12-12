import math
import os
import sys
import json
import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ART = os.path.join(ROOT, "artifacts", "wall_architectural")
TEX = os.path.join(ART, "textures_1024")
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


def create_plane(name, size=3.8, uv_repeat=1.0, location=(0.0, 0.0, 0.0)):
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
    """Maps 2D UV (0..1) seamlessly onto a 4D torus (X, Y, Z, W) with integer U/V harmonic multipliers."""
    if name in bpy.data.node_groups:
        bpy.data.node_groups.remove(bpy.data.node_groups[name])
    ng = bpy.data.node_groups.new(name, "ShaderNodeTree")
    ng.interface.new_socket(name="UV", in_out="INPUT", socket_type="NodeSocketVector")
    ng.interface.new_socket(name="RadiusU", in_out="INPUT", socket_type="NodeSocketFloat").default_value = 1.0
    ng.interface.new_socket(name="RadiusV", in_out="INPUT", socket_type="NodeSocketFloat").default_value = 1.0
    ng.interface.new_socket(name="FreqU", in_out="INPUT", socket_type="NodeSocketFloat").default_value = 1.0
    ng.interface.new_socket(name="FreqV", in_out="INPUT", socket_type="NodeSocketFloat").default_value = 1.0
    ng.interface.new_socket(name="XYZ", in_out="OUTPUT", socket_type="NodeSocketVector")
    ng.interface.new_socket(name="W", in_out="OUTPUT", socket_type="NodeSocketFloat")

    n_in = ng.nodes.new("NodeGroupInput")
    n_out = ng.nodes.new("NodeGroupOutput")
    sep = ng.nodes.new("ShaderNodeSeparateXYZ")
    ng.links.new(n_in.outputs["UV"], sep.inputs["Vector"])

    two_pi = 2.0 * math.pi

    def angle_node(src_sock, freq_sock):
        m1 = ng.nodes.new("ShaderNodeMath")
        m1.operation = "MULTIPLY"
        ng.links.new(src_sock, m1.inputs[0])
        ng.links.new(freq_sock, m1.inputs[1])
        m2 = ng.nodes.new("ShaderNodeMath")
        m2.operation = "MULTIPLY"
        m2.inputs[1].default_value = two_pi
        ng.links.new(m1.outputs[0], m2.inputs[0])
        return m2.outputs[0]

    ang_u = angle_node(sep.outputs["X"], n_in.outputs["FreqU"])
    ang_v = angle_node(sep.outputs["Y"], n_in.outputs["FreqV"])

    def trig_scaled(ang_sock, rad_sock, op):
        t = ng.nodes.new("ShaderNodeMath")
        t.operation = op
        ng.links.new(ang_sock, t.inputs[0])
        s = ng.nodes.new("ShaderNodeMath")
        s.operation = "MULTIPLY"
        ng.links.new(t.outputs[0], s.inputs[0])
        ng.links.new(rad_sock, s.inputs[1])
        return s.outputs[0]

    cx = trig_scaled(ang_u, n_in.outputs["RadiusU"], "COSINE")
    sy = trig_scaled(ang_u, n_in.outputs["RadiusU"], "SINE")
    cz = trig_scaled(ang_v, n_in.outputs["RadiusV"], "COSINE")
    sw = trig_scaled(ang_v, n_in.outputs["RadiusV"], "SINE")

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


def add_4d_voronoi(nt, torus_xyz, torus_w, scale=4.0, feature="DISTANCE_TO_EDGE", randomness=1.0, w_offset=0.0):
    v = nt.nodes.new("ShaderNodeTexVoronoi")
    v.voronoi_dimensions = "4D"
    v.feature = feature
    v.inputs["Scale"].default_value = scale
    v.inputs["Randomness"].default_value = randomness
    nt.links.new(torus_xyz, v.inputs["Vector"])
    if abs(w_offset) > 1e-6:
        add_w = nt.nodes.new("ShaderNodeMath")
        add_w.operation = "ADD"
        add_w.inputs[1].default_value = w_offset
        nt.links.new(torus_w, add_w.inputs[0])
        nt.links.new(add_w.outputs[0], v.inputs["W"])
    else:
        nt.links.new(torus_w, v.inputs["W"])
    return v


def add_math(nt, op, a, b=None, clamp=False):
    m = nt.nodes.new("ShaderNodeMath")
    m.operation = op
    m.use_clamp = clamp
    if hasattr(a, "node"):
        nt.links.new(a, m.inputs[0])
    else:
        m.inputs[0].default_value = a
    if b is not None:
        if hasattr(b, "node"):
            nt.links.new(b, m.inputs[1])
        else:
            m.inputs[1].default_value = b
    return m.outputs[0]


def add_map_range(nt, val, fmin, fmax, tmin=0.0, tmax=1.0, clamp=True, interp="LINEAR"):
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.clamp = clamp
    mr.interpolation_type = interp
    if hasattr(val, "node"):
        nt.links.new(val, mr.inputs["Value"])
    else:
        mr.inputs["Value"].default_value = val
    mr.inputs["From Min"].default_value = fmin
    mr.inputs["From Max"].default_value = fmax
    mr.inputs["To Min"].default_value = tmin
    mr.inputs["To Max"].default_value = tmax
    return mr.outputs["Result"]


def add_mix_color(nt, fac, col_a, col_b, blend_type="MIX", clamp_factor=True):
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = blend_type
    mx.clamp_factor = clamp_factor
    if hasattr(fac, "node"):
        nt.links.new(fac, mx.inputs["Factor"])
    else:
        mx.inputs["Factor"].default_value = fac
    if hasattr(col_a, "node"):
        nt.links.new(col_a, mx.inputs["A"])
    else:
        mx.inputs["A"].default_value = col_a
    if hasattr(col_b, "node"):
        nt.links.new(col_b, mx.inputs["B"])
    else:
        mx.inputs["B"].default_value = col_b
    return mx.outputs["Result"]


def add_mix_float(nt, fac, a, b, clamp_factor=True):
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "FLOAT"
    mx.clamp_factor = clamp_factor
    if hasattr(fac, "node"):
        nt.links.new(fac, mx.inputs["Factor"])
    else:
        mx.inputs["Factor"].default_value = fac
    if hasattr(a, "node"):
        nt.links.new(a, mx.inputs["A"])
    else:
        mx.inputs["A"].default_value = a
    if hasattr(b, "node"):
        nt.links.new(b, mx.inputs["B"])
    else:
        mx.inputs["B"].default_value = b
    return mx.outputs["Result"]


def build_architectural_wall_material(name="M_Wall_AgedPlaster_Proc"):
    """
    100% seamless procedural aged architectural plaster & painted concrete wall
    for 1998 Gedung Sidang Paripurna horror environment.
    Calibrated neutral-warm off-white albedo (linear ~0.46-0.58 / sRGB ~0.70-0.78)
    so wall_architectural.gdshader's wall_tint * tex_c * 1.45 produces rich, realistic walls
    and dark mahogany wainscoting without washing out or crushing to black.
    """
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    torus_ng = make_torus_4d_group("NG_Torus4D")

    tc = nt.nodes.new("ShaderNodeTexCoord")

    # Isotropic 4D torus for general plaster / cracks / grain
    t_iso = nt.nodes.new("ShaderNodeGroup")
    t_iso.node_tree = torus_ng
    t_iso.inputs["RadiusU"].default_value = 1.0
    t_iso.inputs["RadiusV"].default_value = 1.0
    t_iso.inputs["FreqU"].default_value = 1.0
    t_iso.inputs["FreqV"].default_value = 1.0
    nt.links.new(tc.outputs["UV"], t_iso.inputs["UV"])

    # Anisotropic vertical-streak 4D torus (FreqU=3, FreqV=1 -> seamless vertical seepage streaks!)
    t_streak = nt.nodes.new("ShaderNodeGroup")
    t_streak.node_tree = torus_ng
    t_streak.inputs["RadiusU"].default_value = 1.6
    t_streak.inputs["RadiusV"].default_value = 0.45
    t_streak.inputs["FreqU"].default_value = 3.0
    t_streak.inputs["FreqV"].default_value = 1.0
    nt.links.new(tc.outputs["UV"], t_streak.inputs["UV"])

    xyz = t_iso.outputs["XYZ"]
    w = t_iso.outputs["W"]

    # -------------------------------------------------------------------------
    # 1. MULTI-SCALE PLASTER UNDULATION & TROWEL BASE
    # -------------------------------------------------------------------------
    # Broad skim-coat tonal wave (large plaster cloudiness)
    n_broad = add_4d_noise(nt, xyz, w, scale=1.35, detail=5.0, roughness=0.55, w_offset=0.7)
    broad_f = add_map_range(nt, n_broad.outputs["Fac"], 0.28, 0.72, 0.0, 1.0, interp="SMOOTHSTEP")

    # Mid-frequency trowel & roller mottling
    n_trowel = add_4d_noise(nt, xyz, w, scale=4.2, detail=9.0, roughness=0.62, distortion=0.22, w_offset=3.1)
    trowel_f = add_map_range(nt, n_trowel.outputs["Fac"], 0.25, 0.75, 0.0, 1.0, interp="SMOOTHSTEP")

    # Fine plaster sand / latex paint roller orange-peel grain
    n_grain = add_4d_noise(nt, xyz, w, scale=28.0, detail=10.0, roughness=0.68, w_offset=7.4)
    n_micro = add_4d_noise(nt, xyz, w, scale=75.0, detail=6.0, roughness=0.60, w_offset=11.9)

    # -------------------------------------------------------------------------
    # 2. HUMIDITY DAMPNESS & VERTICAL SEEPAGE STREAKS
    # -------------------------------------------------------------------------
    n_damp = add_4d_noise(nt, xyz, w, scale=1.8, detail=7.0, roughness=0.65, distortion=0.35, w_offset=19.2)
    damp_mask = add_map_range(nt, n_damp.outputs["Fac"], 0.50, 0.74, 0.0, 1.0, interp="SMOOTHSTEP")

    n_streak = add_4d_noise(
        nt,
        t_streak.outputs["XYZ"],
        t_streak.outputs["W"],
        scale=2.6,
        detail=8.0,
        roughness=0.62,
        distortion=0.18,
        w_offset=5.5,
    )
    streak_raw = add_map_range(nt, n_streak.outputs["Fac"], 0.54, 0.78, 0.0, 1.0, interp="SMOOTHSTEP")
    streak_mask = add_math(nt, "MULTIPLY", streak_raw, damp_mask, clamp=True)

    # -------------------------------------------------------------------------
    # 3. SKIM-COAT REPAIR PATCHES (subtle matte plaster repairs)
    # -------------------------------------------------------------------------
    n_patch = add_4d_noise(nt, xyz, w, scale=2.1, detail=4.0, roughness=0.48, distortion=0.45, w_offset=27.8)
    patch_mask = add_map_range(nt, n_patch.outputs["Fac"], 0.64, 0.69, 0.0, 1.0, interp="SMOOTHSTEP")
    # Rim around patch where paint slightly overlaps/ridges
    patch_rim_a = add_map_range(nt, n_patch.outputs["Fac"], 0.62, 0.665, 0.0, 1.0, interp="SMOOTHSTEP")
    patch_rim_b = add_map_range(nt, n_patch.outputs["Fac"], 0.665, 0.71, 1.0, 0.0, interp="SMOOTHSTEP")
    patch_rim = add_math(nt, "MULTIPLY", patch_rim_a, patch_rim_b, clamp=True)

    # -------------------------------------------------------------------------
    # 4. ORGANIC HAIRLINE PLASTER CRACKS (localized, never a uniform grid)
    # -------------------------------------------------------------------------
    # Warp torus coordinates slightly with 4D noise for natural jagged crack paths
    n_warp = add_4d_noise(nt, xyz, w, scale=4.8, detail=7.0, roughness=0.65, w_offset=41.0)
    vec_warp = nt.nodes.new("ShaderNodeVectorMath")
    vec_warp.operation = "SCALE"
    vec_warp.inputs["Scale"].default_value = 0.16
    nt.links.new(n_warp.outputs["Color"], vec_warp.inputs[0])

    vec_add = nt.nodes.new("ShaderNodeVectorMath")
    vec_add.operation = "ADD"
    nt.links.new(xyz, vec_add.inputs[0])
    nt.links.new(vec_warp.outputs["Vector"], vec_add.inputs[1])

    v_crack = add_4d_voronoi(nt, vec_add.outputs["Vector"], w, scale=2.4, feature="DISTANCE_TO_EDGE", randomness=0.95, w_offset=13.3)
    crack_line = add_map_range(nt, v_crack.outputs["Distance"], 0.0, 0.018, 1.0, 0.0, interp="SMOOTHSTEP")

    # Mask cracks so they only appear in ~22% of the wall (organic stress clusters)
    n_crack_region = add_4d_noise(nt, xyz, w, scale=1.45, detail=4.0, roughness=0.5, w_offset=53.6)
    crack_region = add_map_range(nt, n_crack_region.outputs["Fac"], 0.56, 0.70, 0.0, 1.0, interp="SMOOTHSTEP")
    crack_mask = add_math(nt, "MULTIPLY", crack_line, crack_region, clamp=True)

    # Secondary micro-crazing inside damp patches
    v_micro_crack = add_4d_voronoi(nt, vec_add.outputs["Vector"], w, scale=6.5, feature="DISTANCE_TO_EDGE", randomness=1.0, w_offset=61.2)
    micro_crack_line = add_map_range(nt, v_micro_crack.outputs["Distance"], 0.0, 0.012, 1.0, 0.0, interp="SMOOTHSTEP")
    micro_crack_mask = add_math(nt, "MULTIPLY", micro_crack_line, add_math(nt, "MULTIPLY", damp_mask, 0.45), clamp=True)

    all_cracks = add_math(nt, "MAXIMUM", crack_mask, micro_crack_mask, clamp=True)

    # -------------------------------------------------------------------------
    # 5. FINE PINHOLES / PLASTER PITTING (subtle air bubbles in old cement)
    # -------------------------------------------------------------------------
    v_pits = add_4d_voronoi(nt, xyz, w, scale=26.0, feature="F1", randomness=1.0, w_offset=73.4)
    pits_raw = add_map_range(nt, v_pits.outputs["Distance"], 0.0, 0.14, 1.0, 0.0, interp="SMOOTHSTEP")
    n_pit_mask = add_4d_noise(nt, xyz, w, scale=3.5, detail=4.0, roughness=0.5, w_offset=81.1)
    pit_region = add_map_range(nt, n_pit_mask.outputs["Fac"], 0.55, 0.72, 0.0, 1.0, interp="SMOOTHSTEP")
    pits_mask = add_math(nt, "MULTIPLY", pits_raw, pit_region, clamp=True)

    # -------------------------------------------------------------------------
    # 6. BASE COLOR (ALBEDO — linear values calibrated for wall_architectural.gdshader)
    # -------------------------------------------------------------------------
    # Clean aged plaster range: linear ~0.46 to 0.58 (sRGB ~0.71 to 0.78)
    col_plaster_a = (0.55, 0.53, 0.49, 1.0)  # warm off-white plaster
    col_plaster_b = (0.45, 0.43, 0.39, 1.0)  # slightly weathered cool-warm stone
    col_trowel    = (0.49, 0.47, 0.43, 1.0)  # mid trowel tone
    col_damp      = (0.37, 0.35, 0.30, 1.0)  # humid ochre-taupe stain
    col_streak    = (0.31, 0.29, 0.25, 1.0)  # water seepage streak
    col_patch     = (0.58, 0.57, 0.54, 1.0)  # slightly chalkier skim-coat repair
    col_crack     = (0.19, 0.18, 0.16, 1.0)  # dark hairline crack interior

    c = add_mix_color(nt, broad_f, col_plaster_a, col_plaster_b)
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", trowel_f, 0.55), c, col_trowel)
    # Subtle grain tonal breakup
    grain_tint = add_map_range(nt, n_grain.outputs["Fac"], 0.25, 0.75, 0.94, 1.04)
    c = add_mix_color(nt, 0.35, c, (0.48, 0.46, 0.43, 1.0))
    # Multiply subtle grain luminance variation
    grain_rgb = nt.nodes.new("ShaderNodeCombineColor")
    nt.links.new(grain_tint, grain_rgb.inputs["Red"])
    nt.links.new(grain_tint, grain_rgb.inputs["Green"])
    nt.links.new(grain_tint, grain_rgb.inputs["Blue"])
    c = add_mix_color(nt, 1.0, c, grain_rgb.outputs["Color"], blend_type="MULTIPLY")

    # Layer dampness, seepage streaks, skim patches, pits, and hairline cracks
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", damp_mask, 0.55), c, col_damp)
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", streak_mask, 0.65), c, col_streak)
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", patch_mask, 0.45), c, col_patch)
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", pits_mask, 0.45), c, col_crack)
    c = add_mix_color(nt, add_math(nt, "MULTIPLY", all_cracks, 0.80), c, col_crack)

    nt.links.new(c, bsdf.inputs["Base Color"])

    # -------------------------------------------------------------------------
    # 7. ROUGHNESS (wide realistic breakup 0.48..0.94 for flashlight grazing!)
    # -------------------------------------------------------------------------
    # Base aged satin-matte latex paint over plaster: 0.54..0.78
    r = add_map_range(nt, n_broad.outputs["Fac"], 0.25, 0.75, 0.54, 0.78, interp="SMOOTHSTEP")
    # Trowel / hand-rubbed sheen breakup
    r_trowel = add_map_range(nt, n_trowel.outputs["Fac"], 0.20, 0.80, -0.09, 0.09)
    r = add_math(nt, "ADD", r, r_trowel, clamp=True)
    # Fine paint-roller micro-roughness breakup
    r_grain = add_map_range(nt, n_grain.outputs["Fac"], 0.25, 0.75, -0.04, 0.05)
    r = add_math(nt, "ADD", r, r_grain, clamp=True)
    # Damp seepage slightly smoother/clammy (0.48)
    r = add_mix_float(nt, add_math(nt, "MULTIPLY", streak_mask, 0.60), r, 0.48)
    # Chalky skim-coat repair patch is noticeably more matte (0.88)
    r = add_mix_float(nt, add_math(nt, "MULTIPLY", patch_mask, 0.75), r, 0.88)
    # Pits & hairline cracks are fully rough matte (0.94)
    r = add_mix_float(nt, pits_mask, r, 0.92)
    r = add_mix_float(nt, all_cracks, r, 0.95)
    # Final clamp into physically plausible dielectric plaster range
    r = add_map_range(nt, r, 0.0, 1.0, 0.46, 0.95, clamp=True)

    nt.links.new(r, bsdf.inputs["Roughness"])
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["IOR"].default_value = 1.5

    # -------------------------------------------------------------------------
    # 8. HEIGHT / BUMP STACK -> OPENGL NORMAL MAP
    # -------------------------------------------------------------------------
    # Layer 1: Broad plaster wall undulation (gentle architectural skim wave)
    h_broad = add_math(nt, "MULTIPLY", broad_f, 0.30)
    # Layer 2: Trowel & roller mid-scale relief
    h_trowel = add_math(nt, "MULTIPLY", trowel_f, 0.26)
    # Layer 3: Fine latex paint / sand-plaster stipple
    h_grain = add_math(nt, "MULTIPLY", n_grain.outputs["Fac"], 0.14)
    h_micro = add_math(nt, "MULTIPLY", n_micro.outputs["Fac"], 0.07)
    # Layer 4: Subtle raised skim-coat patch & paint-overlap rim
    h_patch = add_math(nt, "ADD", add_math(nt, "MULTIPLY", patch_mask, 0.06), add_math(nt, "MULTIPLY", patch_rim, 0.12))

    h_pos = add_math(nt, "ADD", h_broad, h_trowel)
    h_pos = add_math(nt, "ADD", h_pos, h_grain)
    h_pos = add_math(nt, "ADD", h_pos, h_micro)
    h_pos = add_math(nt, "ADD", h_pos, h_patch)

    # Subtract indented hairline cracks & plaster pinholes
    h_neg = add_math(nt, "ADD", add_math(nt, "MULTIPLY", all_cracks, 0.42), add_math(nt, "MULTIPLY", pits_mask, 0.18))
    h_total = add_math(nt, "SUBTRACT", h_pos, h_neg)

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.65
    bump.inputs["Distance"].default_value = 0.012  # 1.2 cm max physical relief across 3.8m patch
    nt.links.new(h_total, bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def bake_pass(ob, mat, img_name, filepath, res, pass_type, colorspace, samples=16, emit_source=None):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.cycles.use_adaptive_sampling = False
    scene.render.bake.margin = 16
    scene.render.bake.margin_type = "EXTEND"
    scene.render.bake.use_clear = True

    if img_name in bpy.data.images:
        bpy.data.images.remove(bpy.data.images[img_name])
    img = bpy.data.images.new(img_name, width=res, height=res, alpha=False, float_buffer=False)
    img.colorspace_settings.name = colorspace
    img.filepath_raw = filepath
    img.file_format = "PNG"

    nt = mat.node_tree
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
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


def build_baked_material(name, bc_path, n_path, r_path):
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

    # Apply the exact corridor wall tint (0.56, 0.53, 0.48) * 1.45 in preview so we judge the real in-game look!
    # In Godot, ShaderMaterial multiplies wall_tint * tex_c * 1.45 -> ~ (0.812, 0.768, 0.696) * tex_c
    tint = add_mix_color(nt, 1.0, t_bc.outputs["Color"], (0.812, 0.768, 0.696, 1.0), blend_type="MULTIPLY")
    nt.links.new(tint, bsdf.inputs["Base Color"])
    nt.links.new(t_r.outputs["Color"], bsdf.inputs["Roughness"])
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["IOR"].default_value = 1.5

    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.space = "TANGENT"
    nm.inputs["Strength"].default_value = 1.0
    nt.links.new(t_n.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def render_preview_shots(out_dir):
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

    world = bpy.data.worlds.new("W_Preview")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.04, 0.045, 0.055, 1.0)
    bg.inputs["Strength"].default_value = 0.35

    # Grazing flashlight spot to test normal/roughness realism
    spot_data = bpy.data.lights.new("L_Flashlight", type="SPOT")
    spot_data.energy = 650.0
    spot_data.color = (1.0, 0.94, 0.84)
    spot_data.spot_size = math.radians(52.0)
    spot_data.spot_blend = 0.45
    spot_data.shadow_soft_size = 0.08
    spot = bpy.data.objects.new("L_Flashlight", spot_data)
    spot.location = (-2.6, -2.8, 1.85)
    direction = Vector((0.4, 0.4, 0.0)) - spot.location
    spot.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(spot)

    # Cool corridor fill light
    fill_data = bpy.data.lights.new("L_CorridorFill", type="AREA")
    fill_data.energy = 180.0
    fill_data.color = (0.76, 0.83, 0.95)
    fill_data.size = 3.5
    fill = bpy.data.objects.new("L_CorridorFill", fill_data)
    fill.location = (2.8, 2.2, 4.2)
    fdir = Vector((0.0, 0.0, 0.0)) - fill.location
    fill.rotation_euler = fdir.to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(fill)

    cam_data = bpy.data.cameras.new("Cam_Preview")
    cam_data.lens = 35.0
    cam = bpy.data.objects.new("Cam_Preview", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    shots = [
        ("preview_raking.png", (-2.6, -2.8, 1.45), (0.3, 0.3, 0.0), 35.0),
        ("preview_tiled_2x2.png", (0.0, 0.0, 8.2), (0.0, 0.0, 0.0), 38.0),
        ("preview_closeup.png", (-0.85, -0.90, 0.65), (0.1, 0.1, 0.0), 50.0),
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

    # 1. Build 3.8m x 3.8m bake plane (matches uv_scale=0.26 in wall_architectural.gdshader)
    patch = create_plane("SM_WallArch_Patch", size=3.8, uv_repeat=1.0)
    mat_proc = build_architectural_wall_material("M_Wall_AgedPlaster_Proc")
    patch.data.materials.append(mat_proc)

    proc_blend = os.path.join(ART, "wall_architectural_procedural.blend")
    bpy.ops.wm.save_as_mainfile(filepath=proc_blend)

    # 2. Bake seamless 1024x1024 PBR maps (clean 8-bit PNG masters for lossless optimization)
    res = 1024
    nt = mat_proc.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    bc_path = os.path.join(TEX, "T_WallArch_BC.png")
    r_path = os.path.join(TEX, "T_WallArch_R.png")
    n_path = os.path.join(TEX, "T_WallArch_N.png")

    bake_pass(patch, mat_proc, "T_WallArch_BC", bc_path, res, "EMIT", "sRGB", samples=8, emit_source=bsdf.inputs["Base Color"].links[0].from_socket)
    bake_pass(patch, mat_proc, "T_WallArch_R", r_path, res, "EMIT", "Non-Color", samples=8, emit_source=bsdf.inputs["Roughness"].links[0].from_socket)
    bake_pass(patch, mat_proc, "T_WallArch_N", n_path, res, "NORMAL", "Non-Color", samples=16, emit_source=None)

    # 3. Build baked material + 2x2 tiled preview mesh (7.6m x 7.6m) to verify zero seams
    mat_baked = build_baked_material("M_Wall_AgedPlaster_Baked", bc_path, n_path, r_path)
    patch.data.materials[0] = mat_baked
    patch.hide_render = True
    patch.hide_viewport = True

    tiled = create_plane("SM_WallArch_Tiled2x2", size=7.6, uv_repeat=2.0)
    tiled.data.materials.append(mat_baked)

    # Run QA check on the bake patch
    patch.hide_viewport = False
    qa = qa_check.run(objects=[patch.name], profile="game")
    with open(os.path.join(ART, "qa.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)
    patch.hide_viewport = True

    baked_blend = os.path.join(ART, "wall_architectural.blend")
    bpy.ops.wm.save_as_mainfile(filepath=baked_blend)

    # 4. Render QA preview shots
    shots = render_preview_shots(ART)

    report = {
        "ok": True,
        "patch_dimensions_m": list(patch.dimensions),
        "resolution": res,
        "textures": {
            "basecolor": bc_path,
            "normal": n_path,
            "roughness": r_path,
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
