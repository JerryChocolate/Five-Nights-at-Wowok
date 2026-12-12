import bpy, math, os, sys, json, random
import numpy as np
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '../..'))
OUT = os.path.join(ROOT, 'godot/assets/models')
ART = os.path.join(ROOT, 'artifacts/security_desk')
bpy.ops.object.select_all(action='SELECT'); bpy.ops.object.delete(use_global=False)
bpy.context.scene.unit_settings.system='METRIC'
random.seed(19)

def image_material(name, base, rust, metallic, rough):
    rng=np.random.default_rng(sum(ord(c) for c in name)); n=512
    # Smooth multiscale irregular patches plus fine oxidation grain.
    def noise(k):
        x=rng.random((k,k)); x=np.repeat(np.repeat(x, math.ceil(n/k),0), math.ceil(n/k),1)[:n,:n]
        return x
    field=.5*noise(16)+.3*noise(48)+.2*rng.random((n,n))
    mask=np.clip((field-.46)*3,0,1)
    rgb=np.array(base)[None,None,:]*(1-mask[:,:,None])+np.array(rust)[None,None,:]*mask[:,:,None]
    rgb*= (.78+.32*rng.random((n,n,1)))
    img=bpy.data.images.new('T_'+name+'_BaseColor',width=n,height=n,alpha=True)
    pix=np.ones((n,n,4),dtype=np.float32); pix[:,:,:3]=np.clip(rgb,0,1); img.pixels.foreach_set(pix.ravel()); img.pack()
    mat=bpy.data.materials.new('M_'+name); mat.diffuse_color=(*base,1); mat.use_nodes=True
    bs=next(x for x in mat.node_tree.nodes if x.type=='BSDF_PRINCIPLED')
    bs.inputs['Metallic'].default_value=metallic; bs.inputs['Roughness'].default_value=rough
    tex=mat.node_tree.nodes.new('ShaderNodeTexImage'); tex.image=img; mat.node_tree.links.new(tex.outputs['Color'],bs.inputs['Base Color'])
    return mat

metal=image_material('AgedSteel',(.16,.18,.17),(.38,.115,.035),.72,.84)
cream=image_material('CRTPlastic',(.35,.32,.24),(.12,.095,.06),0,.86)
dark=image_material('DarkRubber',(.035,.041,.038),(.12,.09,.055),0,.89)
screen=image_material('GlassScreen',(.023,.049,.043),(.065,.08,.06),.12,.24)
parts=[]
def box(name, loc, size, mat, bevel=.008):
    bpy.ops.mesh.primitive_cube_add(size=1,location=loc); o=bpy.context.object; o.name=name
    o.dimensions=size; bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    o.data.materials.append(mat)
    if bevel:
        m=o.modifiers.new('Edge wear bevel','BEVEL'); m.width=bevel; m.segments=2
        bpy.context.view_layer.objects.active=o; bpy.ops.object.modifier_apply(modifier=m.name)
    bpy.context.view_layer.objects.active=o; bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT'); bpy.ops.uv.smart_project(island_margin=.015); bpy.ops.object.mode_set(mode='OBJECT')
    parts.append(o); return o

# Tabletop upper surface exactly 0.75 m above floor; front is -Y.
box('Desk_Top',(0,0,.725),(1.6,.8,.05),metal,.008)
for x in [-.735,.735]:
    for y in [-.335,.335]: box('Leg', (x,y,.35),(.075,.075,.70),metal,.006)
box('Back_Apron',(0,.33,.59),(1.39,.045,.22),metal,.005)
for x in [-.56,.56]:
    box('Drawer_Body',(x,-.05,.60),(.36,.52,.20),metal,.006)
    box('Drawer_Front',(x,-.317,.60),(.35,.025,.18),metal,.004)
    box('Drawer_Handle',(x,-.339,.61),(.14,.019,.024),dark,.004)
# CRT sitting on the desktop, screen faces the guard at -Y.
box('CRT_Base',(0,.10,.773),(.37,.32,.046),dark,.008)
box('CRT_Case',(0,.105,1.025),(.48,.40,.46),cream,.025)
box('CRT_Bezel',(0,-.103,1.055),(.43,.025,.355),dark,.012)
box('CRT_Glass',(0,-.119,1.065),(.365,.012,.278),screen,.003)
box('CRT_ControlStrip',(0,-.104,.851),(.39,.026,.036),cream,.004)
for x in [.10,.14,.18]: box('CRT_Button',(x,-.121,.852),(.018,.012,.012),dark,.002)
for x in [-.17,-.11,-.05,.01,.07,.13,.19]: box('CRT_Vent',(x,.309,1.12),(.035,.009,.12),dark,.002)

def export(path, obs):
    bpy.ops.object.select_all(action='DESELECT')
    for ob in obs: ob.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path,export_format='GLB',use_selection=True,export_apply=True)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ART,'security_desk.blend'))
export(os.path.join(OUT,'security_desk.glb'),parts)
# Separate manual LODs, eliminating details first, then simplifying bevel geometry.
for level,ratio,omit in [(1,.55,('CRT_Vent','CRT_Button')),(2,.25,('CRT_Vent','CRT_Button','Drawer_Handle'))]:
    lod=[]
    for src in parts:
        if src.name.startswith(omit): continue
        obj=src.copy(); obj.data=src.data.copy(); bpy.context.collection.objects.link(obj); obj.name=src.name+'_LOD'+str(level)
        mod=obj.modifiers.new('LOD simplification','DECIMATE'); mod.ratio=ratio
        bpy.context.view_layer.objects.active=obj; bpy.ops.object.select_all(action='DESELECT'); obj.select_set(True); bpy.ops.object.modifier_apply(modifier=mod.name)
        lod.append(obj)
    export(os.path.join(OUT,'security_desk_lod%d.glb'%level),lod)
    for obj in lod: bpy.data.objects.remove(obj,do_unlink=True)

sys.path.insert(0,os.path.join(ROOT,'.agents/skills/blender-asset-qa/scripts'))
import qa_check, review_shots
report=qa_check.run(objects=[o.name for o in parts],profile='game')
with open(os.path.join(ART,'qa.json'),'w') as f: json.dump(report,f,indent=2,default=str)
for mode in ('material','wire'):
    review_shots.run(objects=[o.name for o in parts],out=os.path.join(ART,'review_'+mode+'.png'),mode=mode,res=400)
print('QA_SUMMARY',json.dumps({'pass':report['pass'],'errors':report['errors'],'warnings':report['warnings']}))
