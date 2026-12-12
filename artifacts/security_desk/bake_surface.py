import bpy, os, sys, json
ROOT=os.path.abspath(os.path.join(os.path.dirname(__file__), '../..'))
ART=os.path.join(ROOT,'artifacts/security_desk')
TEX=os.path.join(ART,'textures_2048')
os.makedirs(TEX,exist_ok=True)
for sub in ('blender-texturing','blender-texture-baking','blender-pbr-materials','blender-asset-qa'):
    sys.path.insert(0,os.path.join(ROOT,'.agents/skills',sub,'scripts'))
import smart_material, bake_maps, build_pbr_material, qa_check, review_shots

obs=[o for o in bpy.context.scene.objects if o.type=='MESH']
names=[o.name for o in obs if not o.name.startswith('CRT_Glass')]
result=smart_material.run(objects=names,wear=.18,grime=.20,dust=.14,rust=.09,breakup=.35,scale=.08,edge_width=.009)
print('SMART',json.dumps(result),flush=True)
for mat_name in ('M_CRTPlastic','M_DarkRubber'):
    mat=bpy.data.materials[mat_name]
    for node in mat.node_tree.nodes:
        if node.type=='GROUP' and node.node_tree and node.node_tree.name=='TX_Layers':
            node.inputs['Rust'].default_value=0
            node.inputs['Wear'].default_value=.04
# Add small-scale surface relief to oxidized, painted, and rubber surfaces.
for m in [bpy.data.materials.get(n) for n in result['materials']]:
    bs=next(n for n in m.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
    noise=m.node_tree.nodes.new('ShaderNodeTexNoise'); noise.inputs['Scale'].default_value=110; noise.inputs['Detail'].default_value=3
    bump=m.node_tree.nodes.new('ShaderNodeBump'); bump.inputs['Strength'].default_value=.22; bump.inputs['Distance'].default_value=.0012
    m.node_tree.links.new(noise.outputs['Fac'],bump.inputs['Height']); m.node_tree.links.new(bump.outputs['Normal'],bs.inputs['Normal'])

# A single non-overlapping UV atlas permits one PBR set and one mesh/material.
bpy.ops.object.select_all(action='DESELECT')
for o in obs: o.select_set(True)
bpy.context.view_layer.objects.active=obs[0]; bpy.ops.object.join(); ob=bpy.context.object; ob.name='SecurityDesk'
bpy.ops.object.transform_apply(location=False,rotation=True,scale=True)
bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT'); bpy.ops.mesh.quads_convert_to_tris(); bpy.ops.uv.smart_project(island_margin=.004); bpy.ops.object.mode_set(mode='OBJECT')
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART,'security_desk_procedural.blend'))
report=bake_maps.run(low=ob.name,maps=['basecolor','normal','ao','roughness','metallic'],res=2048,samples=8,margin_px=8,pack_orm=True,out=TEX,name='SecurityDesk',device='CPU')
print('BAKE',json.dumps(report),flush=True)
paths=[os.path.join(TEX,'T_SecurityDesk_'+s+'.png') for s in ('BC','N','ORM')]
pbr=build_pbr_material.run(name='M_SecurityDesk_Baked',textures=paths,objects=[ob.name])
print('PBR',json.dumps(pbr),flush=True)
# Remove now-unused material slots left by procedural authoring.
mat=bpy.data.materials['M_SecurityDesk_Baked']; ob.data.materials.clear(); ob.data.materials.append(mat)
for face in ob.data.polygons: face.material_index=0
for img in bpy.data.images:
    if img.source=='FILE' and img.filepath and os.path.exists(bpy.path.abspath(img.filepath)): img.pack()
qa=qa_check.run(objects=[ob.name],profile='game')
with open(os.path.join(ART,'qa_baked.json'),'w') as f: json.dump(qa,f,indent=2,default=str)
print('QA',json.dumps({'pass':qa['pass'],'errors':qa['errors'],'warnings':qa['warnings']}),flush=True)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART,'security_desk_baked.blend'))
review_shots.run(objects=[ob.name],out=os.path.join(ART,'review_baked.png'),mode='material',res=512)
if not qa['pass']: raise RuntimeError('QA failed; GLB left unchanged')
bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.context.view_layer.objects.active=ob
bpy.ops.export_scene.gltf(filepath=os.path.join(ROOT,'godot/assets/models/security_desk.glb'),export_format='GLB',use_selection=True,export_tangents=True)
