extends SceneTree
# Primi piani delle dita in prima persona: per ogni arma la vista del giocatore e due camere vicine (mano destra, mano sinistra).
#   godot --path . --resolution 1280x720 --fixed-fps 30 -s res://tests/finger_shots.gd -- <cartella> [armi separate da virgola]
const W := 640
const H := 360
var folder := ""


func _init() -> void:
	call_deferred("_run")


func frames(n: int) -> void:
	for i in n: await process_frame


func grab() -> Image:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	img.resize(W, H, Image.INTERPOLATE_BILINEAR)
	return img


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	folder = args[0]
	var ids: Array = (args[1] if args.size() > 1 else "axe,pistol,assault_rifle,pump_shotgun,machete,katana").split(",")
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
	world.get_node("Interface").visible = false
	var gps = world.get_node("Interface").find_child("RouteGPS", true, false)
	if gps: gps.opened = false
	var p = world.player
	p.reset_at(Vector3(6, 0.1, 2))
	p.rig.yaw = PI
	p.rig.pitch = -0.05
	var arms = p.find_children("*", "", true, false).filter(func(n): return n.has_method("pda_in_hand"))[0]
	var sk: Skeleton3D = arms.skeleton
	var close := Camera3D.new()
	close.fov = 30.0
	close.near = 0.01
	world.add_child(close)
	for id in ids:
		if not p.owned.has(id): p.owned.append(id)
		p.equip_id(id)
		await frames(45)
		var sheet := Image.create(W * 3, H * 2, false, Image.FORMAT_RGB8)
		p.rig.camera.current = true
		await RenderingServer.frame_post_draw
		var full := root.get_viewport().get_texture().get_image()
		full.get_region(Rect2i(560, 300, 720, 420)).save_png(folder.path_join("fp_" + id + ".png"))
		sheet.blit_rect(await grab(), Rect2i(0, 0, W, H), Vector2i(0, 0))
		var cb: Basis = p.rig.camera.global_basis
		var cell := 1
		for k in 2:
			var hand: Vector3 = (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_r" if k == 0 else "hand_l"))).origin
			var side := 1.0 if k == 0 else -1.0
			for view in [Vector3(0.26 * side, 0.04, -0.06), Vector3(-0.10 * side, -0.16, -0.20)]:
				close.global_position = hand + cb * view
				close.look_at(hand, cb.y)
				close.current = true
				sheet.blit_rect(await grab(), Rect2i(0, 0, W, H), Vector2i(W * (cell % 3), H * (cell / 3)))
				cell += 1
		sheet.save_png(folder.path_join("dita_" + id + ".png"))
	print("FINE")
	quit(0)
