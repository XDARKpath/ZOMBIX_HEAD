import sys, os, math
sys.path.insert(0, os.path.dirname(__file__))
import bpy
from mathutils import Vector, Euler
from glb_rest import rest_pose
import kit, weapons2, weapons3  # noqa: F401  (weapons3 registers into weapons2.ASSETS)


def bevel(o, width=.0012):
    """Small chamfer on every hard edge (>50 deg): edges catch the light, the outline stays where it was
    (the cut is inside the shape, so grips, rests and sight lines in tool_motion.HOLDS do not move)."""
    m = o.modifiers.new('ZX_Bevel', 'BEVEL')
    m.width = width
    m.segments = 1
    m.limit_method = 'ANGLE'
    m.angle_limit = math.radians(50)
    m.use_clamp_overlap = True
    m.harden_normals = False


OUT = sys.argv[sys.argv.index('--') + 1]
names = sys.argv[sys.argv.index('--') + 2].split(',')
for name in names:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    kit._MATS.clear()
    mats = kit.materials(OUT + '/pal.png', OUT + '/emi.png')
    objs = kit.realize(name, weapons2.ASSETS[name](), mats)
    by = {o.name: o for o in objs}
    rests = {o.name: o.location.copy() for o in objs[1:]}
    anims = weapons2.PART_ANIMS.get(name, {})
    for aname, parts in anims.items():
        for pname, keys in parts.items():
            o = by[pname]; rest = o.location.copy()
            o.animation_data_create()
            act = bpy.data.actions.new(f'{pname}_{aname}')
            o.animation_data.action = act
            for key in keys:
                f, d, r = key[0], key[1], key[2]
                sc = key[3] if len(key) > 3 else 1.0
                o.location = rest + Vector(d); o.rotation_euler = Euler([math.radians(a) for a in r]); o.scale = (sc, sc, sc)
                for p in ('location', 'rotation_euler', 'scale'):
                    o.keyframe_insert(p, frame=f + 1)
            o.animation_data.action = None
            tr = o.animation_data.nla_tracks.new(); tr.name = aname
            tr.strips.new(aname, 1, act)
            o.location, o.rotation_euler, o.scale = rest, (0, 0, 0), (1, 1, 1)
    for o in objs:
        if o.type == 'MESH':
            bevel(o)
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs: o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=f'{OUT}/{name}.glb', export_format='GLB', use_selection=True, export_yup=True,
        export_apply=True, export_animations=bool(anims), export_animation_mode='NLA_TRACKS',
        export_force_sampling=True, export_vertex_color='ACTIVE', export_materials='EXPORT')
    rest_pose(f'{OUT}/{name}.glb', rests)
    print('BUILT', name, sum(kit.tris(o) for o in objs if o.type == 'MESH'))
