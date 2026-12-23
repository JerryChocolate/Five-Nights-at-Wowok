"""Author clean, period-accurate 1991 PBR materials & Nov 12, 1991 plates, then bake 2048 PBR maps.

Inputs:  artifacts/crt_monitor/crt_monitor_base.blend
Outputs:
  - artifacts/crt_monitor/crt_monitor_procedural.blend
  - artifacts/crt_monitor/textures_2048/T_CRTMonitor_1991_{BC,N,ORM,E}.png
  - artifacts/crt_monitor/crt_monitor_baked.blend
  - artifacts/crt_monitor/qa_baked.json
  - artifacts/crt_monitor/review_baked.png
"""
import math
import os
import sys
import json
import numpy as np
import bpy

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "crt_monitor")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in ("blender-texturing", "blender-texture-baking", "blender-pbr-materials", "blender-asset-qa"):
    sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", sub, "scripts"))

import smart_material
import bake_maps
import build_pbr_material
import qa_check
import review_shots

FONT_5X7 = {
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01110", "10001", "10000", "10000", "10000", "10001", "01110"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
    "G": ["01110", "10001", "10000", "10111", "10001", "10001", "01110"],
    "H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
    "I": ["01110", "00100", "00100", "00100", "00100", "00100", "01110"],
    "K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "W": ["10001", "10001", "10001", "10101", "10101", "11011", "10001"],
    "Z": ["11111", "00001", "00010", "00100", "01000", "10000", "11111"],
    "0": ["01110", "10011", "10101", "10101", "11001", "10001", "01110"],
    "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
    "2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
    "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
    "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
    "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
    "-": ["00000", "00000", "00000", "11111", "00000", "00000", "00000"],
    ".": ["00000", "00000", "00000", "00000", "00000", "01100", "01100"],
    ":": ["00000", "01100", "01100", "00000", "01100", "01100", "00000"],
    "#": ["01010", "11111", "01010", "01010", "11111", "01010", "00000"],
    " ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
}


def make_label_image(name, width, height, bg_rgb, border_rgb, fg_rgb, lines, scale=5):
    """Create a high-contrast brushed-metal institutional 1991 plate image saved to disk."""
    arr = np.zeros((height, width, 4), dtype=np.float32)
    arr[:, :, 0] = bg_rgb[0]
    arr[:, :, 1] = bg_rgb[1]
    arr[:, :, 2] = bg_rgb[2]
    arr[:, :, 3] = 1.0

    # Subtle horizontal brushed-metal lines
    rng = np.random.default_rng(19911112)
    streaks = rng.uniform(-0.03, 0.03, size=(height, 1, 1)).astype(np.float32)
    arr[:, :, :3] = np.clip(arr[:, :, :3] + streaks, 0.0, 1.0)

    # Dark etched border frame
    b = max(6, scale + 2)
    arr[:b, :, :3] = border_rgb
    arr[-b:, :, :3] = border_rgb
    arr[:, :b, :3] = border_rgb
    arr[:, -b:, :3] = border_rgb

    char_w = 5 * scale
    char_h = 7 * scale
    gap_x = max(2, scale)
    gap_y = max(4, scale * 2)
    total_h = len(lines) * char_h + max(0, len(lines) - 1) * gap_y
    y_start = (height - total_h) // 2

    for li, text in enumerate(lines):
        text = text.upper()
        line_w = len(text) * (char_w + gap_x) - gap_x
        x_start = max(b + 4, (width - line_w) // 2)
        y_top = y_start + li * (char_h + gap_y)
        for ci, ch in enumerate(text):
            glyph = FONT_5X7.get(ch, FONT_5X7[" "])
            gx = x_start + ci * (char_w + gap_x)
            for r in range(7):
                for c in range(5):
                    if glyph[r][c] == "1":
                        py0 = height - 1 - (y_top + r * scale + scale - 1)
                        py1 = height - 1 - (y_top + r * scale) + 1
                        px0 = gx + c * scale
                        px1 = px0 + scale
                        if 0 <= py0 and py1 <= height and 0 <= px0 and px1 <= width:
                            arr[py0:py1, px0:px1, :3] = fg_rgb

    fpath = os.path.join(TEX, f"{name}.png")
    img = bpy.data.images.new(name, width=width, height=height, alpha=False)
    img.pixels.foreach_set(arr.ravel())
    img.colorspace_settings.name = "sRGB"
    img.filepath_raw = fpath
    img.file_format = "PNG"
    img.save()
    return img


def apply_planar_box_uv_on_face(ob, flip_u=False):
    me = ob.data
    uv_layer = me.uv_layers.new(name="UVMap_Label")
    xs = [v.co.x for v in me.vertices]
    zs = [v.co.z for v in me.vertices]
    xmin, xmax = min(xs), max(xs)
    zmin, zmax = min(zs), max(zs)
    dx = max(xmax - xmin, 1e-6)
    dz = max(zmax - zmin, 1e-6)
    for poly in me.polygons:
        for li in poly.loop_indices:
            v = me.vertices[me.loops[li].vertex_index].co
            u = (v.x - xmin) / dx
            if flip_u:
                u = 1.0 - u
            w = (v.z - zmin) / dz
            uv_layer.data[li].uv = (u, w)


def wire_plate_material(ob, mat_name, img, roughness=0.34, metallic=0.22):
    mat = bpy.data.materials.new(mat_name)
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    uv = nt.nodes.new("ShaderNodeUVMap")
    uv.uv_map = "UVMap_Label"
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.links.new(uv.outputs["UV"], tex.inputs["Vector"])
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    ob.data.materials.clear()
    ob.data.materials.append(mat)


def add_surface_detail(mat, grain_scale=160.0, bump_strength=0.10, rough_min=0.44, rough_max=0.60, color_var=0.0):
    """Add realistic ABS micro-grain bump + subtle roughness breakup (without harsh camo blotches)."""
    nt = mat.node_tree
    bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if not bsdf:
        return
    tc = nt.nodes.new("ShaderNodeTexCoord")

    # Fine micro-grain bump
    n_fine = nt.nodes.new("ShaderNodeTexNoise")
    n_fine.inputs["Scale"].default_value = grain_scale
    n_fine.inputs["Detail"].default_value = 4.0
    n_fine.inputs["Roughness"].default_value = 0.65
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = bump_strength
    bump.inputs["Distance"].default_value = 0.0006
    nt.links.new(tc.outputs["Object"], n_fine.inputs["Vector"])
    nt.links.new(n_fine.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])

    # Soft macro roughness variation (smudges/handling wear)
    if not bsdf.inputs["Roughness"].is_linked:
        n_mac = nt.nodes.new("ShaderNodeTexNoise")
        n_mac.inputs["Scale"].default_value = 8.0
        n_mac.inputs["Detail"].default_value = 4.0
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.inputs["From Min"].default_value = 0.25
        mr.inputs["From Max"].default_value = 0.75
        mr.inputs["To Min"].default_value = rough_min
        mr.inputs["To Max"].default_value = rough_max
        nt.links.new(tc.outputs["Object"], n_mac.inputs["Vector"])
        nt.links.new(n_mac.outputs["Fac"], mr.inputs["Value"])
        nt.links.new(mr.outputs["Result"], bsdf.inputs["Roughness"])

    # Optional subtle dark tonal breakup for matte charcoal/rubber
    if color_var > 0.0 and not bsdf.inputs["Base Color"].is_linked:
        base_col = list(bsdf.inputs["Base Color"].default_value)
        n_col = nt.nodes.new("ShaderNodeTexNoise")
        n_col.inputs["Scale"].default_value = 10.0
        n_col.inputs["Detail"].default_value = 4.0
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.inputs["Factor"].default_value = color_var
        mix.inputs["A"].default_value = tuple(base_col)
        mix.inputs["B"].default_value = (
            max(0.0, base_col[0] * 0.72),
            max(0.0, base_col[1] * 0.72),
            max(0.0, base_col[2] * 0.72),
            1.0,
        )
        nt.links.new(tc.outputs["Object"], n_col.inputs["Vector"])
        nt.links.new(n_col.outputs["Fac"], mix.inputs["Factor"])
        nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])


def bake_emissive(ob, out_path, res=2048):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 4
    scene.render.bake.margin = 8
    scene.render.bake.use_selected_to_active = False

    em_img = bpy.data.images.new("T_CRTMonitor_1991_E", width=res, height=res, alpha=False)
    em_img.colorspace_settings.name = "sRGB"

    temp_nodes = []
    for slot in ob.material_slots:
        if not slot.material or not slot.material.node_tree:
            continue
        nt = slot.material.node_tree
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = em_img
        nt.nodes.active = n
        temp_nodes.append((nt, n))

    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.bake(type="EMIT")

    em_img.filepath_raw = out_path
    em_img.file_format = "PNG"
    em_img.save()

    for nt, n in temp_nodes:
        nt.nodes.remove(n)
    bpy.data.images.remove(em_img)


def main():
    obs = [o for o in bpy.context.scene.objects if o.type == "MESH"]

    # 1. Assign crisp brushed-aluminum 1991 institutional nameplates to front badge & rear spec plate
    badge_ob = bpy.data.objects.get("CRT_ModelBadge")
    if badge_ob:
        apply_planar_box_uv_on_face(badge_ob, flip_u=True)
        badge_img = make_label_image(
            "T_Badge_WV1491", 512, 144,
            bg_rgb=(0.66, 0.65, 0.60),
            border_rgb=(0.12, 0.12, 0.13),
            fg_rgb=(0.07, 0.075, 0.08),
            lines=["WV-1491"],
            scale=9,
        )
        wire_plate_material(badge_ob, "M_BadgePlate_1991", badge_img, roughness=0.32, metallic=0.25)

    spec_ob = bpy.data.objects.get("CRT_RearSpecPlate")
    if spec_ob:
        apply_planar_box_uv_on_face(spec_ob, flip_u=False)
        spec_img = make_label_image(
            "T_Spec_Nov12_1991", 512, 160,
            bg_rgb=(0.60, 0.59, 0.55),
            border_rgb=(0.14, 0.14, 0.15),
            fg_rgb=(0.06, 0.065, 0.07),
            lines=["WV-1491  220V 50HZ", "12 NOV 1991  #91-1112"],
            scale=4,
        )
        wire_plate_material(spec_ob, "M_SpecPlate_1991", spec_img, roughness=0.36, metallic=0.28)

    # 2. Apply tasteful 1991 smart-material aging ONLY to the beige/putty ABS housings (not dark trim/vents!)
    beige_shells = [
        o.name for o in obs
        if o.name in ("CRT_FrontBezel", "CRT_RearChassis", "CRT_SwivelPedestal", "CRT_VentLouvers", "CRT_PowerSwitch")
    ]
    sm_res = smart_material.run(
        objects=beige_shells,
        wear=0.03,
        grime=0.14,
        dust=0.05,
        rust=0.0,
        breakup=0.20,
        scale=0.12,
        edge_width=0.012,
    )
    print("SMART", json.dumps(sm_res), flush=True)

    for mname in ("M_BezelABS_1991", "M_RearShell_1991"):
        mat = bpy.data.materials.get(mname)
        if not mat:
            continue
        for node in mat.node_tree.nodes:
            if node.type == "GROUP" and node.node_tree and node.node_tree.name == "TX_Layers":
                if "Rust" in node.inputs:
                    node.inputs["Rust"].default_value = 0.0
                if "Wear" in node.inputs:
                    node.inputs["Wear"].default_value = 0.03
                if "Dust" in node.inputs:
                    node.inputs["Dust"].default_value = 0.05
                if "Grime" in node.inputs:
                    node.inputs["Grime"].default_value = 0.14
                if "Under Metallic" in node.inputs:
                    node.inputs["Under Metallic"].default_value = 0.0
                if "Under Color" in node.inputs:
                    node.inputs["Under Color"].default_value = (0.48, 0.44, 0.37, 1.0)
                if "Under Roughness" in node.inputs:
                    node.inputs["Under Roughness"].default_value = 0.46
        add_surface_detail(mat, grain_scale=180.0, bump_strength=0.10)

    # 3. Clean, non-blotchy 1991 dark charcoal trim, knobs, vents, rubber, and smoked glass
    trim_mat = bpy.data.materials.get("M_ControlTrim_1991")
    if trim_mat:
        add_surface_detail(trim_mat, grain_scale=160.0, bump_strength=0.12, rough_min=0.40, rough_max=0.54, color_var=0.18)

    knob_mat = bpy.data.materials.get("M_RotaryKnob_1991")
    if knob_mat:
        add_surface_detail(knob_mat, grain_scale=220.0, bump_strength=0.14, rough_min=0.34, rough_max=0.48, color_var=0.12)

    rub_mat = bpy.data.materials.get("M_DarkRubber_1991")
    if rub_mat:
        add_surface_detail(rub_mat, grain_scale=140.0, bump_strength=0.16, rough_min=0.72, rough_max=0.86, color_var=0.12)

    vent_mat = bpy.data.materials.get("M_VentInterior_1991")
    if vent_mat:
        add_surface_detail(vent_mat, grain_scale=100.0, bump_strength=0.05, rough_min=0.85, rough_max=0.95)

    glass_mat = bpy.data.materials.get("M_CRTGlass_1991")
    if glass_mat:
        add_surface_detail(glass_mat, grain_scale=40.0, bump_strength=0.015, rough_min=0.08, rough_max=0.18)

    # 4. Join all parts into one game-ready mesh, triangulate (0 n-gons), and pack unified UV atlas
    bpy.ops.object.select_all(action="DESELECT")
    for o in obs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = obs[0]
    bpy.ops.object.join()
    ob = bpy.context.object
    ob.name = "CRT_Monitor_1991"
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    atlas_uv = ob.data.uv_layers.new(name="UVMap")
    ob.data.uv_layers.active = atlas_uv
    atlas_uv.active_render = True

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris(quad_method="BEAUTY", ngon_method="BEAUTY")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.005)
    bpy.ops.object.mode_set(mode="OBJECT")

    proc_blend = os.path.join(ART, "crt_monitor_procedural.blend")
    bpy.ops.wm.save_as_mainfile(filepath=proc_blend)

    # 5. Bake 2048x2048 PBR maps (BaseColor, Normal, AO+Roughness+Metallic -> ORM) + Emissive
    bake_report = bake_maps.run(
        low=ob.name,
        maps=["basecolor", "normal", "ao", "roughness", "metallic"],
        res=2048,
        samples=10,
        margin_px=8,
        pack_orm=True,
        out=TEX,
        name="CRTMonitor_1991",
        device="CPU",
    )
    print("BAKE", json.dumps(bake_report), flush=True)

    em_path = os.path.join(TEX, "T_CRTMonitor_1991_E.png")
    bake_emissive(ob, em_path, res=2048)

    # 6. Wire single engine-ready PBR material
    tex_paths = [
        os.path.join(TEX, "T_CRTMonitor_1991_BC.png"),
        os.path.join(TEX, "T_CRTMonitor_1991_N.png"),
        os.path.join(TEX, "T_CRTMonitor_1991_ORM.png"),
    ]
    pbr_res = build_pbr_material.run(name="M_CRTMonitor_1991", textures=tex_paths, objects=[ob.name])
    print("PBR", json.dumps(pbr_res), flush=True)

    mat = bpy.data.materials["M_CRTMonitor_1991"]
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    em_img = bpy.data.images.load(em_path, check_existing=True)
    em_img.colorspace_settings.name = "sRGB"
    em_node = nt.nodes.new("ShaderNodeTexImage")
    em_node.image = em_img
    em_node.label = "Emissive"
    nt.links.new(em_node.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 1.25

    ob.data.materials.clear()
    ob.data.materials.append(mat)
    for poly in ob.data.polygons:
        poly.material_index = 0
    lbl_uv = ob.data.uv_layers.get("UVMap_Label")
    if lbl_uv:
        ob.data.uv_layers.remove(lbl_uv)

    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
            img.pack()

    # 7. Run mandatory QA check
    qa = qa_check.run(objects=[ob.name], profile="game")
    with open(os.path.join(ART, "qa_baked.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)

    baked_blend = os.path.join(ART, "crt_monitor_baked.blend")
    bpy.ops.wm.save_as_mainfile(filepath=baked_blend)

    review_shots.run(objects=[ob.name], out=os.path.join(ART, "review_baked.png"), mode="material", res=512)

    summary = {
        "ok": qa["pass"],
        "baked_blend": baked_blend,
        "tris": sum(len(p.vertices) - 2 for p in ob.data.polygons),
        "dims": [round(d, 4) for d in ob.dimensions],
        "qa_pass": qa["pass"],
        "qa_errors": qa["errors"],
        "qa_warnings": qa["warnings"],
    }
    print("@@JSON@@" + json.dumps(summary))


if __name__ == "__main__":
    main()
