"""Rest pose fix shared by the weapon build scripts."""


def rest_pose(path, rest):
    """The exporter writes each part as the NLA tracks leave it at the current frame (crossbow bolt fired,
    scale 0.001). Put every moving part back on its pivot: Blender (x, y, z) -> glTF (x, z, -y), no rot/scale."""
    import json, struct
    b = open(path, 'rb').read()
    n = struct.unpack('<I', b[12:16])[0]
    j = json.loads(b[20:20 + n])
    for node in j['nodes']:
        if node['name'] in rest:
            p = rest[node['name']]
            node['translation'] = [p.x, p.z, -p.y]
            node.pop('rotation', None)
            node.pop('scale', None)
    js = json.dumps(j, separators=(',', ':')).encode()
    js += b' ' * (-len(js) % 4)
    rest_bytes = b[20 + n:]
    out = struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + len(rest_bytes)) + struct.pack('<II', len(js), 0x4E4F534A) + js + rest_bytes
    open(path, 'wb').write(out)


def copy_rest(src, dst):
    """Rest transform of every node of dst taken from the node with the same name in src (glb in, glb out)."""
    import json, struct

    def read(p):
        b = open(p, 'rb').read()
        n = struct.unpack('<I', b[12:16])[0]
        return json.loads(b[20:20 + n]), b[20 + n:]
    js, _ = read(src)
    jd, tail = read(dst)
    by = {n['name']: n for n in js['nodes']}
    for node in jd['nodes']:
        old = by.get(node['name'])
        if old is None:
            continue
        for k in ('translation', 'rotation', 'scale'):
            node.pop(k, None)
            if k in old:
                node[k] = old[k]
    out = json.dumps(jd, separators=(',', ':')).encode()
    out += b' ' * (-len(out) % 4)
    open(dst, 'wb').write(struct.pack('<III', 0x46546C67, 2, 20 + len(out) + len(tail)) + struct.pack('<II', len(out), 0x4E4F534A) + out + tail)
