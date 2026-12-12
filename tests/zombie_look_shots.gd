extends SceneTree
# Foto di ogni infetto e boss: davanti da vicino, tre quarti, di lato (la ferita al petto vista di taglio) e da lontano.
#   godot --path . --resolution 1280x720 -s res://tests/zombie_look_shots.gd -- <cartella>
# [nome, tipo, skin (vuota = quella del tipo), variante walker, arma del boss]
const SUBJECTS := [
	["walker_1", 0, "", 0, ""], ["walker_2", 0, "", 1, ""], ["walker_3", 0, "", 2, ""], ["walker_4", 0, "", 3, ""],
	["corridore", 1, "", 0, ""], ["sputatore", 4, "", 0, ""], ["bruto", 2, "", 0, ""], ["mutato", 3, "", 1, ""],
	["capomacello", 5, "res://art/zx_infected/BOSS_Sheriff_Abomination.glb", 0, "lamp"],
	["macellaio", 5, "res://art/zx_infected/BOSS_Subject_Zero.glb", 0, "cleaver"],
	["carceriere", 5, "", 0, ""],
	["mago", 5, "res://art/zx_infected/BOSS_Toxic_Matriarch.glb", 0, ""],
	["signore_teste", 5, "res://art/zx_infected/BOSS_Subject_Zero.glb", 0, "crown"],
]
const AT := Vector3(14, 140.02, -60)
# Camera rispetto ai piedi, in metri moltiplicati per la scala del modello; punto guardato all'altezza indicata.
const VIEWS := [[Vector3(0, 1.3, -1.25), 1.25], [Vector3(0, 1.2, -0.75), 1.12], [Vector3(-0.9, 1.35, -0.95), 1.2], [Vector3(-1.3, 1.3, -0.15), 1.2], [Vector3(1.5, 2.2, -7.5), 0.95]]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var folder: String = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(folder)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var world: Node3D = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	for i in 10: await process_frame
	root.get_node("Session").launch()
	world.automated = true
	for i in 30: await process_frame
	world.spawner.set_process(false)
	for e in world.targets:
		if is_instance_valid(e): e.queue_free()
	world.get_node("Interface").visible = false
	world.player.visible = false
	world.player.set_physics_process(false)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(100, 1, 100)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	world.add_child(floor_body)
	floor_body.global_position = Vector3(AT.x, 140.0, AT.z)
	var cam := Camera3D.new()
	cam.fov = 40.0
	world.add_child(cam)
	cam.current = true
	for row in SUBJECTS:
		var e: Node3D = world._spawn_enemy(AT, 100)
		e.model_variant = int(row[3]) - posmod(e.get_instance_id(), 4)
		e.custom_skin = row[2]
		e.boss_weapon = row[4]
		e.set_kind(int(row[1]))
		e._dress()
		e.set_physics_process(false)
		e.rotation.y = 0.0
		for i in 12: await process_frame
		var s: float = e.visual.scale.y
		var sheet := Image.create(480 * VIEWS.size(), 360, false, Image.FORMAT_RGB8)
		for k in VIEWS.size():
			var view: Array = VIEWS[k]
			# Davanti al modello è -Z (la faccia guarda -Z con rotation.y = 0).
			cam.global_position = e.global_position + Vector3(view[0].x, view[0].y, view[0].z) * s
			cam.look_at(e.global_position + Vector3.UP * float(view[1]) * s)
			await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_viewport().get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			var crop := img.get_region(Rect2i(160, 0, 960, 720))
			crop.resize(480, 360, Image.INTERPOLATE_BILINEAR)
			sheet.blit_rect(crop, Rect2i(0, 0, 480, 360), Vector2i(k * 480, 0))
		sheet.save_png(folder.path_join(str(row[0]) + ".png"))
		print("foto ", row[0], " skin ", e.skin_path())
		e.queue_free()
		await process_frame
	print("FINE")
	quit(0)
