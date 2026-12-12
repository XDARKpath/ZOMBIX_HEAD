extends SceneTree
# Passo 1 della presa delle dita: scrive in un JSON la mano delle braccia in prima persona (ossa, pelle) e, per ogni
# arma, i suoi triangoli visti dalla mano. Passo 2: solve.py calcola la presa e scrive player/viewmodel/finger_grips.gd.
#   godot --path . --fixed-fps 30 -s res://tools/finger_grips/export.gd -- <file.json>
const ToolMotion := preload("res://player/tool_motion.gd")
const NAMES := ["index1", "index2", "index3", "middle1", "middle2", "middle3", "ring1", "ring2", "ring3", "pinky1", "pinky2", "pinky3", "thumb0", "thumb1", "thumb2"]


func _initialize() -> void: call_deferred("_run")


func frames(n: int) -> void:
	for i in n: await process_frame


static func mat(t: Transform3D) -> Array:
	var b := t.basis
	return [b.x.x, b.y.x, b.z.x, t.origin.x, b.x.y, b.y.y, b.z.y, t.origin.y, b.x.z, b.y.z, b.z.z, t.origin.z]


static func quat(q: Quaternion) -> Array: return [q.x, q.y, q.z, q.w]


func _run() -> void:
	var world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	await frames(10)
	root.get_node("Session").launch()
	world.automated = true
	await frames(40)
	world.spawner.set_process(false)
	for e in world.targets: if is_instance_valid(e): e.queue_free()
	var gps = world.get_node("Interface").find_child("RouteGPS", true, false)
	if gps: gps.opened = false
	var p = world.player
	p.reset_at(Vector3(6, 0.1, 2))
	p.rig.yaw = PI
	p.rig.pitch = -0.05
	var arms = p.find_children("*", "", true, false).filter(func(n): return n.has_method("pda_in_hand"))[0]
	arms.use_grips = false
	var sk: Skeleton3D = arms.skeleton
	var out := {"hands": {}, "weapons": {}}
	for side in ["r", "l"]: out.hands[side] = _hand(arms, sk, side)
	for id in ToolMotion.WEAPONS:
		if not p.owned.has(id): p.owned.append(id)
		p.equip_id(id)
		# Presa a riposo: niente ispezione automatica, che gira la mano.
		for i in 45:
			arms._fidget_t = -1.0
			arms._inspect_t = -1.0
			await process_frame
		if arms.weapon != id or arms.item == null or arms._motion == null:
			print("SALTATA ", id)
			continue
		var row := {"fam": arms._motion.kind, "wrap": ToolMotion.HOLDS.get(id, {}).get("lk", "") == "wrap", "tris": [], "hand": {}, "clip": {}, "f": {}}
		var item: Node3D = arms.item
		var inv := item.global_transform.affine_inverse()
		for mi in item.find_children("*", "MeshInstance3D", true, false):
			if not mi.is_visible_in_tree(): continue
			for v in mi.mesh.get_faces():
				var q: Vector3 = inv * mi.global_transform * v
				row.tris.append_array([q.x, q.y, q.z])
		var m: Transform3D = inv * sk.global_transform
		for side in ["r", "l"]:
			if side == "l" and arms._motion.grip("l").is_empty(): continue
			row.hand[side] = mat(m * sk.get_bone_global_pose(sk.find_bone("hand_" + side)))
			if not arms._gun:
				var f: Vector3 = sk.get_bone_global_pose(sk.find_bone("weapon_r")).basis.inverse() * sk.get_bone_global_pose(sk.find_bone("hand_" + side)).basis.y
				row.f[side] = [f.x, f.y, f.z]
			var clip := {}
			for n in NAMES: clip[n] = quat(sk.get_bone_pose_rotation(sk.find_bone(n + "_" + side)))
			row.clip[side] = clip
		out.weapons[id] = row
		print("OK ", id, " ", row.tris.size() / 9)
	var f := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	print("FINE")
	quit(0)


## La mano a riposo: ossa rispetto alla mano e pelle (vertici, pesi, facce) pesata su mano e dita.
func _hand(arms: Node, sk: Skeleton3D, side: String) -> Dictionary:
	var fist: Dictionary = arms._pose("Axe2H_Idle", 0.0)
	var ids := [sk.find_bone("hand_" + side)]
	for n in NAMES: ids.append(sk.find_bone(n + "_" + side))
	var rows := {"rest": [], "fist": [], "bind": [], "verts": [], "weights": [], "faces": []}
	for b in ids:
		rows.rest.append(mat(sk.get_bone_rest(b)))
		rows.fist.append(quat(fist[b][0] if fist.has(b) else sk.get_bone_rest(b).basis.get_rotation_quaternion()))
		rows.bind.append(mat(Transform3D.IDENTITY))
	for mi in arms.rig.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null: continue
		var slot := {}
		for j in mi.skin.get_bind_count():
			var b: int = mi.skin.get_bind_bone(j)
			if b < 0: b = sk.find_bone(mi.skin.get_bind_name(j))
			slot[j] = ids.find(b)
			if slot[j] >= 0: rows.bind[slot[j]] = mat(mi.skin.get_bind_pose(j))
		for s in mi.mesh.get_surface_count():
			var a: Array = mi.mesh.surface_get_arrays(s)
			var count: int = a[Mesh.ARRAY_VERTEX].size()
			var per: int = a[Mesh.ARRAY_BONES].size() / count
			var map := {}
			for i in count:
				var w := []
				w.resize(16)
				w.fill(0.0)
				var total := 0.0
				for j in per:
					var k: int = slot[a[Mesh.ARRAY_BONES][i * per + j]]
					if k >= 0:
						w[k] += a[Mesh.ARRAY_WEIGHTS][i * per + j]
						total += a[Mesh.ARRAY_WEIGHTS][i * per + j]
				if total < 0.6: continue
				for k in 16: w[k] /= total
				map[i] = rows.verts.size()
				var v: Vector3 = a[Mesh.ARRAY_VERTEX][i]
				rows.verts.append([v.x, v.y, v.z])
				rows.weights.append(w)
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			for i in range(0, idx.size(), 3):
				if map.has(idx[i]) and map.has(idx[i + 1]) and map.has(idx[i + 2]): rows.faces.append([map[idx[i]], map[idx[i + 1]], map[idx[i + 2]]])
	return rows
