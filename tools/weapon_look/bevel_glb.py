"""Chamfer the hard edges of an existing weapon glb, keeping nodes, pivots, rest pose, materials and clips.
Used for the pistol (art/menu_batch2/SM_Wep_Pistol.glb): its builder (tools/pistol_kit) reads its own output and
would drift, so the finished model is bevelled instead of rebuilt.
    blender -b --factory-startup --python tools/weapon_look/bevel_glb.py -- in.glb out.glb"""
import math
import os
import sys

import bmesh
import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb_rest import copy_rest  # noqa: E402

src, dst = sys.argv[sys.argv.index('--') + 1:][:2]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
for o in bpy.data.objects:
    if o.type != 'MESH':
        continue
    bm = bmesh.new()   # glTF import splits every face: weld it back, or there is no edge to bevel
    bm.from_mesh(o.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bm.to_mesh(o.data)
    bm.free()
    m = o.modifiers.new('ZX_Bevel', 'BEVEL')
    m.width = .0012
    m.segments = 1
    m.limit_method = 'ANGLE'
    m.angle_limit = math.radians(50)
    m.use_clamp_overlap = True
bpy.context.scene.frame_set(0)
bpy.ops.export_scene.gltf(filepath=dst, export_format='GLB', export_apply=True, export_animations=True,
                          export_force_sampling=False, export_animation_mode='ACTIONS')
copy_rest(src, dst)   # the importer leaves parts where the clips put them (slide open)
print('BEVEL', dst)
