extends SceneTree
# Presa in prima persona, misurata sulla pelle vera (mesh deformata dallo scheletro), per ogni arma e ogni mano:
# nessun dito affonda nell'arma, la mano tocca l'arma con le dita, il polso non si piega oltre 40 gradi.
#   godot --path . --resolution 1280x720 --fixed-fps 30 -s res://tests/finger_contact_checks.gd [-- armi,separate,da,virgola]
const ToolMotion := preload("res://player/tool_motion.gd")
const FINGERS := ["index", "middle", "ring", "pinky", "thumb"]
const DEEP_MAX := 3.0       # mm di pelle dentro l'arma
const TOUCH_MAX := 4.0      # mm: il dito tocca
const WRIST_MAX := 40.0     # gradi
var fails := 0
var tris := PackedVector3Array()


func _init() -> void:
	call_deferred("_run")


func frames(n: int) -> void:
	for i in n: await process_frame


func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok: fails += 1


## Distanza con segno dalla superficie dell'arma in mm, negativa dentro. Dentro = l'arma avvolge il punto (somma degli
## angoli solidi dei triangoli): i raggi sbagliano sugli spigoli e sui modelli con facce doppie o aperte.
func depth(p: Vector3) -> float:
	var best := 1.0
	var around := 0.0
	for i in range(0, tris.size(), 3):
		var a := tris[i]
		var b := tris[i + 1]
		var c := tris[i + 2]
		var n := (b - a).cross(c - a)
		for e in [[a, b], [b, c], [c, a]]:
			best = minf(best, p.distance_squared_to(Geometry3D.get_closest_point_to_segment(p, e[0], e[1])))
		if n.length_squared() > 1e-16:
			var m := n.normalized()
			var h := (p - a).dot(m)
			var q := p - m * h
			if (b - a).cross(q - a).dot(n) >= 0 and (c - b).cross(q - b).dot(n) >= 0 and (a - c).cross(q - c).dot(n) >= 0: best = minf(best, h * h)
		var u := a - p
		var v := b - p
		var w := c - p
		var lu := u.length()
		var lv := v.length()
		var lw := w.length()
		around += 2.0 * atan2(u.dot(v.cross(w)), lu * lv * lw + u.dot(v) * lw + v.dot(w) * lu + w.dot(u) * lv)
	return sqrt(best) * (-1000.0 if absf(around) > TAU * 1.5 else 1000.0)


## Pelle di ogni dito nello spazio dell'arma: nome -> vertici senza doppioni.
func skin(arms: Node, side: String, inv: Transform3D) -> Dictionary:
	var sk: Skeleton3D = arms.skeleton
	var out := {}
	for f in FINGERS: out[f] = {}
	for mi in arms.rig.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null: continue
		var baked: ArrayMesh = mi.bake_mesh_from_current_skeleton_pose()
		for s in mi.mesh.get_surface_count():
			var src: Array = mi.mesh.surface_get_arrays(s)
			var at: PackedVector3Array = baked.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			var per: int = src[Mesh.ARRAY_BONES].size() / at.size()
			for i in at.size():
				var top := 0.0
				var bind := -1
				for j in per:
					if src[Mesh.ARRAY_WEIGHTS][i * per + j] > top:
						top = src[Mesh.ARRAY_WEIGHTS][i * per + j]
						bind = src[Mesh.ARRAY_BONES][i * per + j]
				var bone: int = mi.skin.get_bind_bone(bind)
				var name: String = sk.get_bone_name(bone) if bone >= 0 else String(mi.skin.get_bind_name(bind))
				for f in FINGERS:
					if name.begins_with(f) and name.ends_with("_" + side): out[f][(inv * mi.global_transform * at[i]).snappedf(0.0005)] = true
	return out


func _run() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	await frames(10)
	root.get_node("Session").launch()
	world.automated = true
	await frames(40)
	world.spawner.set_process(false)
	for e in world.targets:
		if is_instance_valid(e): e.queue_free()
	var gps = world.get_node("Interface").find_child("RouteGPS", true, false)
	if gps: gps.opened = false
	var p = world.player
	p.reset_at(Vector3(6, 0.1, 2))
	p.rig.yaw = PI
	p.rig.pitch = -0.05
	var arms = p.find_children("*", "", true, false).filter(func(n): return n.has_method("pda_in_hand"))[0]
	var sk: Skeleton3D = arms.skeleton
	var args := OS.get_cmdline_user_args()
	for id in (args[0].split(",") if args.size() > 0 else ToolMotion.WEAPONS.keys()):
		if not p.owned.has(id): p.owned.append(id)
		p.equip_id(id)
		for i in 45:
			arms._fidget_t = -1.0
			arms._inspect_t = -1.0        # niente ispezione automatica durante la misura
			await process_frame
		check(arms.weapon == id and arms.item != null, "%s: in mano" % id)
		var inv: Transform3D = arms.item.global_transform.affine_inverse()
		for side in ["r", "l"]:
			if side == "l" and arms._motion.grip("l").is_empty(): continue
			tris.clear()
			for mi in arms.item.find_children("*", "MeshInstance3D", true, false):
				if mi.is_visible_in_tree():
					for v in mi.mesh.get_faces(): tris.append(inv * mi.global_transform * v)
			var skins := skin(arms, side, inv)
			var worst := 0.0
			var where := ""
			var touching := 0
			var gaps := []
			for f in FINGERS:
				var low := 999.0
				for v in skins[f]: low = minf(low, depth(v))
				gaps.append(roundi(low))
				if -low > worst:
					worst = -low
					where = f
				if low <= TOUCH_MAX: touching += 1
			var bend := rad_to_deg(sk.get_bone_global_pose(sk.find_bone("lowerarm_" + side)).basis.y.angle_to(sk.get_bone_global_pose(sk.find_bone("hand_" + side)).basis.y))
			check(worst <= DEEP_MAX, "%s %s: nessun dito dentro l'arma (max %.1f mm %s; distanze %s)" % [id, side, worst, where, gaps])
			check(touching >= 3, "%s %s: la mano tocca l'arma con %d dita su 5" % [id, side, touching])
			check(bend <= WRIST_MAX, "%s %s: polso %.0f gradi" % [id, side, bend])
	if args.is_empty(): await _swings(p, arms)
	print("finger_contact_checks: %s (%d errori)" % ["OK" if fails == 0 else "FALLITO", fails])
	quit(1 if fails > 0 else 0)


## Nei colpi il gomito accompagna la mano: prima poteva ribaltarsi di 20-40 cm in un fotogramma.
func _swings(p: Node, arms: Node) -> void:
	var sk: Skeleton3D = arms.skeleton
	for id in ["axe", "katana", "machete", "sledgehammer"]:
		p.equip_id(id)
		await frames(50)
		var last := {}
		var worst := 0.0
		for shot in 3:
			p.stamina = 100.0
			p.melee.begin_charge()
			p.melee.release_attack()
			for i in 35:
				await process_frame
				for side in ["r", "l"]:
					var at := [sk.get_bone_global_pose(sk.find_bone("lowerarm_" + side)).origin, sk.get_bone_global_pose(sk.find_bone("hand_" + side)).origin]
					if last.has(side): worst = maxf(worst, at[0].distance_to(last[side][0]) - at[1].distance_to(last[side][1]))
					last[side] = at
		check(worst <= 0.08, "%s: nel colpo il gomito non scatta (%.1f cm a fotogramma oltre la mano)" % [id, worst * 100.0])
