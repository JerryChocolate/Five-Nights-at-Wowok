import bpy
import os
import sys
import json
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "planters")
os.makedirs(ART, exist_ok=True)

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
import export_asset


def build_marble_shader(mat, base_col, vein_col, roughness=0.30, damp_bottom=True):
    """Realistic veined architectural marble with AO crevice grime, subtle floor dampness, and roughness breakup."""
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    tc = nt.nodes.new("ShaderNodeTexCoord")
    geom = nt.nodes.new("ShaderNodeNewGeometry")
    sep_pos = nt.nodes.new("ShaderNodeSeparateXYZ")
    sep_nor = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(geom.outputs["Position"], sep_pos.inputs["Vector"])
    nt.links.new(geom.outputs["Normal"], sep_nor.inputs["Vector"])

    # Distorted diagonal marble veins
    wave = nt.nodes.new("ShaderNodeTexWave")
    wave.wave_type = "BANDS"
    wave.bands_direction = "DIAGONAL"
    wave.inputs["Scale"].default_value = 2.6
    wave.inputs["Distortion"].default_value = 9.5
    wave.inputs["Detail"].default_value = 5.0
    wave.inputs["Detail Scale"].default_value = 2.0
    nt.links.new(tc.outputs["Object"], wave.inputs["Vector"])

    vein_ramp = nt.nodes.new("ShaderNodeValToRGB")
    vein_ramp.color_ramp.elements[0].position = 0.20
    vein_ramp.color_ramp.elements[0].color = (*base_col, 1.0)
    vein_ramp.color_ramp.elements[1].position = 0.85
    vein_ramp.color_ramp.elements[1].color = (*vein_col, 1.0)
    nt.links.new(wave.outputs["Fac"], vein_ramp.inputs["Fac"])
    cur_col = vein_ramp.outputs["Color"]

    n_fine = nt.nodes.new("ShaderNodeTexNoise")
    n_fine.inputs["Scale"].default_value = 18.0
    n_fine.inputs["Detail"].default_value = 5.0
    nt.links.new(tc.outputs["Object"], n_fine.inputs["Vector"])

    # AO crevice grime
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = 6
    ao.inputs["Distance"].default_value = 0.14
    ao_ramp = nt.nodes.new("ShaderNodeValToRGB")
    ao_ramp.color_ramp.elements[0].position = 0.25
    ao_ramp.color_ramp.elements[0].color = (0.45, 0.43, 0.40, 1.0)
    ao_ramp.color_ramp.elements[1].position = 0.90
    ao_ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(ao.outputs["AO"], ao_ramp.inputs["Fac"])

    mix_ao = nt.nodes.new("ShaderNodeMix")
    mix_ao.data_type = "RGBA"
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Factor"].default_value = 0.65
    nt.links.new(cur_col, mix_ao.inputs["A"])
    nt.links.new(ao_ramp.outputs["Color"], mix_ao.inputs["B"])
    cur_col = mix_ao.outputs["Result"]

    # Subtle floor water-stain / damp darkening near Z < 0.22m
    if damp_bottom:
        z_mask = nt.nodes.new("ShaderNodeMapRange")
        z_mask.inputs["From Min"].default_value = 0.0
        z_mask.inputs["From Max"].default_value = 0.24
        z_mask.inputs["To Min"].default_value = 0.32
        z_mask.inputs["To Max"].default_value = 0.0
        nt.links.new(sep_pos.outputs["Z"], z_mask.inputs["Value"])

        damp_mul = nt.nodes.new("ShaderNodeMath")
        damp_mul.operation = "MULTIPLY"
        nt.links.new(z_mask.outputs["Result"], damp_mul.inputs[0])
        nt.links.new(n_fine.outputs["Fac"], damp_mul.inputs[1])

        mix_damp = nt.nodes.new("ShaderNodeMix")
        mix_damp.data_type = "RGBA"
        mix_damp.inputs["B"].default_value = (0.14, 0.13, 0.10, 1.0)
        nt.links.new(damp_mul.outputs["Value"], mix_damp.inputs["Factor"])
        nt.links.new(cur_col, mix_damp.inputs["A"])
        cur_col = mix_damp.outputs["Result"]

    nt.links.new(cur_col, bs.inputs["Base Color"])
    bs.inputs["Metallic"].default_value = 0.0

    # Aged marble roughness breakup
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["From Min"].default_value = 0.25
    r_map.inputs["From Max"].default_value = 0.78
    r_map.inputs["To Min"].default_value = max(0.16, roughness - 0.10)
    r_map.inputs["To Max"].default_value = min(0.68, roughness + 0.18)
    nt.links.new(n_fine.outputs["Fac"], r_map.inputs["Value"])
    nt.links.new(r_map.outputs["Result"], bs.inputs["Roughness"])

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.06
    bump.inputs["Distance"].default_value = 0.0008
    nt.links.new(n_fine.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bs.inputs["Normal"])


def build_organic_shader(mat, col_a, col_b, metallic=0.0, rough_min=0.35, rough_max=0.55,
                         noise_scale=12.0, bump_str=0.14, ao_factor=0.65, patina=False):
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])

    tc = nt.nodes.new("ShaderNodeTexCoord")
    n = nt.nodes.new("ShaderNodeTexNoise")
    n.inputs["Scale"].default_value = noise_scale
    n.inputs["Detail"].default_value = 5.0
    n.inputs["Roughness"].default_value = 0.62
    nt.links.new(tc.outputs["Object"], n.inputs["Vector"])

    mix_c = nt.nodes.new("ShaderNodeMix")
    mix_c.data_type = "RGBA"
    mix_c.inputs["A"].default_value = (*col_a, 1.0)
    mix_c.inputs["B"].default_value = (*col_b, 1.0)
    nt.links.new(n.outputs["Fac"], mix_c.inputs["Factor"])

    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = 6
    ao.inputs["Distance"].default_value = 0.16
    ao_ramp = nt.nodes.new("ShaderNodeValToRGB")
    ao_ramp.color_ramp.elements[0].position = 0.20
    ao_ramp.color_ramp.elements[0].color = (0.35, 0.34, 0.28, 1.0) if not patina else (0.18, 0.22, 0.14, 1.0)
    ao_ramp.color_ramp.elements[1].position = 0.90
    ao_ramp.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)
    nt.links.new(ao.outputs["AO"], ao_ramp.inputs["Fac"])

    mix_ao = nt.nodes.new("ShaderNodeMix")
    mix_ao.data_type = "RGBA"
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Factor"].default_value = ao_factor
    nt.links.new(mix_c.outputs["Result"], mix_ao.inputs["A"])
    nt.links.new(ao_ramp.outputs["Color"], mix_ao.inputs["B"])
    nt.links.new(mix_ao.outputs["Result"], bs.inputs["Base Color"])

    bs.inputs["Metallic"].default_value = metallic

    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["From Min"].default_value = 0.25
    r_map.inputs["From Max"].default_value = 0.78
    r_map.inputs["To Min"].default_value = rough_min
    r_map.inputs["To Max"].default_value = rough_max
    nt.links.new(n.outputs["Fac"], r_map.inputs["Value"])
    nt.links.new(r_map.outputs["Result"], bs.inputs["Roughness"])

    if bump_str > 0.0:
        bump = nt.nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = bump_str
        bump.inputs["Distance"].default_value = 0.0012
        nt.links.new(n.outputs["Fac"], bump.inputs["Height"])
        nt.links.new(bump.outputs["Normal"], bs.inputs["Normal"])


def apply_all_materials():
    m = bpy.data.materials.get("M_MarbleCream")
    if m:
        build_marble_shader(m, (0.72, 0.67, 0.58), (0.46, 0.42, 0.35), roughness=0.34, damp_bottom=True)
    m = bpy.data.materials.get("M_MarbleDarkGreen")
    if m:
        build_marble_shader(m, (0.07, 0.12, 0.09), (0.18, 0.26, 0.20), roughness=0.28, damp_bottom=True)
    m = bpy.data.materials.get("M_BrassPatina")
    if m:
        build_organic_shader(m, (0.58, 0.44, 0.18), (0.36, 0.28, 0.12), metallic=0.84,
                             rough_min=0.30, rough_max=0.54, noise_scale=22.0, bump_str=0.08, ao_factor=0.72, patina=True)
    m = bpy.data.materials.get("M_SoilDark")
    if m:
        build_organic_shader(m, (0.07, 0.052, 0.038), (0.12, 0.09, 0.065), metallic=0.0,
                             rough_min=0.84, rough_max=0.96, noise_scale=48.0, bump_str=0.32, ao_factor=0.75)
    m = bpy.data.materials.get("M_RiverPebble")
    if m:
        build_organic_shader(m, (0.28, 0.27, 0.25), (0.52, 0.49, 0.43), metallic=0.0,
                             rough_min=0.52, rough_max=0.74, noise_scale=16.0, bump_str=0.14, ao_factor=0.65)
    m = bpy.data.materials.get("M_FoliageDeep")
    if m:
        build_organic_shader(m, (0.055, 0.18, 0.06), (0.10, 0.26, 0.08), metallic=0.0,
                             rough_min=0.32, rough_max=0.52, noise_scale=18.0, bump_str=0.10, ao_factor=0.65)
    m = bpy.data.materials.get("M_FoliageBright")
    if m:
        build_organic_shader(m, (0.12, 0.29, 0.08), (0.22, 0.38, 0.11), metallic=0.0,
                             rough_min=0.30, rough_max=0.48, noise_scale=18.0, bump_str=0.10, ao_factor=0.60)
    m = bpy.data.materials.get("M_WoodBark")
    if m:
        build_organic_shader(m, (0.18, 0.12, 0.075), (0.28, 0.20, 0.13), metallic=0.0,
                             rough_min=0.76, rough_max=0.92, noise_scale=28.0, bump_str=0.28, ao_factor=0.75)
    m = bpy.data.materials.get("M_DryLeaf")
    if m:
        build_organic_shader(m, (0.34, 0.24, 0.09), (0.22, 0.14, 0.06), metallic=0.0,
                             rough_min=0.70, rough_max=0.88, noise_scale=24.0, bump_str=0.16, ao_factor=0.70)
    m = bpy.data.materials.get("M_UplightGlow")
    if m:
        nt = m.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bs.inputs["Base Color"].default_value = (1.0, 0.86, 0.54, 1.0)
        bs.inputs["Roughness"].default_value = 0.2
        bs.inputs["Emission Color"].default_value = (1.0, 0.82, 0.45, 1.0)
        bs.inputs["Emission Strength"].default_value = 1.0
        nt.links.new(bs.outputs["BSDF"], out.inputs["Surface"])


def render_preview(ob_name, out_path):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = True
    scene.render.resolution_x = 640
    scene.render.resolution_y = 640
    scene.render.image_settings.file_format = "PNG"

    world = bpy.data.worlds.new("PlanterPreviewWorld")
    scene.world = world
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs["Color"].default_value = (0.02, 0.025, 0.028, 1.0)
    bg.inputs["Strength"].default_value = 0.75

    cam_data = bpy.data.cameras.new("PreviewCam")
    cam_data.lens = 40.0
    cam_ob = bpy.data.objects.new("PreviewCam", cam_data)
    scene.collection.objects.link(cam_ob)
    cam_ob.location = (3.3, -3.3, 2.25)
    cam_ob.rotation_euler = (Vector((0, 0, 1.25)) - cam_ob.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam_ob

    key_data = bpy.data.lights.new("Key", type="AREA")
    key_data.energy = 260.0
    key_data.size = 1.4
    key_data.color = (1.0, 0.94, 0.85)
    key_ob = bpy.data.objects.new("Key", key_data)
    scene.collection.objects.link(key_ob)
    key_ob.location = (2.8, -2.6, 3.6)
    key_ob.rotation_euler = (Vector((0, 0, 1.1)) - key_ob.location).to_track_quat("-Z", "Y").to_euler()

    rim_data = bpy.data.lights.new("Rim", type="AREA")
    rim_data.energy = 140.0
    rim_data.size = 1.6
    rim_data.color = (0.74, 0.88, 1.0)
    rim_ob = bpy.data.objects.new("Rim", rim_data)
    scene.collection.objects.link(rim_ob)
    rim_ob.location = (-2.8, 2.4, 3.4)
    rim_ob.rotation_euler = (Vector((0, 0, 1.1)) - rim_ob.location).to_track_quat("-Z", "Y").to_euler()

    scene.render.filepath = out_path
    bpy.ops.render.render(write_still=True)

    for ob in (cam_ob, key_ob, rim_ob):
        bpy.data.objects.remove(ob, do_unlink=True)
    bpy.data.worlds.remove(world, do_unlink=True)


VARIANTS = [
    ("planter_palm", "Planter_Palm"),
    ("planter_sansevieria", "Planter_Sansevieria"),
    ("planter_ficus", "Planter_Ficus"),
    ("planter_philodendron", "Planter_Philodendron"),
]


def run():
    summary = []
    for slug, obj_name in VARIANTS:
        bpy.ops.wm.open_mainfile(filepath=os.path.join(ART, f"{slug}_base.blend"))
        ob = bpy.data.objects[obj_name]
        tex_dir = os.path.join(ART, f"tex_{slug}")
        os.makedirs(tex_dir, exist_ok=True)

        apply_all_materials()
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, f"{slug}_procedural.blend"))

        # Bake 2K PBR maps (BC, N, ORM, E)
        bake_maps.run(
            low=obj_name,
            maps=["basecolor", "normal", "ao", "roughness", "metallic", "emit"],
            res=2048,
            samples=4,
            margin_px=8,
            pack_orm=True,
            out=tex_dir,
            name=obj_name,
            device="CPU",
        )

        # Wire single baked PBR material + subtle warm uplight emission
        pbr_paths = [os.path.join(tex_dir, f"T_{obj_name}_{s}.png") for s in ("BC", "N", "ORM")]
        mat_name = f"M_{obj_name}_Baked"
        build_pbr_material.run(name=mat_name, textures=pbr_paths, objects=[obj_name])

        mat_baked = bpy.data.materials[mat_name]
        nt = mat_baked.node_tree
        bs = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
        e_path = os.path.join(tex_dir, f"T_{obj_name}_E.png")
        img_e = bpy.data.images.load(e_path, check_existing=True)
        img_e.colorspace_settings.name = "sRGB"
        tex_e = nt.nodes.new("ShaderNodeTexImage")
        tex_e.image = img_e
        nt.links.new(tex_e.outputs["Color"], bs.inputs["Emission Color"])
        bs.inputs["Emission Strength"].default_value = 2.6

        ob.data.materials.clear()
        ob.data.materials.append(mat_baked)
        for poly in ob.data.polygons:
            poly.material_index = 0

        for img in bpy.data.images:
            if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
                img.pack()

        qa = qa_check.run(objects=[obj_name], profile="game")
        with open(os.path.join(ART, f"qa_{slug}.json"), "w") as f:
            json.dump(qa, f, indent=2, default=str)

        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, f"{slug}_baked.blend"))

        prev_path = os.path.join(ART, f"preview_{slug}.png")
        render_preview(obj_name, prev_path)

        if not qa["pass"]:
            raise RuntimeError(f"QA failed for {slug}: {qa['errors']}")

        glb_out = os.path.join(ROOT, "godot", "assets", "models", f"{slug}.glb")
        exp = export_asset.run(preset="godot", objects=[obj_name], out=glb_out)
        summary.append({
            "slug": slug,
            "qa_pass": qa["pass"],
            "tris": exp["files"][0]["summary"]["tris"],
            "kb": exp["files"][0]["kb"],
            "preview": prev_path,
            "glb": glb_out,
        })
        print(f"DONE {slug}: {summary[-1]}", flush=True)

    print("@@JSON@@" + json.dumps({"ok": True, "variants": summary}))


if __name__ == "__main__":
    run()
