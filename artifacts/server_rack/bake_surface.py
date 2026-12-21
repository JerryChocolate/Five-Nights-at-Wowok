import bpy
import os
import sys
import json
import math
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "server_rack")
TEX = os.path.join(ART, "textures_2048")
os.makedirs(TEX, exist_ok=True)

for sub in (
    "blender-core",
    "blender-texturing",
    "blender-texture-baking",
    "blender-pbr-materials",
    "blender-asset-qa",
    "blender-export-pipelines",
):
    sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", sub, "scripts"))

import smart_material
import bake_maps
import build_pbr_material
import qa_check
import review_shots
import export_asset


def build_dusty_acrylic_textures(out_dir):
    """Create 512x512 smoked dusty acrylic RGBA basecolor+alpha and roughness maps."""
    res = 512
    rng = np.random.default_rng(1998)
    y, x = np.mgrid[0:res, 0:res] / float(res - 1)

    # Edge dust vignette (more dust near gasket edges & lower half)
    edge_x = np.abs(x - 0.5) * 2.0
    edge_y = np.abs(y - 0.5) * 2.0
    edge = np.clip(np.maximum(edge_x, edge_y) ** 2.6, 0.0, 1.0)
    low_dust = np.clip((1.0 - y) ** 2.2, 0.0, 1.0) * 0.35

    # Multi-frequency smooth dust clouds via block interpolation
    dust = np.zeros((res, res), dtype=np.float32)
    for grid, amp in ((8, 0.45), (24, 0.32), (64, 0.23)):
        coarse = rng.random((grid, grid), dtype=np.float32)
        cy = np.linspace(0, grid - 1, res)
        cx = np.linspace(0, grid - 1, res)
        yi = np.floor(cy).astype(int)
        xi = np.floor(cx).astype(int)
        yf = (cy - yi)[:, None]
        xf = (cx - xi)[None, :]
        yi1 = np.minimum(yi + 1, grid - 1)
        xi1 = np.minimum(xi + 1, grid - 1)
        top = coarse[yi[:, None], xi[None, :]] * (1 - xf) + coarse[yi[:, None], xi1[None, :]] * xf
        bot = coarse[yi1[:, None], xi[None, :]] * (1 - xf) + coarse[yi1[:, None], xi1[None, :]] * xf
        dust += (top * (1 - yf) + bot * yf) * amp

    # Fine dust speckles
    specks = (rng.random((res, res)) > 0.992).astype(np.float32) * 0.28
    dust_mask = np.clip(dust * 0.55 + edge * 0.42 + low_dust * 0.25 + specks, 0.0, 1.0)

    # Smoked dark blue-grey glass tinted warmer where dust settles
    r = 0.07 + dust_mask * 0.20
    g = 0.09 + dust_mask * 0.19
    b = 0.10 + dust_mask * 0.17
    # Alpha: 0.12 in clean center -> 0.38 at dusty edges so interior servers & LEDs stay sharp
    a = np.clip(0.12 + dust_mask * 0.26, 0.10, 0.42)

    rgba = np.stack([r, g, b, a], axis=-1).astype(np.float32)
    bc_path = os.path.join(out_dir, "T_ServerRack_Glass_BC.png")
    img_bc = bpy.data.images.new("T_ServerRack_Glass_BC", res, res, alpha=True)
    img_bc.pixels.foreach_set(rgba.ravel())
    img_bc.filepath_raw = bc_path
    img_bc.file_format = "PNG"
    img_bc.save()

    # Roughness: 0.14 clean acrylic -> 0.42 dusty spots
    rough = np.clip(0.14 + dust_mask * 0.28, 0.12, 0.48)
    r_rgba = np.stack([rough, rough, rough, np.ones_like(rough)], axis=-1).astype(np.float32)
    r_path = os.path.join(out_dir, "T_ServerRack_Glass_R.png")
    img_r = bpy.data.images.new("T_ServerRack_Glass_R", res, res, alpha=False, is_data=True)
    img_r.colorspace_settings.name = "Non-Color"
    img_r.pixels.foreach_set(r_rgba.ravel())
    img_r.filepath_raw = r_path
    img_r.file_format = "PNG"
    img_r.save()

    return bc_path, r_path


def render_lookdev_preview(out_path):
    """Render a lit Cycles 3/4 preview showing dusty glass, interior servers, and glowing LEDs."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 32
    scene.cycles.use_denoising = True
    scene.render.resolution_x = 768
    scene.render.resolution_y = 1024
    scene.render.image_settings.file_format = "PNG"

    # Dark moody server-room world
    world = bpy.data.worlds.new("LookdevWorld")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.015, 0.020, 0.025, 1.0)
    bg.inputs["Strength"].default_value = 0.6

    # Camera looking at front-3/4 (-Y is front)
    cam_data = bpy.data.cameras.new("PreviewCam")
    cam_data.lens = 42.0
    cam_ob = bpy.data.objects.new("PreviewCam", cam_data)
    scene.collection.objects.link(cam_ob)
    cam_ob.location = (1.35, -2.55, 1.42)
    from mathutils import Vector
    direction = Vector((0.0, 0.0, 1.08)) - cam_ob.location
    cam_ob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_ob

    # Warm flashlight-like key light from front-left + cool overhead rim
    key_data = bpy.data.lights.new("KeyFlashlight", type="AREA")
    key_data.energy = 110.0
    key_data.size = 0.7
    key_data.color = (1.0, 0.94, 0.85)
    key_ob = bpy.data.objects.new("KeyFlashlight", key_data)
    scene.collection.objects.link(key_ob)
    key_ob.location = (-1.1, -2.2, 1.75)
    key_ob.rotation_euler = (Vector((0.0, 0.0, 1.1)) - key_ob.location).to_track_quat("-Z", "Y").to_euler()

    rim_data = bpy.data.lights.new("TopCool", type="AREA")
    rim_data.energy = 65.0
    rim_data.size = 1.2
    rim_data.color = (0.72, 0.88, 1.0)
    rim_ob = bpy.data.objects.new("TopCool", rim_data)
    scene.collection.objects.link(rim_ob)
    rim_ob.location = (1.2, -0.6, 3.1)
    rim_ob.rotation_euler = (Vector((0.0, 0.0, 1.2)) - rim_ob.location).to_track_quat("-Z", "Y").to_euler()

    scene.render.filepath = out_path
    bpy.ops.render.render(write_still=True)

    # Clean up temporary preview rig so saved .blend stays clean
    for ob in (cam_ob, key_ob, rim_ob):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.worlds.remove(world, do_unlink=True)


def build_realistic_weathering(mat, base_col, metallic, roughness, allow_rust=True, dust_amt=0.18, grain=0.12):
    """Build a clean, realistic 1998 industrial shader (AO grime, top dust, bottom-only light rust, micro-grain)."""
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

    # Macro & micro noise in object space
    n_macro = nt.nodes.new("ShaderNodeTexNoise")
    n_macro.inputs["Scale"].default_value = 4.5
    n_macro.inputs["Detail"].default_value = 5.0
    n_macro.inputs["Roughness"].default_value = 0.62
    nt.links.new(tex_coord.outputs["Object"], n_macro.inputs["Vector"])

    n_fine = nt.nodes.new("ShaderNodeTexNoise")
    n_fine.inputs["Scale"].default_value = 28.0
    n_fine.inputs["Detail"].default_value = 6.0
    n_fine.inputs["Roughness"].default_value = 0.65
    nt.links.new(tex_coord.outputs["Object"], n_fine.inputs["Vector"])

    # Ambient Occlusion for realistic crevice grime
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = 8
    ao.inputs["Distance"].default_value = 0.12
    ao.inputs["Color"].default_value = (*base_col, 1.0)

    # Subtle macro color variation (+/- 10%) so flat painted steel isn't sterile
    var_col = tuple(max(0.0, c * 0.84) for c in base_col)
    mix_var = nt.nodes.new("ShaderNodeMix")
    mix_var.data_type = "RGBA"
    mix_var.inputs["A"].default_value = (*base_col, 1.0)
    mix_var.inputs["B"].default_value = (*var_col, 1.0)
    nt.links.new(n_macro.outputs["Fac"], mix_var.inputs["Factor"])

    # Multiply AO crevice grime
    ao_ramp = nt.nodes.new("ShaderNodeValToRGB")
    ao_ramp.color_ramp.elements[0].position = 0.25
    ao_ramp.color_ramp.elements[0].color = (0.48, 0.46, 0.44, 1.0)
    ao_ramp.color_ramp.elements[1].position = 0.92
    ao_ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(ao.outputs["AO"], ao_ramp.inputs["Fac"])

    mix_ao = nt.nodes.new("ShaderNodeMix")
    mix_ao.data_type = "RGBA"
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Factor"].default_value = 0.72
    nt.links.new(mix_var.outputs["Result"], mix_ao.inputs["A"])
    nt.links.new(ao_ramp.outputs["Color"], mix_ao.inputs["B"])

    cur_col = mix_ao.outputs["Result"]

    # Upward-facing dust (Normal.Z > 0.55) modulated by fine noise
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
    mix_dust.inputs["B"].default_value = (0.34, 0.32, 0.28, 1.0)
    nt.links.new(dust_mul.outputs["Value"], mix_dust.inputs["Factor"])
    nt.links.new(cur_col, mix_dust.inputs["A"])
    cur_col = mix_dust.outputs["Result"]

    # Light bottom-only rust (Position.Z < 0.32m) for steel parts
    if allow_rust:
        z_mask = nt.nodes.new("ShaderNodeMapRange")
        z_mask.inputs["From Min"].default_value = 0.02
        z_mask.inputs["From Max"].default_value = 0.32
        z_mask.inputs["To Min"].default_value = 1.0
        z_mask.inputs["To Max"].default_value = 0.0
        nt.links.new(sep_pos.outputs["Z"], z_mask.inputs["Value"])

        rust_noise = nt.nodes.new("ShaderNodeValToRGB")
        rust_noise.color_ramp.elements[0].position = 0.56
        rust_noise.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
        rust_noise.color_ramp.elements[1].position = 0.78
        rust_noise.color_ramp.elements[1].color = (0.55, 0.55, 0.55, 1.0)
        nt.links.new(n_fine.outputs["Fac"], rust_noise.inputs["Fac"])

        rust_fac = nt.nodes.new("ShaderNodeMath")
        rust_fac.operation = "MULTIPLY"
        nt.links.new(z_mask.outputs["Result"], rust_fac.inputs[0])
        nt.links.new(rust_noise.outputs["Color"], rust_fac.inputs[1])

        mix_rust = nt.nodes.new("ShaderNodeMix")
        mix_rust.data_type = "RGBA"
        mix_rust.inputs["B"].default_value = (0.24, 0.11, 0.055, 1.0)  # Dark realistic iron oxide
        nt.links.new(rust_fac.outputs["Value"], mix_rust.inputs["Factor"])
        nt.links.new(cur_col, mix_rust.inputs["A"])
        cur_col = mix_rust.outputs["Result"]

        # Reduce metallic slightly where rust occurs
        rust_met = nt.nodes.new("ShaderNodeMix")
        rust_met.data_type = "FLOAT"
        rust_met.inputs["A"].default_value = metallic
        rust_met.inputs["B"].default_value = 0.05
        nt.links.new(rust_fac.outputs["Value"], rust_met.inputs["Factor"])
        nt.links.new(rust_met.outputs["Result"], bs.inputs["Metallic"])
    else:
        bs.inputs["Metallic"].default_value = metallic

    nt.links.new(cur_col, bs.inputs["Base Color"])

    # Roughness variation (subtle scuffs + dusty higher roughness)
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["From Min"].default_value = 0.25
    r_map.inputs["From Max"].default_value = 0.78
    r_map.inputs["To Min"].default_value = max(0.08, roughness - 0.10)
    r_map.inputs["To Max"].default_value = min(0.95, roughness + 0.14)
    nt.links.new(n_macro.outputs["Fac"], r_map.inputs["Value"])

    r_dust = nt.nodes.new("ShaderNodeMath")
    r_dust.operation = "ADD"
    r_dust.use_clamp = True
    nt.links.new(r_map.outputs["Result"], r_dust.inputs[0])
    nt.links.new(dust_mul.outputs["Value"], r_dust.inputs[1])
    nt.links.new(r_dust.outputs["Value"], bs.inputs["Roughness"])

    # Fine powder-coat / metal micro-grain bump
    if grain > 0.0:
        n_grain = nt.nodes.new("ShaderNodeTexNoise")
        n_grain.inputs["Scale"].default_value = 160.0
        n_grain.inputs["Detail"].default_value = 3.0
        nt.links.new(tex_coord.outputs["Object"], n_grain.inputs["Vector"])
        bump = nt.nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = grain
        bump.inputs["Distance"].default_value = 0.0007
        nt.links.new(n_grain.outputs["Fac"], bump.inputs["Height"])
        nt.links.new(bump.outputs["Normal"], bs.inputs["Normal"])


def run():
    body = bpy.data.objects["ServerRack_Body"]
    glass = bpy.data.objects["ServerRack_Glass"]

    # Clean, realistic 1998 industrial materials (no heavy blotchy rust)
    mat_specs = {
        "M_CabinetSteel": ((0.13, 0.15, 0.17), 0.36, 0.50, True, 0.24, 0.13),
        "M_CabinetDark": ((0.075, 0.085, 0.095), 0.30, 0.56, True, 0.20, 0.10),
        "M_BeigeChassis": ((0.60, 0.55, 0.45), 0.04, 0.54, False, 0.16, 0.07),
        "M_ServerDarkGrey": ((0.19, 0.21, 0.24), 0.42, 0.46, False, 0.14, 0.09),
        "M_BareMetal": ((0.52, 0.55, 0.58), 0.86, 0.34, True, 0.10, 0.05),
        "M_DarkRubber": ((0.045, 0.045, 0.05), 0.0, 0.82, False, 0.14, 0.04),
        "M_CableBlue": ((0.14, 0.26, 0.44), 0.0, 0.60, False, 0.10, 0.0),
        "M_CableYellow": ((0.68, 0.56, 0.22), 0.0, 0.60, False, 0.10, 0.0),
        "M_AssetLabel": ((0.74, 0.70, 0.58), 0.04, 0.64, False, 0.10, 0.0),
    }
    for mname, (col, met, rgh, rust, dust, grain) in mat_specs.items():
        mat = bpy.data.materials.get(mname)
        if mat:
            build_realistic_weathering(mat, col, met, rgh, allow_rust=rust, dust_amt=dust, grain=grain)

    # Pure emissive LED materials (strength 1.0 for clean PNG bake -> boosted to 3.8 on baked material)
    led_specs = {
        "M_LED_Green": ((0.12, 0.95, 0.25), (0.10, 1.0, 0.22)),
        "M_LED_Amber": ((1.0, 0.62, 0.08), (1.0, 0.55, 0.05)),
        "M_LED_Red": ((0.95, 0.10, 0.08), (1.0, 0.08, 0.06)),
        "M_LED_Cyan": ((0.12, 0.85, 0.98), (0.10, 0.88, 1.0)),
    }
    for lname, (bc, em) in led_specs.items():
        mat = bpy.data.materials.get(lname)
        if not mat:
            continue
        nt = mat.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bs.inputs["Base Color"].default_value = (*bc, 1.0)
        bs.inputs["Roughness"].default_value = 0.2
        bs.inputs["Emission Color"].default_value = (*em, 1.0)
        bs.inputs["Emission Strength"].default_value = 1.0
        nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "server_rack_procedural.blend"))

    # 2. Bake 2K PBR maps (BC, N, ORM, E) for ServerRack_Body
    report = bake_maps.run(
        low=body.name,
        maps=["basecolor", "normal", "ao", "roughness", "metallic", "emit"],
        res=2048,
        samples=8,
        margin_px=8,
        pack_orm=True,
        out=TEX,
        name="ServerRack",
        device="CPU",
    )
    print("BAKE", json.dumps(report), flush=True)

    # 3. Wire single baked PBR material + Emissive LED map onto ServerRack_Body
    pbr_paths = [os.path.join(TEX, f"T_ServerRack_{s}.png") for s in ("BC", "N", "ORM")]
    pbr = build_pbr_material.run(name="M_ServerRack_Baked", textures=pbr_paths, objects=[body.name])
    print("PBR", json.dumps(pbr), flush=True)

    mat_baked = bpy.data.materials["M_ServerRack_Baked"]
    nt = mat_baked.node_tree
    bs = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    e_path = os.path.join(TEX, "T_ServerRack_E.png")
    img_e = bpy.data.images.load(e_path, check_existing=True)
    img_e.colorspace_settings.name = "sRGB"
    tex_e = nt.nodes.new("ShaderNodeTexImage")
    tex_e.image = img_e
    nt.links.new(tex_e.outputs["Color"], bs.inputs["Emission Color"])
    bs.inputs["Emission Strength"].default_value = 3.8

    body.data.materials.clear()
    body.data.materials.append(mat_baked)
    for poly in body.data.polygons:
        poly.material_index = 0

    # 4. Build & wire dusty smoked acrylic glass material onto ServerRack_Glass
    glass_bc, glass_r = build_dusty_acrylic_textures(TEX)
    mat_glass = bpy.data.materials.get("M_ServerRack_AcrylicGlass") or bpy.data.materials.new("M_ServerRack_AcrylicGlass")
    nt_g = mat_glass.node_tree
    nt_g.nodes.clear()
    out_g = nt_g.nodes.new("ShaderNodeOutputMaterial")
    bs_g = nt_g.nodes.new("ShaderNodeBsdfPrincipled")
    bs_g.inputs["Metallic"].default_value = 0.05
    bs_g.inputs["IOR"].default_value = 1.49

    img_gbc = bpy.data.images.load(glass_bc, check_existing=True)
    img_gbc.colorspace_settings.name = "sRGB"
    t_gbc = nt_g.nodes.new("ShaderNodeTexImage")
    t_gbc.image = img_gbc
    nt_g.links.new(t_gbc.outputs["Color"], bs_g.inputs["Base Color"])
    nt_g.links.new(t_gbc.outputs["Alpha"], bs_g.inputs["Alpha"])

    img_gr = bpy.data.images.load(glass_r, check_existing=True)
    img_gr.colorspace_settings.name = "Non-Color"
    t_gr = nt_g.nodes.new("ShaderNodeTexImage")
    t_gr.image = img_gr
    nt_g.links.new(t_gr.outputs["Color"], bs_g.inputs["Roughness"])

    nt_g.links.new(bs_g.outputs["BSDF"], out_g.inputs["Surface"])
    glass.data.materials.clear()
    glass.data.materials.append(mat_glass)
    for poly in glass.data.polygons:
        poly.material_index = 0

    # Pack all baked images
    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
            img.pack()

    # 5. Run QA on the final baked asset
    qa = qa_check.run(objects=[body.name, glass.name], profile="game")
    with open(os.path.join(ART, "qa_baked.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)
    print("QA", json.dumps({"pass": qa["pass"], "errors": qa["errors"], "warnings": qa["warnings"]}), flush=True)

    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "server_rack_baked.blend"))

    # 6. Render review sheet + Cycles lookdev preview
    review_shots.run(
        objects=[body.name, glass.name],
        out=os.path.join(ART, "review_baked.png"),
        mode="material",
        res=512,
    )
    render_lookdev_preview(os.path.join(ART, "preview_lookdev.png"))

    if not qa["pass"]:
        raise RuntimeError(f"QA failed: {qa['errors']}")

    # 7. Export Godot GLB
    glb_out = os.path.join(ROOT, "godot", "assets", "models", "server_rack.glb")
    exp = export_asset.run(preset="godot", objects=[body.name, glass.name], out=glb_out)
    print("@@JSON@@" + json.dumps({"ok": True, "qa_pass": qa["pass"], "export": exp}))


if __name__ == "__main__":
    run()
