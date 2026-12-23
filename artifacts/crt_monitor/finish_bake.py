"""Pack ORM from existing 2048 bakes, bake LED emission, wire PBR material, run QA, and render reviews."""
import os
import sys
import json
import numpy as np
import bpy

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "crt_monitor")
TEX = os.path.join(ART, "textures_2048")

for sub in ("blender-pbr-materials", "blender-asset-qa"):
    sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", sub, "scripts"))

import build_pbr_material
import qa_check
import review_shots


def pack_orm_from_files(ao_path, r_path, m_path, out_path):
    ao_img = bpy.data.images.load(ao_path, check_existing=False)
    r_img = bpy.data.images.load(r_path, check_existing=False)
    m_img = bpy.data.images.load(m_path, check_existing=False)
    w, h = ao_img.size
    ao = np.empty(w * h * 4, dtype=np.float32); ao_img.pixels.foreach_get(ao); ao = ao.reshape(h, w, 4)[:, :, 0]
    ro = np.empty(w * h * 4, dtype=np.float32); r_img.pixels.foreach_get(ro); ro = ro.reshape(h, w, 4)[:, :, 0]
    me = np.empty(w * h * 4, dtype=np.float32); m_img.pixels.foreach_get(me); me = me.reshape(h, w, 4)[:, :, 0]

    orm = np.ones((h, w, 4), dtype=np.float32)
    orm[:, :, 0] = ao
    orm[:, :, 1] = ro
    orm[:, :, 2] = me

    out_img = bpy.data.images.new("T_CRTMonitor_1991_ORM", width=w, height=h, alpha=False)
    out_img.colorspace_settings.name = "Non-Color"
    out_img.pixels.foreach_set(orm.ravel())
    out_img.filepath_raw = out_path
    out_img.file_format = "PNG"
    out_img.save()

    for tmp in (ao_img, r_img, m_img, out_img):
        bpy.data.images.remove(tmp)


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
    ob = bpy.data.objects["CRT_Monitor_1991"]

    # 1. Pack ORM from the already-baked 2048 AO, Roughness, Metallic maps
    orm_path = os.path.join(TEX, "T_CRTMonitor_1991_ORM.png")
    pack_orm_from_files(
        os.path.join(TEX, "T_CRTMonitor_1991_AO.png"),
        os.path.join(TEX, "T_CRTMonitor_1991_R.png"),
        os.path.join(TEX, "T_CRTMonitor_1991_M.png"),
        orm_path,
    )

    # 2. Bake 2048 Emissive map for the green 1991 power LED
    em_path = os.path.join(TEX, "T_CRTMonitor_1991_E.png")
    bake_emissive(ob, em_path, res=2048)

    # 3. Wire final engine-ready baked PBR material (single draw call)
    tex_paths = [
        os.path.join(TEX, "T_CRTMonitor_1991_BC.png"),
        os.path.join(TEX, "T_CRTMonitor_1991_N.png"),
        orm_path,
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

    # Clean up unused material slots and temporary label UV layer
    ob.data.materials.clear()
    ob.data.materials.append(mat)
    for poly in ob.data.polygons:
        poly.material_index = 0
    lbl_uv = ob.data.uv_layers.get("UVMap_Label")
    if lbl_uv:
        ob.data.uv_layers.remove(lbl_uv)

    # Pack baked textures into the .blend
    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)):
            img.pack()

    # 4. Run mandatory QA check (profile="game")
    qa = qa_check.run(objects=[ob.name], profile="game")
    with open(os.path.join(ART, "qa_baked.json"), "w") as f:
        json.dump(qa, f, indent=2, default=str)

    # 5. Save baked blend
    baked_blend = os.path.join(ART, "crt_monitor_baked.blend")
    bpy.ops.wm.save_as_mainfile(filepath=baked_blend)

    # 6. Render contact sheet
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
