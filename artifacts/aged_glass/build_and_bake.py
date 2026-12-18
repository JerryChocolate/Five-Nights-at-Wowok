import math
import os
import sys
import json
import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ART = os.path.join(ROOT, "artifacts", "aged_glass")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in ("blender-asset-qa",):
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


def create_plane(name, size=2.0, uv_repeat=1.0, location=(0.0, 0.0, 0.0), vertical=False):
    mesh = bpy.data.meshes.new(name + "_Mesh")
    h = size * 0.5
    if vertical:
        verts = [(-h, 0.0, 0.0), (h, 0.0, 0.0), (h, 0.0, size), (-h, 0.0, size)]
    else:
        verts = [(-h, -h, 0.0), (h, -h, 0.0), (h, h, 0.0), (-h, h, 0.0)]
    mesh.from_pydata(verts, [], [(0, 1, 2, 3)])
    uv_layer = mesh.uv_layers.new(name="UVMap")
    for i, uv in enumerate([(0.0, 0.0), (uv_repeat, 0.0), (uv_repeat, uv_repeat), (0.0, uv_repeat)]):
        uv_layer.data[i].uv = uv
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    ob.location = location
    bpy.context.scene.collection.objects.link(ob)
    return ob


def make_torus_4d_group(name="NG_GlassTorus4D"):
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

    def trig(src, op):
        m = ng.nodes.new("ShaderNodeMath")
        m.operation = "MULTIPLY"
        m.inputs[1].default_value = two_pi
        ng.links.new(src, m.inputs[0])
        t = ng.nodes.new("ShaderNodeMath")
        t.operation = op
        ng.links.new(m.outputs[0], t.inputs[0])
        s = ng.nodes.new("ShaderNodeMath")
        s.operation = "MULTIPLY"
        ng.links.new(t.outputs[0], s.inputs[0])
        ng.links.new(n_in.outputs["Radius"], s.inputs[1])
        return s.outputs[0]

    comb = ng.nodes.new("ShaderNodeCombineXYZ")
    ng.links.new(trig(sep.outputs["X"], "COSINE"), comb.inputs["X"])
    ng.links.new(trig(sep.outputs["X"], "SINE"), comb.inputs["Y"])
    ng.links.new(trig(sep.outputs["Y"], "COSINE"), comb.inputs["Z"])
    ng.links.new(comb.outputs["Vector"], n_out.inputs["XYZ"])
    ng.links.new(trig(sep.outputs["Y"], "SINE"), n_out.inputs["W"])
    return ng


def build_aged_glass_procedural_material(name="M_AgedGlass_Proc"):
    """
    Seamless 2.0m x 2.0m 1998 aged architectural glass:
    - Clear green-tinted old plate glass in clean areas (low roughness ~0.04, low opacity ~0.07)
    - Organic settled dust haze & soft fingerprint/palm smudges (roughness ~0.32..0.52)
    - Subtle vertical condensation / water drip streaks
    - Fine micro-scratches & gentle old-glass surface waviness in Normal map
    - 100% mathematically seamless via 4D torus mapping
    """
    if name in bpy.data.materials:
        bpy.data.materials.remove(bpy.data.materials[name])
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")

    tc = nt.nodes.new("ShaderNodeTexCoord")
    uv = tc.outputs["UV"]

    torus_ng = make_torus_4d_group()
    torus = nt.nodes.new("ShaderNodeGroup")
    torus.node_tree = torus_ng
    torus.inputs["Radius"].default_value = 1.0
    nt.links.new(uv, torus.inputs["UV"])
    t_xyz = torus.outputs["XYZ"]
    t_w = torus.outputs["W"]

    # Stretched torus for vertical water/condensation streaks (higher freq in U, lower freq in V)
    sep_uv = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep_uv.inputs["Vector"])
    u_stretch = nt.nodes.new("ShaderNodeMath")
    u_stretch.operation = "MULTIPLY"
    u_stretch.inputs[1].default_value = 4.0
    nt.links.new(sep_uv.outputs["X"], u_stretch.inputs[0])
    uv_streak = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(u_stretch.outputs[0], uv_streak.inputs["X"])
    nt.links.new(sep_uv.outputs["Y"], uv_streak.inputs["Y"])

    torus_v = nt.nodes.new("ShaderNodeGroup")
    torus_v.node_tree = torus_ng
    torus_v.inputs["Radius"].default_value = 1.0
    nt.links.new(uv_streak.outputs["Vector"], torus_v.inputs["UV"])

    def add_4d_noise(xyz, w, scale, detail=5.0, rough=0.6, dist=0.0, w_off=0.0):
        n = nt.nodes.new("ShaderNodeTexNoise")
        n.noise_dimensions = "4D"
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = rough
        n.inputs["Distortion"].default_value = dist
        nt.links.new(xyz, n.inputs["Vector"])
        if abs(w_off) > 1e-6:
            aw = nt.nodes.new("ShaderNodeMath")
            aw.operation = "ADD"
            aw.inputs[1].default_value = w_off
            nt.links.new(w, aw.inputs[0])
            nt.links.new(aw.outputs[0], n.inputs["W"])
        else:
            nt.links.new(w, n.inputs["W"])
        return n.outputs["Fac"]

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

    # 1. Macro dust & haze clouds (keeps center mostly clear, organic patchy grime)
    dust_macro = add_4d_noise(t_xyz, t_w, scale=1.5, detail=6.0, rough=0.60, w_off=1.2)
    dust_fine = add_4d_noise(t_xyz, t_w, scale=6.8, detail=6.0, rough=0.68, w_off=4.7)
    dust_mask = add_map(add_math("ADD", add_math("MULTIPLY", dust_macro, 0.65), add_math("MULTIPLY", dust_fine, 0.35)), 0.44, 0.80, 0.0, 0.72)

    # 2. Soft oily smudges / wiped cloth & fingerprint patches
    smudge_raw = add_4d_noise(t_xyz, t_w, scale=3.6, detail=4.0, rough=0.52, dist=1.1, w_off=8.3)
    smudge_mask = add_map(smudge_raw, 0.56, 0.79, 0.0, 0.55)

    # 3. Subtle vertical water/condensation drip streaks
    streak_raw = add_4d_noise(torus_v.outputs["XYZ"], torus_v.outputs["W"], scale=2.2, detail=5.0, rough=0.62, dist=0.35, w_off=11.5)
    streak_mask = add_map(streak_raw, 0.62, 0.84, 0.0, 0.65)

    # 4. Fine micro-scratches (high-freq distorted noise)
    scratch_raw = add_4d_noise(t_xyz, t_w, scale=18.0, detail=4.0, rough=0.48, dist=2.6, w_off=15.9)
    scratch_mask = add_map(scratch_raw, 0.74, 0.88, 0.0, 1.0)

    # 5. Gentle old 1998 plate-glass macro waviness (subtle imperfect flatness)
    glass_wave = add_4d_noise(t_xyz, t_w, scale=0.95, detail=2.0, rough=0.45, w_off=21.0)

    # Combined grime factor (0 = clean clear glass, 1 = dusty/smudged/streaked)
    grime = add_math(
        "ADD",
        dust_mask,
        add_math("ADD", add_math("MULTIPLY", smudge_mask, 0.55), add_math("MULTIPLY", streak_mask, 0.50)),
        clamp=True,
    )

    # Albedo/Tint map (subtle green-slate old glass tint -> warm-grey dust film)
    glass_tint = (0.14, 0.21, 0.20, 1.0)
    dust_col = (0.34, 0.33, 0.30, 1.0)
    final_col = add_mix_col(grime, glass_tint, dust_col)
    final_col = add_mix_col(add_math("MULTIPLY", scratch_mask, 0.45), final_col, (0.55, 0.56, 0.54, 1.0))

    # Roughness map: clean glass = 0.04, smudges/dust = 0.22..0.52, scratches = 0.45
    r_base = add_map(grime, 0.0, 1.0, 0.04, 0.50)
    final_rough = add_math("ADD", r_base, add_math("MULTIPLY", scratch_mask, 0.26), clamp=True)

    # Opacity map: clean glass = 0.07 (very clear!), dusty/streaked = up to 0.36
    final_opacity = add_map(
        add_math("ADD", grime, add_math("MULTIPLY", scratch_mask, 0.35), clamp=True),
        0.0, 1.0, 0.07, 0.38
    )

    # Height -> Normal map: gentle glass wave + water streak beads + crisp micro-scratches
    h_wave = add_math("MULTIPLY", glass_wave, 0.38)
    h_streak = add_math("MULTIPLY", streak_mask, 0.14)
    h_scratch = add_math("MULTIPLY", scratch_mask, -0.35)
    h_total = add_math("ADD", h_wave, add_math("ADD", h_streak, h_scratch))

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.45
    bump.inputs["Distance"].default_value = 0.0018
    nt.links.new(h_total, bump.inputs["Height"])

    nt.links.new(final_col, bsdf.inputs["Base Color"])
    bsdf.inputs["Metallic"].default_value = 0.0
    nt.links.new(final_rough, bsdf.inputs["Roughness"])
    bsdf.inputs["IOR"].default_value = 1.52
    nt.links.new(final_opacity, bsdf.inputs["Alpha"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    # Store clean reroutes for direct baking
    op_rr = nt.nodes.new("NodeReroute")
    op_rr.name = "OPACITY_OUT"
    nt.links.new(final_opacity, op_rr.inputs[0])
    return mat


def bake_pass(ob, mat, img_name, filepath, res, pass_type, colorspace, samples=4, emit_source=None):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.render.bake.margin = 0
    scene.render.bake.use_clear = True

    img = bpy.data.images.new(img_name, width=res, height=res, alpha=False, float_buffer=(colorspace == "Non-Color"))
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
            scene.render.bake.normal_g = "POS_Y"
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


def build_baked_glass_preview_mat(bc_path, n_path, r_path, op_path):
    mat = bpy.data.materials.new("M_AgedGlass_Baked")
    mat.surface_render_method = "BLENDED"
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    def load_t(path, cs):
        im = bpy.data.images.load(path, check_existing=True)
        im.colorspace_settings.name = cs
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = im
        return t

    t_bc = load_t(bc_path, "sRGB")
    t_n = load_t(n_path, "Non-Color")
    t_r = load_t(r_path, "Non-Color")
    t_op = load_t(op_path, "Non-Color")

    nt.links.new(t_bc.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(t_r.outputs["Color"], bsdf.inputs["Roughness"])
    nt.links.new(t_op.outputs["Color"], bsdf.inputs["Alpha"])
    bsdf.inputs["IOR"].default_value = 1.52
    bsdf.inputs["Specular IOR Level"].default_value = 0.85
    bsdf.inputs["Coat Weight"].default_value = 0.65
    bsdf.inputs["Coat Roughness"].default_value = 0.05

    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.space = "TANGENT"
    nm.inputs["Strength"].default_value = 0.85
    nt.links.new(t_n.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def render_previews(glass_ob, out_dir):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = True
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "None"
    scene.render.resolution_x = 1024
    scene.render.resolution_y = 1024
    scene.render.image_settings.file_format = "PNG"

    world = bpy.data.worlds.new("W_GlassPreview")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.015, 0.02, 0.03, 1.0)
    bg.inputs["Strength"].default_value = 0.3

    # Dark backdrop pillar behind glass so we verify clear see-through + grime visibility
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.45, 1.8, 1.0))
    pillar = bpy.context.active_object
    pillar.scale = (0.55, 0.55, 2.2)
    m_pil = bpy.data.materials.new("M_Pillar")
    next(n for n in m_pil.node_tree.nodes if n.type == "BSDF_PRINCIPLED").inputs["Base Color"].default_value = (0.28, 0.22, 0.16, 1.0)
    pillar.data.materials.append(m_pil)

    # Flashlight hitting the glass at an angle & passing through to the pillar behind
    spot_d = bpy.data.lights.new("L_Flashlight", type="SPOT")
    spot_d.energy = 360.0
    spot_d.color = (1.0, 0.94, 0.80)
    spot_d.spot_size = math.radians(40.0)
    spot_d.spot_blend = 0.45
    spot = bpy.data.objects.new("L_Flashlight", spot_d)
    spot.location = (-1.1, -2.1, 1.25)
    spot.rotation_euler = (Vector((0.35, 1.6, 1.0)) - spot.location).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(spot)

    # Back rim light behind glass
    back_d = bpy.data.lights.new("L_BackHall", type="AREA")
    back_d.energy = 120.0
    back_d.color = (0.65, 0.80, 1.0)
    back_d.size = 1.8
    back = bpy.data.objects.new("L_BackHall", back_d)
    back.location = (-0.6, 3.0, 1.8)
    back.rotation_euler = (Vector((0.2, 0.0, 1.0)) - back.location).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(back)

    cam_d = bpy.data.cameras.new("Cam_Glass")
    cam = bpy.data.objects.new("Cam_Glass", cam_d)
    scene.collection.objects.link(cam)
    scene.camera = cam

    shots = [
        ("preview_glass_flashlight.png", (-0.85, -2.25, 1.12), (0.05, 0.0, 1.05), 35.0),
        ("preview_glass_grazing.png", (-1.85, -1.15, 1.08), (0.0, 0.0, 1.05), 40.0),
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
    patch = create_plane("SM_AgedGlass_Patch", size=2.0, uv_repeat=1.0, vertical=False)
    mat_proc = build_aged_glass_procedural_material()
    patch.data.materials.append(mat_proc)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "aged_glass_procedural.blend"))

    res = 2048
    nt = mat_proc.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    op_rr = nt.nodes["OPACITY_OUT"]

    bc_path = os.path.join(TEX, "T_AgedGlass_Dust.png")
    r_path = os.path.join(TEX, "T_AgedGlass_Rough.png")
    op_path = os.path.join(TEX, "T_AgedGlass_Opacity.png")
    n_path = os.path.join(TEX, "T_AgedGlass_N.png")

    if not all(os.path.exists(p) and os.path.getsize(p) > 0 for p in (bc_path, r_path, op_path, n_path)):
        bake_pass(patch, mat_proc, "T_AgedGlass_Dust", bc_path, res, "EMIT", "sRGB", samples=4, emit_source=bsdf.inputs["Base Color"].links[0].from_socket)
        bake_pass(patch, mat_proc, "T_AgedGlass_Rough", r_path, res, "EMIT", "Non-Color", samples=4, emit_source=bsdf.inputs["Roughness"].links[0].from_socket)
        bake_pass(patch, mat_proc, "T_AgedGlass_Opacity", op_path, res, "EMIT", "Non-Color", samples=4, emit_source=op_rr.outputs[0])
        bake_pass(patch, mat_proc, "T_AgedGlass_N", n_path, res, "NORMAL", "Non-Color", samples=8, emit_source=None)

    mat_baked = build_baked_glass_preview_mat(bc_path, n_path, r_path, op_path)
    patch.data.materials[0] = mat_baked

    qa = qa_check.run(objects=[patch.name], profile="game")
    with open(os.path.join(ART, "qa.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)

    patch.hide_render = True
    patch.hide_viewport = True

    # Vertical window pane preview (2.4m wide x 2.0m tall) with shadow disabled so flashlight passes through
    win = create_plane("SM_AgedGlass_WindowPreview", size=2.2, uv_repeat=1.1, vertical=True)
    win.data.materials.append(mat_baked)
    win.visible_shadow = False

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "aged_glass.blend"))
    previews = render_previews(win, ART)

    report = {
        "ok": True,
        "patch_size_m": 2.0,
        "textures": {
            "dust": bc_path,
            "roughness": r_path,
            "opacity": op_path,
            "normal": n_path,
        },
        "previews": previews,
        "qa_pass": qa.get("pass"),
        "qa_errors": qa.get("errors"),
        "qa_warnings": qa.get("warnings"),
    }
    print("@@JSON@@" + json.dumps(report), flush=True)


if __name__ == "__main__":
    main()
