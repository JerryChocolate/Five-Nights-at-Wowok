"""Build, texture, bake, QA-check, and export a 1991 institutional steel & teak office desk.

Drop-in replacement for godot/assets/models/office_desk.glb:
- Width X: 1.82 m (-0.91 .. +0.91)
- Depth Y: 0.84 m (-0.42 .. +0.42), front/drawers face -Y (glTF +Z)
- Height Z: 0.922 m (0.000 feet bottom .. 0.922 desktop top)
"""
import math
import os
import sys
import json
import bpy
import bmesh
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ART = os.path.join(ROOT, "artifacts", "office_desk_1991")
TEX_DIR = os.path.join(ART, "textures")
os.makedirs(TEX_DIR, exist_ok=True)

SKILLS = os.path.join(ROOT, ".agent", "skills")
sys.path.insert(0, os.path.join(SKILLS, "blender-texturing", "scripts"))
sys.path.insert(0, os.path.join(SKILLS, "blender-asset-qa", "scripts"))
import smart_material
import qa_check
import review_shots

# Dimensions (matching original office_desk.glb)
W = 1.82
D = 0.84
H = 0.922
TOP_THICK = 0.048
TOP_Z0 = H - TOP_THICK  # 0.874
LEG_H = 0.14
PED_W = 0.48
PED_D = 0.74
PED_Z0 = LEG_H
PED_Z1 = TOP_Z0 - 0.004


def make_box_bm(bm, center, size, mat_idx=0, bevel=0.0, segs=2):
    """Create a beveled box inside bmesh with assigned material index."""
    res = bmesh.ops.create_cube(bm, size=1.0)
    verts = res["verts"]
    mat_scale = Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    mat_trans = Matrix.Translation(center)
    bmesh.ops.transform(bm, matrix=mat_trans @ mat_scale, verts=verts)
    faces = list({f for v in verts for f in v.link_faces})
    for f in faces:
        f.material_index = mat_idx
        f.smooth = True
    if bevel > 0.0:
        edges = list({e for f in faces for e in f.edges})
        bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=bevel,
            offset_type='OFFSET',
            segments=segs,
            profile=0.5,
            affect='EDGES',
            clamp_overlap=True,
        )
    return faces


def make_cyl_bm(bm, center, radius, depth, segs=16, axis='Z', mat_idx=0):
    res = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=True,
        segments=segs,
        radius1=radius,
        radius2=radius,
        depth=depth,
    )
    verts = res["verts"]
    rot = Matrix.Identity(4)
    if axis == 'X':
        rot = Matrix.Rotation(math.pi * 0.5, 4, 'Y')
    elif axis == 'Y':
        rot = Matrix.Rotation(math.pi * 0.5, 4, 'X')
    bmesh.ops.transform(bm, matrix=Matrix.Translation(center) @ rot, verts=verts)
    for v in verts:
        for f in v.link_faces:
            f.material_index = mat_idx
            f.smooth = True


def build_materials():
    """Author rich 1991 procedural materials (wood grain, institutional steel, rubber, chrome, brass)."""
    mats = []

    # 0: Teak wood veneer desktop (warm 1991 Indonesian government teak)
    m_wood = bpy.data.materials.new("M_TeakTop")
    nt = m_wood.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (1.6, 14.0, 4.0)
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 4.5
    noise.inputs["Detail"].default_value = 8.0
    noise.inputs["Roughness"].default_value = 0.62
    noise.inputs["Distortion"].default_value = 1.4
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.25
    ramp.color_ramp.elements[0].color = (0.14, 0.068, 0.032, 1.0)
    ramp.color_ramp.elements[1].position = 0.78
    ramp.color_ramp.elements[1].color = (0.30, 0.155, 0.072, 1.0)
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["To Min"].default_value = 0.36
    r_map.inputs["To Max"].default_value = 0.56
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.08
    bump.inputs["Distance"].default_value = 0.004
    nt.links.new(tex_coord.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(noise.outputs["Fac"], r_map.inputs["Value"])
    nt.links.new(r_map.outputs["Result"], bsdf.inputs["Roughness"])
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    mats.append(m_wood)

    # 1: Institutional 1991 Olive-Grey Baked Enamel Steel
    m_steel = bpy.data.materials.new("M_SteelBody")
    nt = m_steel.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 12.0
    noise.inputs["Detail"].default_value = 6.0
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.2
    ramp.color_ramp.elements[0].color = (0.14, 0.16, 0.145, 1.0)
    ramp.color_ramp.elements[1].position = 0.85
    ramp.color_ramp.elements[1].color = (0.21, 0.23, 0.21, 1.0)
    r_map = nt.nodes.new("ShaderNodeMapRange")
    r_map.inputs["To Min"].default_value = 0.42
    r_map.inputs["To Max"].default_value = 0.62
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.05
    bump.inputs["Distance"].default_value = 0.002
    nt.links.new(tex_coord.outputs["Object"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(noise.outputs["Fac"], r_map.inputs["Value"])
    nt.links.new(r_map.outputs["Result"], bsdf.inputs["Roughness"])
    bsdf.inputs["Metallic"].default_value = 0.22
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    mats.append(m_steel)

    # 2: Dark rubber edge trim, feet, cable grommet, worn leatherette blotter
    m_rubber = bpy.data.materials.new("M_TrimRubber")
    nt = m_rubber.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.055, 0.058, 0.055, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.78
    bsdf.inputs["Metallic"].default_value = 0.0
    mats.append(m_rubber)

    # 3: Brushed Aluminum / Chrome Pulls & Label Holders
    m_chrome = bpy.data.materials.new("M_ChromePulls")
    nt = m_chrome.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.68, 0.70, 0.68, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.92
    bsdf.inputs["Roughness"].default_value = 0.30
    mats.append(m_chrome)

    # 4: Aged Brass Keyhole Locks
    m_brass = bpy.data.materials.new("M_BrassLock")
    nt = m_brass.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = (0.68, 0.52, 0.22, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.88
    bsdf.inputs["Roughness"].default_value = 0.38
    mats.append(m_brass)

    return mats


def build_desk_mesh(mats):
    bm = bmesh.new()

    # 1. Desktop slab (teak wood) — top sits at exact Z = 0.922
    make_box_bm(bm, Vector((0.0, 0.0, TOP_Z0 + TOP_THICK * 0.5)), Vector((W - 0.012, D - 0.012, TOP_THICK)), mat_idx=0, bevel=0.008, segs=2)

    # Dark rubber bumper T-molding trim bands around the 4 sides (non-overlapping at corners, 0 z-fighting)
    trim_h = TOP_THICK - 0.012
    trim_z = TOP_Z0 + TOP_THICK * 0.5
    make_box_bm(bm, Vector((0.0, -D * 0.5 + 0.004, trim_z)), Vector((W, 0.008, trim_h)), mat_idx=2, bevel=0.002, segs=1)
    make_box_bm(bm, Vector((0.0, D * 0.5 - 0.004, trim_z)), Vector((W, 0.008, trim_h)), mat_idx=2, bevel=0.002, segs=1)
    make_box_bm(bm, Vector((-W * 0.5 + 0.004, 0.0, trim_z)), Vector((0.008, D - 0.020, trim_h)), mat_idx=2, bevel=0.002, segs=1)
    make_box_bm(bm, Vector((W * 0.5 - 0.004, 0.0, trim_z)), Vector((0.008, D - 0.020, trim_h)), mat_idx=2, bevel=0.002, segs=1)

    # Worn dark leatherette desk blotter pad cleanly embedded 2mm into desktop (0 coplanar z-fighting!)
    make_box_bm(bm, Vector((0.0, -0.06, H + 0.0005)), Vector((0.68, 0.42, 0.005)), mat_idx=2, bevel=0.001, segs=1)

    # Circular cable grommet on back-right of desktop (embedded 2mm, zero coplanar overlap)
    make_cyl_bm(bm, Vector((0.66, 0.28, H + 0.0005)), radius=0.032, depth=0.006, segs=16, axis='Z', mat_idx=2)

    # 2. Twin Steel Pedestals (Left & Right)
    ped_h = PED_Z1 - PED_Z0
    ped_zc = (PED_Z0 + PED_Z1) * 0.5
    ped_y = 0.01  # slight front overhang for desktop
    ped_xs = [-(W * 0.5 - PED_W * 0.5 - 0.045), (W * 0.5 - PED_W * 0.5 - 0.045)]

    for px in ped_xs:
        # Main cabinet carcass
        make_box_bm(bm, Vector((px, ped_y, ped_zc)), Vector((PED_W, PED_D, ped_h)), mat_idx=1, bevel=0.005, segs=2)

        # 3 Drawer fronts facing -Y (top utility, mid utility, bottom deep file)
        drawer_specs = [
            (PED_Z1 - 0.105, 0.185),
            (PED_Z1 - 0.305, 0.185),
            (PED_Z0 + 0.165, 0.305),
        ]
        front_y = ped_y - PED_D * 0.5 - 0.012
        for dz, dh in drawer_specs:
            # Beveled drawer face
            make_box_bm(bm, Vector((px, front_y, dz)), Vector((PED_W - 0.028, 0.022, dh)), mat_idx=1, bevel=0.005, segs=2)
            # Brushed aluminum C-handle bar pull (2 standoffs + horizontal bar)
            pull_y = front_y - 0.018
            pull_z = dz + dh * 0.16
            make_box_bm(bm, Vector((px, pull_y - 0.010, pull_z)), Vector((0.15, 0.010, 0.018)), mat_idx=3, bevel=0.002, segs=1)
            make_box_bm(bm, Vector((px - 0.065, pull_y, pull_z)), Vector((0.014, 0.018, 0.016)), mat_idx=3)
            make_box_bm(bm, Vector((px + 0.065, pull_y, pull_z)), Vector((0.014, 0.018, 0.016)), mat_idx=3)
            # Small index label frame below handle
            make_box_bm(bm, Vector((px, front_y - 0.012, dz - dh * 0.14)), Vector((0.082, 0.006, 0.036)), mat_idx=3, bevel=0.001, segs=1)

        # Brass lock cylinder on top-right of top drawer
        make_cyl_bm(bm, Vector((px + PED_W * 0.34, front_y - 0.013, PED_Z1 - 0.065)), radius=0.012, depth=0.008, segs=12, axis='Y', mat_idx=4)

        # 4 steel square-tube legs under each pedestal + rubber feet resting cleanly at Z = 0.0
        foot_h = 0.022
        tube_h = LEG_H - foot_h + 0.008
        for sx in (-1.0, 1.0):
            for sy in (-1.0, 1.0):
                lx = px + sx * (PED_W * 0.5 - 0.036)
                ly = ped_y + sy * (PED_D * 0.5 - 0.042)
                make_box_bm(bm, Vector((lx, ly, foot_h + tube_h * 0.5)), Vector((0.036, 0.036, tube_h)), mat_idx=1, bevel=0.003, segs=1)
                make_cyl_bm(bm, Vector((lx, ly, foot_h * 0.5)), radius=0.022, depth=foot_h, segs=12, axis='Z', mat_idx=2)
        # Side leg stretcher bars
        for sx in (-1.0, 1.0):
            lx = px + sx * (PED_W * 0.5 - 0.036)
            make_box_bm(bm, Vector((lx, ped_y, 0.068)), Vector((0.024, PED_D - 0.10, 0.024)), mat_idx=1, bevel=0.002, segs=1)

    # 3. Center Apron & Shallow Pencil Drawer (firmly bridged into left/right pedestals & desktop underside)
    kneehole_w = (ped_xs[1] - ped_xs[0]) - PED_W + 0.04
    apron_h = 0.112
    apron_z = TOP_Z0 - apron_h * 0.5 + 0.004
    make_box_bm(bm, Vector((0.0, ped_y - 0.02, apron_z)), Vector((kneehole_w, PED_D - 0.08, apron_h)), mat_idx=1, bevel=0.004, segs=1)
    # Center drawer front + handle + brass lock
    c_front_y = ped_y - PED_D * 0.5 - 0.008
    make_box_bm(bm, Vector((0.0, c_front_y, apron_z)), Vector((kneehole_w - 0.06, 0.022, apron_h - 0.016)), mat_idx=1, bevel=0.004, segs=2)
    make_box_bm(bm, Vector((0.0, c_front_y - 0.020, apron_z)), Vector((0.14, 0.010, 0.016)), mat_idx=3, bevel=0.002, segs=1)
    make_box_bm(bm, Vector((-0.06, c_front_y - 0.012, apron_z)), Vector((0.012, 0.014, 0.014)), mat_idx=3)
    make_box_bm(bm, Vector((0.06, c_front_y - 0.012, apron_z)), Vector((0.012, 0.014, 0.014)), mat_idx=3)
    make_cyl_bm(bm, Vector((0.0, c_front_y - 0.013, apron_z + 0.028)), radius=0.011, depth=0.008, segs=12, axis='Y', mat_idx=4)

    # 4. Recessed Rear Modesty Panel with Vertical Stiffening Ribs
    mod_h = 0.56
    mod_z = TOP_Z0 - mod_h * 0.5 - 0.008
    mod_y = ped_y + PED_D * 0.5 - 0.032
    make_box_bm(bm, Vector((0.0, mod_y, mod_z)), Vector((kneehole_w + 0.016, 0.024, mod_h)), mat_idx=1, bevel=0.003, segs=1)
    for rx in (-0.24, 0.0, 0.24):
        make_box_bm(bm, Vector((rx, mod_y + 0.014, mod_z)), Vector((0.026, 0.008, mod_h - 0.05)), mat_idx=1, bevel=0.002, segs=1)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("SM_OfficeDesk_1991_Mesh")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("SM_OfficeDesk_1991", mesh)
    bpy.context.collection.objects.link(obj)
    for m in mats:
        obj.data.materials.append(m)
    return obj


def smart_unwrap(obj):
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    with bpy.context.temp_override(object=obj, active_object=obj, selected_objects=[obj], selected_editable_objects=[obj]):
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.select_all(action='SELECT')
        bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.012, area_weight=0.0, correct_aspect=True, scale_to_bounds=True)
        bpy.ops.object.mode_set(mode='OBJECT')


def bake_pbr_maps(obj, res=1024):
    """Self-bake procedural + smart_material look to BC, Roughness, Metallic, AO, Normal -> pack ORM."""
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 16
    scene.cycles.use_denoising = False
    scene.render.bake.margin = 8
    scene.render.bake.use_clear = True

    def make_img(name, colorspace='sRGB'):
        img = bpy.data.images.new(name, width=res, height=res, alpha=False)
        img.colorspace_settings.name = colorspace
        return img

    def set_bake_target(img):
        for slot in obj.material_slots:
            nt = slot.material.node_tree
            old = nt.nodes.get("__BAKE_TARGET__")
            if old:
                nt.nodes.remove(old)
            node = nt.nodes.new("ShaderNodeTexImage")
            node.name = "__BAKE_TARGET__"
            node.image = img
            for n in nt.nodes:
                n.select = False
            node.select = True
            nt.nodes.active = node

    bpy.context.view_layer.objects.active = obj
    for o in bpy.data.objects:
        o.select_set(o == obj)

    # 1. Base Color (Diffuse color pass only)
    img_bc = make_img("T_OfficeDesk_1991_BC", 'sRGB')
    set_bake_target(img_bc)
    scene.render.bake.use_pass_direct = False
    scene.render.bake.use_pass_indirect = False
    scene.render.bake.use_pass_color = True
    bpy.ops.object.bake(type='DIFFUSE')
    bc_path = os.path.join(TEX_DIR, "T_OfficeDesk_1991_BC.png")
    img_bc.filepath_raw = bc_path
    img_bc.file_format = 'PNG'
    img_bc.save()

    # 2. Roughness
    img_rough = make_img("T_OfficeDesk_1991_R", 'Non-Color')
    set_bake_target(img_rough)
    bpy.ops.object.bake(type='ROUGHNESS')

    # 3. AO
    img_ao = make_img("T_OfficeDesk_1991_AO", 'Non-Color')
    set_bake_target(img_ao)
    bpy.ops.object.bake(type='AO')

    # 4. Metallic (via temporary emit routing of Metallic input)
    img_met = make_img("T_OfficeDesk_1991_M", 'Non-Color')
    saved_links = []
    for slot in obj.material_slots:
        nt = slot.material.node_tree
        out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
        bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
        orig_surf = out.inputs["Surface"].links[0].from_socket if out.inputs["Surface"].links else None
        emit = nt.nodes.new("ShaderNodeEmission")
        emit.name = "__TEMP_MET_EMIT__"
        if bsdf.inputs["Metallic"].is_linked:
            nt.links.new(bsdf.inputs["Metallic"].links[0].from_socket, emit.inputs["Color"])
        else:
            v = bsdf.inputs["Metallic"].default_value
            emit.inputs["Color"].default_value = (v, v, v, 1.0)
        nt.links.new(emit.outputs["Emission"], out.inputs["Surface"])
        saved_links.append((nt, out, orig_surf, emit))
    set_bake_target(img_met)
    bpy.ops.object.bake(type='EMIT')
    for nt, out, orig_surf, emit in saved_links:
        if orig_surf:
            nt.links.new(orig_surf, out.inputs["Surface"])
        nt.nodes.remove(emit)

    # 5. Normal (tangent space)
    img_n = make_img("T_OfficeDesk_1991_N", 'Non-Color')
    set_bake_target(img_n)
    bpy.ops.object.bake(type='NORMAL')
    n_path = os.path.join(TEX_DIR, "T_OfficeDesk_1991_N.png")
    img_n.filepath_raw = n_path
    img_n.file_format = 'PNG'
    img_n.save()

    # Pack ORM (R=AO, G=Roughness, B=Metallic) using numpy
    import numpy as np
    ao_px = np.empty(res * res * 4, dtype=np.float32)
    r_px = np.empty(res * res * 4, dtype=np.float32)
    m_px = np.empty(res * res * 4, dtype=np.float32)
    img_ao.pixels.foreach_get(ao_px)
    img_rough.pixels.foreach_get(r_px)
    img_met.pixels.foreach_get(m_px)
    orm_px = np.ones(res * res * 4, dtype=np.float32)
    orm_px[0::4] = ao_px[0::4]
    orm_px[1::4] = r_px[0::4]
    orm_px[2::4] = m_px[0::4]
    img_orm = make_img("T_OfficeDesk_1991_ORM", 'Non-Color')
    img_orm.pixels.foreach_set(orm_px)
    orm_path = os.path.join(TEX_DIR, "T_OfficeDesk_1991_ORM.png")
    img_orm.filepath_raw = orm_path
    img_orm.file_format = 'PNG'
    img_orm.save()

    return bc_path, orm_path, n_path


def apply_baked_game_material(obj, bc_path, orm_path, n_path):
    """Replace multi-slot procedural materials with a single clean glTF-ready PBR material (1 draw call)."""
    obj.data.materials.clear()
    mat = bpy.data.materials.new("M_OfficeDesk_1991")
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")

    n_bc = nt.nodes.new("ShaderNodeTexImage")
    n_bc.image = bpy.data.images.load(bc_path)
    n_bc.image.colorspace_settings.name = 'sRGB'
    nt.links.new(n_bc.outputs["Color"], bsdf.inputs["Base Color"])

    n_orm = nt.nodes.new("ShaderNodeTexImage")
    n_orm.image = bpy.data.images.load(orm_path)
    n_orm.image.colorspace_settings.name = 'Non-Color'
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(n_orm.outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])

    # glTF AO hook via glTF Material Output node group
    gltf_ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
    gltf_ng.interface.new_socket("Occlusion", in_out='INPUT', socket_type='NodeSocketFloat')
    gltf_out = nt.nodes.new("ShaderNodeGroup")
    gltf_out.node_tree = gltf_ng
    nt.links.new(sep.outputs["Red"], gltf_out.inputs["Occlusion"])

    n_norm = nt.nodes.new("ShaderNodeTexImage")
    n_norm.image = bpy.data.images.load(n_path)
    n_norm.image.colorspace_settings.name = 'Non-Color'
    nmap = nt.nodes.new("ShaderNodeNormalMap")
    nmap.inputs["Strength"].default_value = 0.85
    nt.links.new(n_norm.outputs["Color"], nmap.inputs["Color"])
    nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    obj.data.materials.append(mat)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = build_materials()
    desk = build_desk_mesh(mats)
    smart_unwrap(desk)

    # Apply /blender-texturing smart_material layers (subtle 1991 institutional wear + cavity grime + dust, NO heavy rust)
    sm_res = smart_material.run(
        objects=[desk.name],
        wear=0.20,
        grime=0.28,
        dust=0.14,
        rust=0.0,
        edge_width=0.014,
        scale=0.35,
        under_color=[0.46, 0.44, 0.40],
        under_metallic=0.25,
        under_roughness=0.52,
    )
    print("SMART_MATERIAL:", json.dumps(sm_res))

    # Save procedural blend
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "office_desk_1991_procedural.blend"))

    # Bake 1024x1024 PBR maps and wire single-material game PBR
    bc_path, orm_path, n_path = bake_pbr_maps(desk, res=1024)
    apply_baked_game_material(desk, bc_path, orm_path, n_path)

    # Save baked blend
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART, "office_desk_1991_baked.blend"))

    # Mandatory QA check (blender-asset-qa)
    qa_res = qa_check.run(objects=[desk.name])
    with open(os.path.join(ART, "qa.json"), "w", encoding="utf-8") as f:
        json.dump(qa_res, f, indent=2)
    print("QA_CHECK:", json.dumps(qa_res))

    # Render contact sheet for visual verification
    shot_path = os.path.join(ART, "review_desk_1991.png")
    review_shots.run(objects=[desk.name], output=shot_path, engine="BLENDER_EEVEE", size=512)

    # Export drop-in GLB directly to godot/assets/models/office_desk.glb
    out_glb = os.path.join(ROOT, "godot", "assets", "models", "office_desk.glb")
    for o in bpy.data.objects:
        o.select_set(o == desk)
    bpy.context.view_layer.objects.active = desk
    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format='GLB',
        use_selection=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_materials='EXPORT',
    )

    dims = [round(v, 3) for v in desk.dimensions]
    tris = sum(len(p.vertices) - 2 for p in desk.data.polygons)
    print(f"EXPORTED: {out_glb} ({os.path.getsize(out_glb)} bytes) tris={tris} dims={dims}")


if __name__ == "__main__":
    main()
