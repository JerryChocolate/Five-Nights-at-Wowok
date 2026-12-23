"""Map the 1991 front badge & rear spec plate via Object coordinates (no secondary UV), rebake BaseColor, and re-export GLB."""
import os
import sys
import json
import bpy

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "crt_monitor")
TEX = os.path.join(ART, "textures_2048")

sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", "blender-texture-baking", "scripts"))
sys.path.insert(0, os.path.join(ROOT, ".agent", "skills", "blender-export-pipelines", "scripts"))
import bake_maps
import export_asset

ob = bpy.data.objects["CRT_Monitor_1991"]

# Exact object-space bounds of the two plates from build.py:
# CX = 0.017, Z_BODY_BOT = -0.168
# Front badge: center (0.085 + 0.017 = 0.102, ..., -0.168 + 0.056 + 0.004 = -0.108), size (0.082, 0.005, 0.022), viewer faces +Y -> flip U
# Rear spec plate: center (0.017, ..., -0.168 + 0.215 - 0.036 = +0.011), size (0.155, 0.005, 0.032), viewer faces -Y -> normal U
plates = [
    ("M_BadgePlate_1991", "T_Badge_WV1491.png", 0.102 - 0.041, 0.102 + 0.041, -0.108 - 0.011, -0.108 + 0.011, True),
    ("M_SpecPlate_1991", "T_Spec_Nov12_1991.png", 0.017 - 0.0775, 0.017 + 0.0775, 0.011 - 0.016, 0.011 + 0.016, False),
]

for mname, fname, x0, x1, z0, z1, flip_u in plates:
    mat = bpy.data.materials.get(mname)
    if not mat:
        continue
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    # Remove old UV/image nodes
    for n in list(nt.nodes):
        if n.type in ("UVMAP", "TEX_IMAGE", "TEX_COORD", "SEPXYZ", "COMBXYZ", "MAP_RANGE"):
            nt.nodes.remove(n)

    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    mr_u = nt.nodes.new("ShaderNodeMapRange")
    mr_u.inputs["From Min"].default_value = x1 if flip_u else x0
    mr_u.inputs["From Max"].default_value = x0 if flip_u else x1
    mr_u.inputs["To Min"].default_value = 0.0
    mr_u.inputs["To Max"].default_value = 1.0
    mr_v = nt.nodes.new("ShaderNodeMapRange")
    mr_v.inputs["From Min"].default_value = z0
    mr_v.inputs["From Max"].default_value = z1
    mr_v.inputs["To Min"].default_value = 0.0
    mr_v.inputs["To Max"].default_value = 1.0
    comb = nt.nodes.new("ShaderNodeCombineXYZ")
    tex = nt.nodes.new("ShaderNodeTexImage")
    img = bpy.data.images.load(os.path.join(TEX, fname), check_existing=False)
    img.colorspace_settings.name = "sRGB"
    tex.image = img
    tex.extension = "EXTEND"

    nt.links.new(tc.outputs["Object"], sep.inputs["Vector"])
    nt.links.new(sep.outputs["X"], mr_u.inputs["Value"])
    nt.links.new(sep.outputs["Z"], mr_v.inputs["Value"])
    nt.links.new(mr_u.outputs["Result"], comb.inputs["X"])
    nt.links.new(mr_v.outputs["Result"], comb.inputs["Y"])
    nt.links.new(comb.outputs["Vector"], tex.inputs["Vector"])
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])

# Re-bake BaseColor
bake_maps.run(
    low=ob.name,
    maps=["basecolor"],
    res=2048,
    samples=4,
    margin_px=8,
    pack_orm=False,
    out=TEX,
    name="CRTMonitor_1991",
    device="CPU",
)

# Update crt_monitor_baked.blend and re-export GLB
baked_blend = os.path.join(ART, "crt_monitor_baked.blend")
bpy.ops.wm.open_mainfile(filepath=baked_blend)
bc_path = os.path.join(TEX, "T_CRTMonitor_1991_BC.png")
for img in bpy.data.images:
    if "CRTMonitor_1991_BC" in img.name or (img.filepath and "CRTMonitor_1991_BC" in img.filepath):
        if img.packed_file:
            img.unpack(method="REMOVE")
        img.filepath = bc_path
        img.reload()
        img.colorspace_settings.name = "sRGB"
        img.pack()

bpy.ops.wm.save_as_mainfile(filepath=baked_blend)
exp = export_asset.run(
    preset="godot",
    objects=["CRT_Monitor_1991"],
    out=os.path.join(ROOT, "godot", "assets", "models", "crt_monitor.glb"),
)
print("@@JSON@@" + json.dumps(exp))
