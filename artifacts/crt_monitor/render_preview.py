"""Render front, front-3/4, rear-3/4, and side lookdev views of the 1991 CRT monitor."""
import os
import sys
import json
import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
tag_prefix = argv[0] if argv else "preview"
out_dir = os.path.dirname(os.path.abspath(__file__))

scene = bpy.context.scene
scene.render.engine = "BLENDER_EEVEE"
scene.render.resolution_x = 1024
scene.render.resolution_y = 768
scene.view_settings.view_transform = "AgX"

world = bpy.data.worlds.new("LookdevWorld")
scene.world = world
bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
bg.inputs["Color"].default_value = (0.12, 0.125, 0.14, 1.0)
bg.inputs["Strength"].default_value = 0.75

target = Vector((0.017, 0.01, 0.10))
for name, loc, energy, size in [
    ("Key", (1.2, 1.85, 1.25), 140.0, 1.1),
    ("Fill", (-1.5, 1.45, 0.55), 55.0, 1.4),
    ("Rim", (-0.85, -1.65, 1.35), 110.0, 1.2),
]:
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = energy
    ld.size = size
    lo = bpy.data.objects.new(name, ld)
    scene.collection.objects.link(lo)
    lo.location = loc
    lo.rotation_euler = (target - Vector(loc)).to_track_quat("-Z", "Y").to_euler()

cam_d = bpy.data.cameras.new("LookdevCam")
cam_d.lens = 58.0
cam = bpy.data.objects.new("LookdevCam", cam_d)
scene.collection.objects.link(cam)
scene.camera = cam

views = [
    ("front", (0.017, 1.75, 0.12)),
    ("front_3q", (0.98, 1.55, 0.42)),
    ("rear_3q", (-1.05, -1.50, 0.45)),
]
files = []
for vname, loc in views:
    cam.location = loc
    cam.rotation_euler = (target - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    fpath = os.path.join(out_dir, f"{tag_prefix}_{vname}.png")
    scene.render.filepath = fpath
    bpy.ops.render.render(write_still=True)
    files.append(fpath)

print("@@JSON@@" + json.dumps({"ok": True, "files": files}))
