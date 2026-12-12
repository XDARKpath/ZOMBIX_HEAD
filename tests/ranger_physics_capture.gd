extends SceneTree
# Foto in sequenza della fisica del 4×4 sulla statale vera (finestra propria, nessun input al PC):
# spunto, frenata col muso giù, curva con rollio, asse da 28 cm, salto da una rampa.
# Accanto alle foto scrive valori.csv: scatto, fase, velocità, beccheggio, rollio, affondamento, quota, a terra.
# godot --path . --resolution 1280x720 -s res://tests/ranger_physics_capture.gd -- --out=<cartella>
const Route := preload("res://world/campaign/route.gd")
var world: Node3D
var car: CharacterBody3D
var cam: Camera3D
var cmd := Vector2.ZERO
var out := ""
var shot := 0
var label := ""
var every := 6
var tick := 0
var view := Vector3(4.5, 2.0, 7.5)


func _initialize() -> void:
	call_deferred("run")


func _feed() -> void:
	if not car: return
	car.drive_input = cmd; car.input_age = 0.0
	var want: Vector3 = car.to_global(view)
	cam.global_position = want if cam.global_position.distance_to(want) > 30.0 else cam.global_position.lerp(want, 0.15)
	cam.look_at(car.global_position + Vector3.UP * 0.9)


func frame() -> void:
	await physics_frame
	tick += 1
	if tick % every != 0: return
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(out.path_join("%03d_%s.png" % [shot, label]))
	var f := FileAccess.open(out.path_join("valori.csv"), FileAccess.READ_WRITE if FileAccess.file_exists(out.path_join("valori.csv")) else FileAccess.WRITE)
	f.seek_end()
	f.store_line("%d,%s,%.2f,%.4f,%.4f,%.4f,%.3f,%d" % [shot, label, car.speed, car.visual.dyn.x, car.visual.dyn.y, car.visual.dyn.z, car.global_position.y, int(car.is_on_floor())])
	f.close()
	shot += 1


func run_for(seconds: float, steer: float, throttle: float, cap := 99.0) -> void:
	for i in int(seconds * 60.0):
		cmd = Vector2(steer, -throttle if (throttle <= 0.0 or car.speed < cap) else 0.0)
		await frame()


## Primo rettilineo della statale dopo "from": direzione costante (< 3°) e quasi piano (< 1,2 m) per 130 m.
func straight(from: Vector3) -> Array:
	var T := preload("res://world/campaign/terrain.gd")
	var pts: Array = Route.road_points()
	var start := 0
	for i in pts.size():
		if (pts[i] as Vector3).distance_to(from) < (pts[start] as Vector3).distance_to(from): start = i
	for i in range(start, pts.size()):
		var a: Vector3 = Route.nearest_road(pts[i])
		var d: Vector3 = Route.road_direction(a)
		var ok := true
		var lo := INF; var hi := -INF
		for k in range(0, 14):
			var q: Vector3 = a + d * (k * 10.0)
			var on: Vector3 = Route.nearest_road(q)
			if Vector2(on.x - q.x, on.z - q.z).length() > 1.5 or Route.road_direction(on).angle_to(d) > deg_to_rad(3.0): ok = false; break
			var h: float = T.ground_height(q.x, q.z)
			lo = minf(lo, h); hi = maxf(hi, h)
		if ok and hi - lo < 1.2: return [a, d]
	return [Route.nearest_road(from + Route.road_direction(from) * 260.0), Route.road_direction(from)]


func slab(size: Vector3, at: Vector3, yaw: float, pitch: float, color: Color) -> void:
	var b := StaticBody3D.new(); b.collision_layer = 1
	var s := CollisionShape3D.new(); var sh := BoxShape3D.new(); sh.size = size; s.shape = sh; b.add_child(s)
	var m := MeshInstance3D.new(); var bm := BoxMesh.new(); bm.size = size; m.mesh = bm
	var mat := StandardMaterial3D.new(); mat.albedo_color = color; m.material_override = mat; b.add_child(m)
	world.add_child(b); b.global_position = at; b.rotation = Vector3(pitch, yaw, 0)


func run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	for i in 10: await process_frame
	root.get_node("Session").launch()
	world.automated = true
	for i in 30: await physics_frame
	world.spawner.set_process(false)
	for e in world.targets:
		if is_instance_valid(e): e.set_physics_process(false); e.global_position += Vector3(0, -400, 0)
	if world.has_node("Interface"): world.get_node("Interface").visible = false
	car = world.expedition.car
	world.expedition.collected = [true, true, true]; world.expedition.stage = 2; car.repaired = true
	var road: Vector3 = Route.nearest_road(Vector3(40, 0, -320))
	var dir: Vector3 = Route.road_direction(road)
	world.terrain.ensure_near([road, road + dir * 150.0, road + dir * 300.0])
	var yaw := atan2(-dir.x, -dir.z)
	car.position = road + Vector3.UP * 0.4; car.rotation.y = yaw; car.speed = 0.0; car.velocity = Vector3.ZERO; car.safe_position = car.position
	var drv: CharacterBody3D = load("res://player/player.tscn").instantiate()
	drv.local_control = false; drv.name = "FakeDriver"; world.add_child(drv)
	drv.rig.controls_enabled = false; drv.rig.set_physics_process(false); drv.rig.camera.current = false
	world.actors[2] = drv; drv.reset_at(car.to_global(Vector3(-2.0, 0.3, 0)))
	for i in 5: await physics_frame
	car.interact(2)
	cam = Camera3D.new(); world.add_child(cam); cam.current = true; cam.fov = 60.0
	cam.global_position = car.to_global(view)
	physics_frame.connect(_feed)
	for i in 60: await physics_frame
	label = "spunto"; await run_for(4.5, 0, 1)
	label = "frenata"; await run_for(2.5, 0, -1)
	label = "riparte"; await run_for(3.0, 0, 1, 12.0)
	view = Vector3(0.0, 2.2, 8.5)
	label = "curva"; await run_for(3.0, -1, 1, 12.0)
	label = "raddrizza"; await run_for(1.5, 0, 0)
	# Asse da 28 cm e rampa sulla statale, più avanti: il 4×4 riparte fermo sulla mezzeria, lontano dagli alberi.
	var pick: Array = straight(road)
	var road2: Vector3 = pick[0]
	var dir2: Vector3 = pick[1]
	world.terrain.ensure_near([road2, road2 + dir2 * 80.0, road2 + dir2 * 140.0])
	car.position = road2 + Vector3.UP * 0.4; car.rotation.y = atan2(-dir2.x, -dir2.z)
	car.speed = 0.0; car.velocity = Vector3.ZERO; car.yaw_rate = 0.0; car.safe_position = car.position
	cam.global_position = car.to_global(Vector3(6.5, 2.6, 2.0))
	for i in 60: await physics_frame
	var f: Vector3 = -car.global_basis.z
	var at: Vector3 = car.global_position
	var h: float = world.terrain.height(at.x + f.x * 25.0, at.z + f.z * 25.0)
	slab(Vector3(6, 0.28, 0.4), Vector3(at.x + f.x * 25.0, h + 0.14, at.z + f.z * 25.0), car.rotation.y, 0.0, Color("8a6a43"))
	var rz := 80.0
	var hr: float = world.terrain.height(at.x + f.x * rz, at.z + f.z * rz)
	slab(Vector3(6, 0.5, 10.4), Vector3(at.x + f.x * rz, hr + 1.1, at.z + f.z * rz), car.rotation.y, deg_to_rad(15.0), Color("6d6f73"))
	view = Vector3(6.5, 2.6, 2.0)
	label = "asse"; await run_for(5.5, 0, 1, 6.0)
	every = 4
	label = "salto"; await run_for(6.0, 0, 1, 18.0)
	label = "atterra"; await run_for(2.0, 0, -1)
	print("CAPTURE foto ", shot, " in ", out)
	quit(0)
