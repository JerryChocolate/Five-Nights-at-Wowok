import bpy
import os
import sys
import json
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "generator")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in (
    "blender-core",
    "blender-texture-baking",
    "blender-pbr-materials",
    "blender-asset-qa",
    "blender-export-pipelines",
):
    sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", sub, "scripts"))

import bake_maps
import build_pbr_material
import qa_check
import review_shots
import export_asset


def build_industrial_shader(
    mat,
    base_col,
    metallic,
    roughness,
    edge_wear=0.22,
    grime=0.78,
    dust_amt=0.20,
    rust_mode="bottom",  # "bottom", "heat", or "none"
    oil_streaks=False,
    grain_scale=150.0,
    grain_strength=0.14,
):
    """Layered realistic machinery shader: base -> edge wear -> rust -> oil/AO grime -> top dust -> roughness breakup."""
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    geom = nt.nodes.new("ShaderNodeNewGeometry")
    sep_pos = nt.nodes.new("ShaderNodeSeparateXYZ")
    sep_nor = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geom.outputs["Position"], sep_pos.inputs["Vector"])
    nt.links.new(geom.outputs["Normal"], sep_nor.inputs["Vector"])

    # Macro & micro object-space noise
    n_macro = nt.nodes.new("ShaderNodeTexNoise")
    n_macro.inputs["Scale"].default_value = 5.5
    n_macro.inputs["Detail"].default_value = 6.0
    n_macro.inputs["Roughness"].default_value = 0.62
    nt.links.new(tex_coord.outputs["Object"], n_macro.inputs["Vector"])

    n_fine = nt.nodes.new("ShaderNodeTexNoise")
    n_fine.inputs["Scale"].default_value = 32.0
    n_fine.inputs["Detail"].default_value = 7.0
    n_fine.inputs["Roughness"].default_value = 0.68
    nt.links.new(tex_coord.outputs["Object"], n_fine.inputs["Vector"])

    # 1. Base color with subtle tonal variation
    var_col = tuple(max(0.0, c * 0.78) for c in base_col)
    mix_var = nt.nodes.new("ShaderNodeMix")
    mix_var.data_type = "RGBA"
    mix_var.inputs["A"].default_value = (*base_col, 1.0)
    mix_var.inputs["B"].default_value = (*var_col, 1.0)
    nt.links.new(n_macro.outputs["Fac"], mix_var.inputs["Factor"])
    cur_col = mix_var.outputs["Result"]
    cur_met = None

    # 2. Convex edge wear (chipped paint revealing bare steel underneath)
    if edge_wear > 0.0:
        pt_ramp = nt.nodes.new("ShaderNodeValToRGB")
        pt_ramp.color_ramp.elements[0].position = 0.515
        pt_ramp.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
        pt_ramp.color_ramp.elements[1].position = 0.575
        pt_ramp.color_ramp.elements[1].color = (edge_wear, edge_wear, edge_wear, 1.0)
        nt.links.new(geom.outputs["Pointiness"], pt_ramp.inputs["Fac"])

        wear_mul = nt.nodes.new("ShaderNodeMath")
        wear_mul.operation = "MULTIPLY"
        nt.links.new(pt_ramp.outputs["Color"], wear_mul.inputs[0])
        nt.links.new(n_fine.outputs["Fac"], wear_mul.inputs[1])

        mix_wear = nt.nodes.new("ShaderNodeMix")
        mix_wear.data_type = "RGBA"
        mix_wear.inputs["B"].default_value = (0.50, 0.52, 0.54, 1.0)  # Bare steel
        nt.links.new(wear_mul.outputs["Value"], mix_wear.inputs["Factor"])
        nt.links.new(cur_col, mix_wear.inputs["A"])
        cur_col = mix_wear.outputs["Result"]

        mix_wmet = nt.nodes.new("ShaderNodeMix")
        mix_wmet.data_type = "FLOAT"
        mix_wmet.inputs["A"].default_value = metallic
        mix_wmet.inputs["B"].default_value = 0.92
        nt.links.new(wear_mul.outputs["Value"], mix_wmet.inputs["Factor"])
        cur_met = mix_wmet.outputs["Result"]

    # 3. Rust / heat oxidation
    if rust_mode == "bottom":
        z_mask = nt.nodes.new("ShaderNodeMapRange")
        z_mask.inputs["From Min"].default_value = 0.02
        z_mask.inputs["From Max"].default_value = 0.28
        z_mask.inputs["To Min"].default_value = 1.0
        z_mask.inputs["To Max"].default_value = 0.0
        nt.links.new(sep_pos.outputs["Z"], z_mask.inputs["Value"])

        rust_n = nt.nodes.new("ShaderNodeValToRGB")
        rust_n.color_ramp.elements[0].position = 0.52
        rust_n.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
        rust_n.color_ramp.elements[1].position = 0.76
        rust_n.color_ramp.elements[1].color = (0.65, 0.65, 0.65, 1.0)
        nt.links.new(n_fine.outputs["Fac"], rust_n.inputs["Fac"])

        rust_fac = nt.nodes.new("ShaderNodeMath")
        rust_fac.operation = "MULTIPLY"
        nt.links.new(z_mask.outputs["Result"], rust_fac.inputs[0])
        nt.links.new(rust_n.outputs["Color"], rust_fac.inputs[1])

        mix_rust = nt.nodes.new("ShaderNodeMix")
        mix_rust.data_type = "RGBA"
        mix_rust.inputs["B"].default_value = (0.24, 0.10, 0.045, 1.0)
        nt.links.new(rust_fac.outputs["Value"], mix_rust.inputs["Factor"])
        nt.links.new(cur_col, mix_rust.inputs["A"])
        cur_col = mix_rust.outputs["Result"]

        mix_rmet = nt.nodes.new("ShaderNodeMix")
        mix_rmet.data_type = "FLOAT"
        if cur_met is not None:
            nt.links.new(cur_met, mix_rmet.inputs["A"])
        else:
            mix_rmet.inputs["A"].default_value = metallic
        mix_rmet.inputs["B"].default_value = 0.05
        nt.links.new(rust_fac.outputs["Value"], mix_rmet.inputs["Factor"])
        cur_met = mix_rmet.outputs["Result"]
    elif rust_mode == "heat":
        # Exhaust heat scale & soot gradient
        soot_ramp = nt.nodes.new("ShaderNodeValToRGB")
        soot_ramp.color_ramp.elements[0].position = 0.30
        soot_ramp.color_ramp.elements[0].color = (0.08, 0.06, 0.05, 1.0)  # Dark carbon soot
        soot_ramp.color_ramp.elements[1].position = 0.72
        soot_ramp.color_ramp.elements[1].color = (0.30, 0.14, 0.07, 1.0)  # Heat-baked oxide
        nt.links.new(n_fine.outputs["Fac"], soot_ramp.inputs["Fac"])

        mix_heat = nt.nodes.new("ShaderNodeMix")
        mix_heat.data_type = "RGBA"
        mix_heat.inputs["Factor"].default_value = 0.58
        nt.links.new(cur_col, mix_heat.inputs["A"])
        nt.links.new(soot_ramp.outputs["Color"], mix_heat.inputs["B"])
        cur_col = mix_heat.outputs["Result"]

    # 4. AO crevice oil & grease grime
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = 8
    ao.inputs["Distance"].default_value = 0.14

    ao_ramp = nt.nodes.new("ShaderNodeValToRGB")
    ao_ramp.color_ramp.elements[0].position = 0.22
    ao_ramp.color_ramp.elements[0].color = (0.30, 0.28, 0.26, 1.0)
    ao_ramp.color_ramp.elements[1].position = 0.90
    ao_ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(ao.outputs["AO"], ao_ramp.inputs["Fac"])

    mix_ao = nt.nodes.new("ShaderNodeMix")
    mix_ao.data_type = "RGBA"
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Factor"].default_value = grime
    nt.links.new(cur_col, mix_ao.inputs["A"])
    nt.links.new(ao_ramp.outputs["Color"], mix_ao.inputs["B"])
    cur_col = mix_ao.outputs["Result"]

    # 5. Upward-facing settled dust (Normal.Z > 0.45)
    dust_ramp = nt.nodes.new("ShaderNodeMapRange")
    dust_ramp.inputs["From Min"].default_value = 0.45
    dust_ramp.inputs["From Max"].default_value = 0.95
    dust_ramp.inputs["To Min"].default_value = 0.0
    dust_ramp.inputs["To Max"].default_value = dust_amt
    nt.links.new(sep_nor.outputs["Z"], dust_ramp.inputs["Value"])

    dust_mul = nt.nodes.new("ShaderNodeMath")
    dust_mul.operation = "MULTIPLY"
    nt.links.new(dust_ramp.outputs["Result"], dust_mul.inputs[0])
    nt.links.new(n_fine.outputs["Fac"], dust_mul.inputs[1])

    mix_dust = nt.nodes.new("ShaderNodeMix")
    mix_dust.data_type = "RGBA"
    mix_dust.inputs["B"].default_value = (0.36, 0.34, 0.30, 1.0)
    nt.links.new(dust_mul.outputs["Value"], mix_dust.inputs["Factor"])
    nt.links.new(cur_col, mix_dust.inputs["A"])
    cur_col = mix_dust.outputs["Result"]

    nt.links.new(cur_col, bs.inputs["Base Color"])
    if cur_met is not None:
        nt.links.new(cur_met, bs.inputs["Metallic"])
    else:
        bs.inputs["Metallic"].default_value = metallic

    # 6. Roughness breakup (plus glossy vertical oil streaks on engine block!)
    r_min = max(0.14, roughness - (0.22 if oil_streaks else 0.12))
    r_max = min(0.95, roughness + 0.16)
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["From Min"].default_value = 0.25
    r_map.inputs["From Max"].default_value = 0.78
    r_map.inputs["To Min"].default_value = r_min
    r_map.inputs["To Max"].default_value = r_max
    if oil_streaks:
        mapping = nt.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = (4.5, 4.5, 1.2)  # Vertical drip stretch
        nt.links.new(tex_coord.outputs["Object"], mapping.inputs["Vector"])
        n_oil = nt.nodes.new("ShaderNodeTexNoise")
        n_oil.inputs["Scale"].default_value = 6.0
        n_oil.inputs["Detail"].default_value = 5.0
        nt.links.new(mapping.outputs["Vector"], n_oil.inputs["Vector"])
        nt.links.new(n_oil.outputs["Fac"], r_map.inputs["Value"])
    else:
        nt.links.new(n_macro.outputs["Fac"], r_map.inputs["Value"])

    r_dust = nt.nodes.new("ShaderNodeMath")
    r_dust.operation = "ADD"
    r_dust.use_clamp = True
    nt.links.new(r_map.outputs["Result"], r_dust.inputs[0])
    nt.links.new(dust_mul.outputs["Value"], r_dust.inputs[1])
    nt.links.new(r_dust.outputs["Value"], bs.inputs["Roughness"])

    # 7. Cast-iron / powder-coat micro-grain bump
    if grain_strength > 0.0:
        n_grain = nt.nodes.new("ShaderNodeTexNoise")
        n_grain.inputs["Scale"].default_value = grain_scale
        n_grain.inputs["Detail"].default_value = 4.0
        nt.links.new(tex_coord.outputs["Object"], n_grain.inputs["Vector"])
        bump = nt.nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = grain_strength
        bump.inputs["Distance"].default_value = 0.0010
        nt.links.new(n_grain.outputs["Fac"], bump.inputs["Height"])
        nt.links.new(bump.outputs["Normal"], bs.inputs["Normal"])


def build_hazard_stripe_shader(mat):
    """Crisp weathered diagonal yellow/black industrial caution stripes."""
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    tc = nt.nodes.new("ShaderNodeTexCoord")
    wave = nt.nodes.new("ShaderNodeTexWave")
    wave.wave_type = "BANDS"
    wave.bands_direction = "DIAGONAL"
    wave.inputs["Scale"].default_value = 26.0
    wave.inputs["Distortion"].default_value = 0.4
    nt.links.new(tc.outputs["Object"], wave.inputs["Vector"])

    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (0.04, 0.04, 0.04, 1.0)
    ramp.color_ramp.elements[1].position = 0.48
    ramp.color_ramp.elements[1].color = (0.76, 0.56, 0.08, 1.0)
    nt.links.new(wave.outputs["Fac"], ramp.inputs["Fac"])

    nt.links.new(ramp.outputs["Color"], bs.inputs["Base Color"])
    bs.inputs["Metallic"].default_value = 0.08
    bs.inputs["Roughness"].default_value = 0.52


def render_lookdev_preview(out_path):
    """Render a lit Cycles 3/4 preview from the +X/+Y control-panel side."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = True
    scene.render.resolution_x = 960
    scene.render.resolution_y = 768
    scene.render.image_settings.file_format = "PNG"

    world = bpy.data.worlds.new("GenLookdevWorld")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.018, 0.022, 0.026, 1.0)
    bg.inputs["Strength"].default_value = 0.7

    cam_data = bpy.data.cameras.new("GenPreviewCam")
    cam_data.lens = 42.0
    cam_ob = bpy.data.objects.new("GenPreviewCam", cam_data)
    scene.collection.objects.link(cam_ob)
    cam_ob.location = (2.15, -1.65, 1.32)
    direction = Vector((0.0, -0.04, 0.56)) - cam_ob.location
    cam_ob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_ob

    # Warm flashlight key light + cool overhead industrial fluorescent fill
    key_data = bpy.data.lights.new("KeyLight", type="AREA")
    key_data.energy = 140.0
    key_data.size = 0.85
    key_data.color = (1.0, 0.94, 0.84)
    key_ob = bpy.data.objects.new("KeyLight", key_data)
    scene.collection.objects.link(key_ob)
    key_ob.location = (1.8, -1.8, 1.9)
    key_ob.rotation_euler = (Vector((0.0, 0.0, 0.55)) - key_ob.location).to_track_quat("-Z", "Y").to_euler()

    rim_data = bpy.data.lights.new("RimLight", type="AREA")
    rim_data.energy = 80.0
    rim_data.size = 1.2
    rim_data.color = (0.72, 0.88, 1.0)
    rim_ob = bpy.data.objects.new("RimLight", rim_data)
    scene.collection.objects.link(rim_ob)
    rim_ob.location = (-1.6, 1.4, 2.4)
    rim_ob.rotation_euler = (Vector((0.0, 0.0, 0.55)) - rim_ob.location).to_track_quat("-Z", "Y").to_euler()

    scene.render.filepath = out_path
    bpy.ops.render.render(write_still=True)

    for ob in (cam_ob, key_ob, rim_ob):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.worlds.remove(world, do_unlink=True)


def run():
    ob = bpy.data.objects["EmergencyGenerator"]

    # 1. Apply layered realistic shaders to every material slot
    specs = {
        "M_CageYellow": ((0.64, 0.44, 0.09), 0.24, 0.48, 0.30, 0.78, 0.24, "bottom", False, 140.0, 0.12),
        "M_SkidDarkSteel": ((0.09, 0.10, 0.11), 0.48, 0.54, 0.24, 0.82, 0.22, "bottom", False, 120.0, 0.16),
        "M_CastIron": ((0.13, 0.14, 0.16), 0.74, 0.52, 0.18, 0.88, 0.16, "bottom", True, 210.0, 0.24),
        "M_AlternatorGreen": ((0.12, 0.21, 0.19), 0.34, 0.46, 0.26, 0.80, 0.20, "bottom", False, 150.0, 0.12),
        "M_ExhaustRust": ((0.22, 0.13, 0.08), 0.52, 0.70, 0.10, 0.85, 0.12, "heat", False, 240.0, 0.26),
        "M_Aluminum": ((0.56, 0.58, 0.60), 0.88, 0.36, 0.12, 0.75, 0.14, "none", True, 180.0, 0.10),
        "M_BrassCopper": ((0.64, 0.44, 0.16), 0.88, 0.34, 0.10, 0.72, 0.10, "none", False, 160.0, 0.08),
        "M_Rubber": ((0.04, 0.042, 0.046), 0.0, 0.84, 0.0, 0.65, 0.18, "none", False, 120.0, 0.06),
        "M_RedIndustrial": ((0.58, 0.09, 0.07), 0.16, 0.42, 0.22, 0.78, 0.16, "none", True, 140.0, 0.08),
    }
    for mname, args in specs.items():
        mat = bpy.data.materials.get(mname)
        if mat:
            build_industrial_shader(mat, *args)

    m_haz = bpy.data.materials.get("M_HazardPlate")
    if m_haz:
        build_hazard_stripe_shader(m_haz)

    # Keep M_GaugeGlow pure warm emissive for clean PNG bake
    m_gauge = bpy.data.materials.get("M_GaugeGlow")
    if m_gauge:
        nt = m_gauge.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bs.inputs["Base Color"].default_value = (0.95, 0.78, 0.42, 1.0)
        bs.inputs["Roughness"].default_value = 0.22
        bs.inputs["Emission Color"].default_value = (1.0, 0.76, 0.34, 1.0)
        bs.inputs["Emission Strength"].default_value = 1.0
        nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "generator_procedural.blend"))

    # 2. Bake 2K PBR maps (BC, N, ORM, E)
    report = bake_maps.run(
        low=ob.name,
        maps=["basecolor", "normal", "ao", "roughness", "metallic", "emit"],
        res=2048,
        samples=8,
        margin_px=8,
        pack_orm=True,
        out=TEX,
        name="Generator",
        device="CPU",
    )
    print("BAKE", json.dumps(report), flush=True)

    # 3. Wire single baked PBR material + Emissive gauge map
    pbr_paths = [os.path.join(TEX, f"T_Generator_{s}.png") for s in ("BC", "N", "ORM")]
    pbr = build_pbr_material.run(name="M_Generator_Baked", textures=pbr_paths, objects=[ob.name])
    print("PBR", json.dumps(pbr), flush=True)

    mat_baked = bpy.data.materials["M_Generator_Baked"]
    nt = mat_baked.node_tree
    bs = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    e_path = os.path.join(TEX, "T_Generator_E.png")
    img_e = bpy.data.images.load(e_path, check_existing=True)
    img_e.colorspace_settings.name = "sRGB"
    tex_e = nt.nodes.new("ShaderNodeTexImage")
    tex_e.image = img_e
    nt.links.new(tex_e.outputs["Color"], bs.inputs["Emission Color"])
    bs.inputs["Emission Strength"].default_value = 2.4

    ob.data.materials.clear()
    ob.data.materials.append(mat_baked)
    for poly in ob.data.polygons:
        poly.material_index = 0

    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
            img.pack()

    # 4. QA check on final baked asset
    qa = qa_check.run(objects=[ob.name], profile="game")
    with open(os.path.join(ART, "qa_baked.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)
    print("QA", json.dumps({"pass": qa["pass"], "errors": qa["errors"], "warnings": qa["warnings"]}), flush=True)

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "generator_baked.blend"))

    # 5. Render QA contact sheet + Cycles lookdev preview
    review_shots.run(
        objects=[ob.name],
        out=os.path.join(ART, "review_baked.png"),
        mode="material",
        res=512,
    )
    render_lookdev_preview(os.path.join(ART, "preview_lookdev.png"))

    if not qa["pass"]:
        raise RuntimeError(f"QA failed: {qa['errors']}")

    # 6. Export Godot GLB
    glb_out = os.path.join(ROOT, "godot", "assets", "models", "generator.glb")
    exp = export_asset.run(preset="godot", objects=[ob.name], out=glb_out)
    print("@@JSON@@" + json.dumps({"ok": True, "qa_pass": qa["pass"], "export": exp}))


if __name__ == "__main__":
    run()
