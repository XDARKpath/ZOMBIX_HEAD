extends SceneTree
# Giro grafico da punti fissi: una foto e una misura di FPS per ogni parte visiva del gioco.
# Serve la finestra. godot --path . -s res://tests/graphics_tour.gd -- --out=C:/percorso --q=2 [--only=nome]
# Risultati: <out>/<nome>.png e <out>/fps.tsv (media, peggior frame, draw call, oggetti).
const RoadNet := preload("res://world/zona1_rifugio/roadnet.gd")
const Route := preload("res://world/campaign/route.gd")
const Village := preload("res://world/villaggio/villaggio_layout.gd")
const GunFx := preload("res://weapons/gun_fx.gd")
var world: Node3D
var p: CharacterBody3D
var cam: Camera3D
var out := "user://graphics_tour"
var quality := 2
var only := ""
var log_lines: Array[String] = ["foto\tfps_media\tfps_peggiore\tdraw_call\toggetti"]


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="): out = arg.substr(6)
		elif arg.begins_with("--q="): quality = int(arg.substr(4))
		elif arg.begins_with("--only="): only = arg.substr(7)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(out)
	world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	for i in 40: await process_frame
	await _save("00_menu", false)
	root.get_node("Session").launch()
	world.automated = true
	world.apply_quality_preset(quality)
	for i in 30: await process_frame
	p = world.player
	world.spawner.set_process(false)
	world.village.set_process(false)
	world.get_node("Interface").visible = false
	cam = Camera3D.new()
	cam.fov = 75
	world.add_child(cam)
	var c: Vector3 = Village.CENTER
	var tower: Node3D = world.rocca.entrance_node
	var town: Vector3 = Route.POINTS[1]
	# Esterni: cielo, nebbia, strade, erba, alberi, acqua, borgo, deserto.
	await _shot("01_cielo_controluce", Vector3(6, 1.7, -40), Vector3(10, 16, -220))
	await _shot("02_cielo_spalle_al_sole", Vector3(6, 1.7, -60), Vector3(0, 10, 120))
	await _shot("03_nebbia_statale", Vector3(26, 1.7, -130), Vector3(90, 1, -225))
	await _shot("04_montagne_lontane", Vector3(205, 1.7, -395), Vector3(160, 1, -495))
	await _shot("05_rifugio_ombre", Vector3(5, 1.7, -30), Vector3(5, 2, -46))
	await _shot("06_asfalto_bivio", Vector3(6, 1.8, -96), Vector3(7, 0.5, -150))
	await _shot("07_erba_ramo_bosco", Vector3(-22, 1.7, -66), Vector3(-58, 1, -88))
	await _shot("07b_prato_dall_alto", Vector3(-20, 7, -60), Vector3(-60, 0, -105))
	await _shot("07c_bosco_a_terra", Vector3(-110, 1.7, -190), Vector3(-150, 1.2, -215))
	await _shot("08_alberi_pista_rocca", Vector3(-160, 1.7, -222), Vector3(-205, 1, -242))
	await _shot("09_lago_e_pontile", Vector3(-4, 2.2, 4), Vector3(8, 0, 30))
	await _shot("10_rocca_esterno", tower.to_global(Vector3(2, 0.7, 17)), tower.to_global(Vector3(0, 1.5, 0)))
	await _shot("11_borgo_piazza", c + Vector3(15, 1.7, 13), c + Vector3(0, 1, 0))
	await _shot("12_borgo_via_est", c + Vector3(62, 1.7, 1), c + Vector3(20, 2, 0))
	await _shot("13_deserto_dune", Vector3(-250, 22, -1800), Vector3(-450, 4, -2300))
	await _shot("14_porto_secco", town + Vector3(30, 11, 38), town + Vector3(-8, 1, -6))
	# Personaggi, sangue e sparo, all'aperto davanti al rifugio.
	await _creatures()
	# Interni: Rocca (sopra e sotto) e Cripta, con l'ambiente che il gioco dà alla camera del giocatore.
	var r: Node3D = world.rocca
	await _inside("18_rocca_sala_grande", r.world_pos(Vector2i(-1, 4), r.UP + 0.2), r.world_pos(Vector2i(-1, 4), r.UP + 1.7), r.world_pos(Vector2i(3, 3), r.UP + 1.4))
	await _inside("19_rocca_prigioni", r.world_pos(Vector2i(-5, -5), 0.2), r.world_pos(Vector2i(-5, -5), 1.7), r.world_pos(Vector2i(-3, 1), 1.0))
	if r.cripta:
		r.cripta.enter(p)
		var start: Vector3 = p.global_position
		await _inside("20_cripta", start, start + Vector3(0, 1.5, 0), r.cripta.to_global(r.cripta.cell_pos(Vector2i(3, 1)) + Vector3(2, 1.2, 0)))
	var file := FileAccess.open(out.path_join("fps.tsv"), FileAccess.WRITE)
	file.store_string("\n".join(log_lines) + "\n")
	file.close()
	print("GIRO FINITO ", out)
	quit(0)


func _wanted(title: String) -> bool:
	if only == "": return true
	for prefix in only.split(","):
		if title.begins_with(prefix): return true
	return false


func _shot(title: String, eye: Vector3, look: Vector3) -> void:
	if not _wanted(title): return
	world.terrain.ensure_near([eye, look])
	p.reset_at(Vector3(eye.x, world.terrain.height(eye.x, eye.z) + 0.3, eye.z))
	p.visible = false
	p.set_physics_process(false)
	for i in 30: await process_frame
	# L'aria del deserto (zone2.gd) sfuma in ~3 s dalla posizione del giocatore: si aspetta che arrivi.
	if Route.desert(eye.x, eye.z) > 0.5: await create_timer(4.0).timeout
	var ground: float = world.terrain.height(eye.x, eye.z)
	cam.environment = null
	cam.global_position = Vector3(eye.x, maxf(eye.y, ground + 1.7), eye.z)
	cam.look_at(look)
	cam.current = true
	await _save(title, true)


func _inside(title: String, stand: Vector3, eye: Vector3, look: Vector3) -> void:
	if not _wanted(title): return
	p.set_physics_process(true)
	p.global_position = stand
	p.velocity = Vector3.ZERO
	for i in 40: await process_frame
	p.set_physics_process(false)
	p.visible = false
	cam.environment = p.rig.camera.environment
	cam.global_position = eye
	cam.look_at(look)
	cam.current = true
	await _save(title, true)


func _creatures() -> void:
	if not (_wanted("15") or _wanted("16") or _wanted("17")): return
	var spot := Vector3(4, 0, -62)
	world.terrain.ensure_near([spot])
	p.reset_at(spot + Vector3(0, 0.3, 6))
	p.visible = false
	p.set_physics_process(false)
	var row: Array[Node3D] = []
	seed(4242)
	for i in 3:
		var e: Node3D = world._spawn_enemy(spot + Vector3((i - 1) * 1.6, 0, -i * 0.8))
		row.append(e)
	for i in 4: await physics_frame
	for e in row: e.set_physics_process(false)
	for i in 30: await process_frame
	for e in row:
		e.set_physics_process(false)
		e.look_at(spot + Vector3(0, e.global_position.y, 6))
	var eye := spot + Vector3(0.6, 1.65, 3.2)
	cam.environment = null
	cam.global_position = Vector3(eye.x, world.terrain.height(eye.x, eye.z) + 1.65, eye.z)
	cam.look_at(row[1].global_position + Vector3.UP * 1.3)
	cam.current = true
	await _save("15_zombie_da_vicino", true)
	# Sangue e lesioni: colpi veri sul corpo.
	for e in row:
		if e.has_method("receive_hit"): e.receive_hit("torso", 18.0, Vector3(0, 0, -1), "pistol")
	for i in 4: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("16_sangue_e_lesioni.png"))
	print("FOTO 16_sangue_e_lesioni")
	# Sparo: lampo, fumo, scia e impatto, fotografati due frame dopo.
	var muzzle := cam.global_position + cam.global_basis * Vector3(0.25, -0.2, -0.8)
	var forward := -cam.global_basis.z
	GunFx.fire(world, "assault_rifle", muzzle, [row[1].global_position + Vector3.UP * 1.2], forward, cam.global_basis.x)
	# Il lampo vive 45 ms: si fotografa il primo frame disegnato dopo lo sparo.
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join("17_sparo.png"))
	print("FOTO 17_sparo")
	for e in row: e.queue_free()


func _save(title: String, measure: bool) -> void:
	for i in 10: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join(title + ".png"))
	if not measure:
		print("FOTO ", title)
		return
	# Tempo vero dei frame con la camera ferma: media e peggior frame su 150 frame.
	var worst := 0.0
	var total := 0.0
	var last := Time.get_ticks_usec()
	for i in 150:
		await process_frame
		var now := Time.get_ticks_usec()
		var ms := (now - last) / 1000.0
		last = now
		total += ms
		worst = maxf(worst, ms)
	var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var objects := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
	var line := "%s\t%.1f\t%.1f\t%d\t%d" % [title, 150000.0 / total, 1000.0 / worst, draws, objects]
	log_lines.append(line)
	print("FOTO ", line)
