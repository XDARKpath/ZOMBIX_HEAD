extends SceneTree
# Mani e armi da fuoco, prove di accettazione dei principi ricavati da How to Fish (note_reverse_engineering §8):
#  8.1 peso di presa della sinistra: sulla presa a peso 1, nessun salto del palmo nei cambi d'azione (pompa, ricarica
#      interrotta, GPS a metà ricarica, raccolta);
#  8.2 un solo scrittore finale per osso, anche con calcio + ricarica + ispezione nello stesso fotogramma;
#  8.3 cambio arma con discesa: mai due armi, il modello cambia solo con l'arma fuori quadro;
#  8.5 scossa su molla a passo fisso: stessa curva a 30 e a 144 FPS;
#  armi da fuoco: dispersione (passo, salto, mira, colpi ravvicinati), mira fluida, ricarica tattica e interrompibile.
# Va in finestra: godot --path ZOMBIX_HEAD --resolution 1280x720 -s res://tests/hands_transition_checks.gd
const Arsenal := preload("res://weapons/zx_arsenal.gd")
const PALM_ON_GRIP := 1.0     # cm, a peso di presa 1
const PALM_JUMP := 3.0        # cm fra due fotogrammi durante una transizione
var failures := 0
var world: Node3D
var p: CharacterBody3D
var fpw: Node3D
var fa: Node3D
# Misure (membri: le lambda catturano i locali per valore)
var on_grip_worst := 0.0
var on_grip_n := 0
var jump_worst := 0.0
var jump_n := 0
var _last_palm := Vector3.INF


func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	print("PASS " if ok else "FAIL ", message)
	if not ok: failures += 1
func frames(n: int) -> void:
	for i in n: await process_frame


func run() -> void:
	_shake_rate()
	world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	current_scene = world
	world.automated = true
	root.get_node("Session").launch()
	await create_timer(2.0).timeout
	p = world.player
	if world.get("spawner"): world.spawner.set_process(false)
	for e in world.targets: e.set_physics_process(false)
	var gps = world.get_node("Interface").find_child("RouteGPS", true, false)
	if gps: gps.opened = false
	fpw = p.rig.camera.get_node("Viewmodel")
	fa = fpw.arms_vm
	p.reset_at(Vector3(6, 0.1, 2))
	p.rig.yaw = PI
	await frames(20)
	await _pump_turning()
	await _gps_mid_reload(gps)
	await _pickup_transition()
	await _one_writer()
	await _swap_123()
	await _spread_checks()
	await _ads_fov()
	await _reload_rules()
	print("hands_transition_checks: %s (%d errori)" % ["OK" if failures == 0 else "FALLITO", failures])
	quit(1 if failures else 0)


func _equip(id: String) -> void:
	if not p.owned.has(id): p.owned.append(id)
	if not p.hotbar.has(id):
		p.inventory_slots = 9
		p.hotbar[p.hotbar.find("")] = id
	p.select_slot(p.hotbar.find(id))
	p.magazine = Arsenal.magazine(id)


## Un fotogramma: palmo sinistro (spazio dello scheletro FP) contro il bersaglio, e salto rispetto al fotogramma prima.
func _sample_left() -> void:
	if not fa.visible or fa._motion == null and fa.pda_w <= 0.0:
		_last_palm = Vector3.INF
		return
	var sk: Skeleton3D = fa.skeleton
	var hand: Transform3D = sk.get_bone_global_pose(sk.find_bone("hand_l"))
	if fa.left_weight >= 1.0 and fa._lh_kind != "" and not fa._lh_kind.begins_with("clip"):
		on_grip_worst = maxf(on_grip_worst, hand.origin.distance_to(fa.left_goal.origin) * 100.0)
		on_grip_n += 1
	if _last_palm != Vector3.INF and fa.left_weight < 1.0:
		# Salto riportato a un fotogramma da 1/60 s: la prova non deve dipendere dagli FPS della macchina.
		jump_worst = maxf(jump_worst, hand.origin.distance_to(_last_palm) * 100.0 / maxf(root.get_process_delta_time() * 60.0, 1.0))
		jump_n += 1
	_last_palm = hand.origin


func _reset_left() -> void:
	on_grip_worst = 0.0
	on_grip_n = 0
	jump_worst = 0.0
	jump_n = 0
	_last_palm = Vector3.INF


## 8.1: pompa, cinque colpi di fila girando la vista a 180°/s.
func _pump_turning() -> void:
	_equip("pump_shotgun")
	await frames(40)
	_reset_left()
	var shots := 0
	var guard := 0
	while shots < 5 and guard < 900:
		guard += 1
		p.rig.yaw += deg_to_rad(180.0) * root.get_process_delta_time()
		if not p.melee.attacking and fa._motion and fa._motion._cycle < 0.0 and p.magazine > 0:
			if p.melee.begin_charge() and p.melee.release_attack(): shots += 1
		await process_frame
		_sample_left()
	await frames(40)
	check(shots == 5, "Pompa: cinque colpi girando la vista (%d)" % shots)
	check(on_grip_n >= 20 and on_grip_worst <= PALM_ON_GRIP, "8.1 pompa: a peso 1 il palmo sinistro sta sulla presa (max %.2f cm su %d)" % [on_grip_worst, on_grip_n])
	check(jump_worst <= PALM_JUMP, "8.1 pompa: nessun salto del palmo nei cambi d'azione (max %.2f cm su %d)" % [jump_worst, jump_n])


## 8.1 + GPS sul rig v3: a metà ricarica si apre il GPS, la sinistra va sul PDA e torna, senza salti né cambio di rig.
func _gps_mid_reload(gps) -> void:
	_equip("assault_rifle")
	await frames(40)
	_reset_left()
	p.magazine = 0
	p.reload_weapon()
	while p.reload_left > p.reload_total * 0.5:
		await process_frame
		_sample_left()
	var rig_swaps := 0
	gps.opened = true
	for i in 70:
		await process_frame
		_sample_left()
		if fpw.arms.visible: rig_swaps += 1
	var on_pda: bool = fa._lh_kind == "pda" and fa.left_weight >= 1.0
	gps.opened = false
	for i in 70:
		await process_frame
		_sample_left()
	check(rig_swaps == 0, "GPS a metà ricarica: restano le braccia v3, nessun vecchio rig (%d fotogrammi)" % rig_swaps)
	check(on_pda, "GPS: la sinistra arriva sul PDA col peso di presa")
	check(on_grip_worst <= PALM_ON_GRIP, "8.1 GPS: a peso 1 il palmo sta sul bersaglio (max %.2f cm su %d)" % [on_grip_worst, on_grip_n])
	check(jump_worst <= PALM_JUMP, "8.1 GPS: nessun salto del palmo all'apertura e alla chiusura (max %.2f cm su %d)" % [jump_worst, jump_n])


## 8.1 raccolta: la sinistra lascia l'arma per la clip e torna, partendo dalla posa vera.
func _pickup_transition() -> void:
	_equip("assault_rifle")
	await frames(40)
	_reset_left()
	fa.play_interact("Interact_Pickup")
	var last_goal := Vector3.INF
	for i in 110:
		await process_frame
		var sk: Skeleton3D = fa.skeleton
		var palm: Vector3 = sk.get_bone_global_pose(sk.find_bone("hand_l")).origin
		var goal: Vector3 = fa.left_goal.origin
		# Nella raccolta il bersaglio è la clip, che corre da sola: conta solo il salto in più rispetto al bersaglio.
		if _last_palm != Vector3.INF and last_goal != Vector3.INF and fa.left_weight < 1.0:
			var extra: float = maxf(0.0, palm.distance_to(_last_palm) - goal.distance_to(last_goal)) * 100.0
			jump_worst = maxf(jump_worst, extra / maxf(root.get_process_delta_time() * 60.0, 1.0))
		_last_palm = palm
		last_goal = goal
	check(jump_worst <= PALM_JUMP, "8.1 raccolta: niente salti all'inizio e alla fine della clip (max %.2f cm oltre la clip)" % jump_worst)


## 8.2: calcio + ricarica + ispezione nello stesso fotogramma: per ogni osso del braccio l'ultima scrittura è quella del registro.
func _one_writer() -> void:
	_equip("assault_rifle")
	await frames(30)
	var bones := ["upperarm_l", "lowerarm_l", "hand_l", "upperarm_r", "lowerarm_r", "hand_r"]
	var sk: Skeleton3D = fa.skeleton
	var bad := [0]
	var seen := [0]
	var probe := func() -> void:
		if not fa.visible: return
		for b in bones:
			var id := sk.find_bone(b)
			var row = fa._writes.get(Vector2i(id, 0))
			if row == null: continue
			seen[0] += 1
			if not (sk.get_bone_pose_rotation(id) as Quaternion).is_equal_approx(row[2]): bad[0] += 1
	sk.skeleton_updated.connect(probe)
	p.magazine = 5
	fa.inspect()
	p.reload_weapon()
	p.melee.perform_kick()
	for i in 60: await process_frame
	sk.skeleton_updated.disconnect(probe)
	var names: Array = []
	for b in bones: names.append(fa.writers.get(b + ":rot", "-"))
	check(seen[0] > 100 and bad[0] == 0, "8.2 un solo scrittore finale per osso del braccio (%d letture, %d diverse dal registro; ultimi: %s)" % [seen[0], bad[0], ", ".join(names)])
	p.reload_left = 0.0
	await frames(20)


## 8.3: 1 -> 2 -> 1 in 0,3 s e poi un cambio completo: mai due armi a schermo, il modello cambia solo fuori quadro.
func _swap_123() -> void:
	_equip("pistol")
	_equip("assault_rifle")
	await frames(40)
	var cam: Camera3D = p.rig.camera
	var size: Vector2 = root.get_visible_rect().size
	var two := 0
	var bad_swaps := 0
	var swaps := 0
	var last: int = fa.swapped_at
	var plan := [[0.0, "pistol"], [0.15, "assault_rifle"], [0.3, "pistol"]]
	var t := 0.0
	var hand_screen_y := 0.0
	while t < 1.6:
		for row in plan:
			if t >= float(row[0]) and t - root.get_process_delta_time() < float(row[0]): p.select_slot(p.hotbar.find(row[1]))
		await process_frame
		t += root.get_process_delta_time()
		var shown := 0
		if fa.visible and fa.item and fa.item.is_visible_in_tree(): shown += 1
		if fpw.bow_vm.visible: shown += 1
		if fpw.anchor.visible and fpw.item and fpw.item.is_visible_in_tree(): shown += 1
		if shown > 1: two += 1
		if fa.swapped_at != last:
			swaps += 1
			last = fa.swapped_at
			# Al cambio l'arma vecchia (e la mano) era già sotto il bordo dello schermo.
			if hand_screen_y < size.y: bad_swaps += 1
		var sk: Skeleton3D = fa.skeleton
		var hand: Vector3 = sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_r")).origin
		hand_screen_y = cam.unproject_position(hand).y if not cam.is_position_behind(hand) else 99999.0
	check(two == 0, "8.3 mai due armi a schermo (%d fotogrammi)" % two)
	check(swaps >= 1 and bad_swaps == 0, "8.3 il modello cambia solo con l'arma fuori quadro (%d cambi, %d in vista)" % [swaps, bad_swaps])


## 8.5: la scossa è una molla a passo fisso: a 30 e a 144 FPS stesso picco e stessa durata (entro il 10%).
func _shake_rate() -> void:
	var rows := []
	for fps in [30.0, 144.0]:
		var rig: Node3D = load("res://player/camera_rig/camera_rig.gd").new()
		seed(7)
		rig.add_shake(0.5)
		var peak := 0.0
		var last_big := 0.0
		var t := 0.0
		while t < 1.0:
			rig.step_shake(1.0 / fps)
			t += 1.0 / fps
			var m: float = rig.shake_p.length()
			peak = maxf(peak, m)
			if m > 0.0005: last_big = t
		rows.append([peak, last_big])
		rig.free()
	var dp: float = absf(rows[0][0] - rows[1][0]) / maxf(rows[1][0], 0.0001)
	# La durata a 30 FPS si legge a passi di 33 ms: lo scarto ammesso è il 10% o un fotogramma da 30.
	var dd: float = absf(rows[0][1] - rows[1][1]) / maxf(rows[1][1], 0.0001)
	var dd_ok: bool = dd < 0.10 or absf(rows[0][1] - rows[1][1]) <= 1.0 / 30.0 + 0.001
	check(dp < 0.10 and dd_ok, "8.5 scossa uguale a 30 e 144 FPS: picco %.4f / %.4f rad, durata %.2f / %.2f s" % [rows[0][0], rows[1][0], rows[0][1], rows[1][1]])


## Dispersione: da fermo e mirando è minima, camminando e saltando cresce, i colpi ravvicinati la allargano e poi torna.
func _spread_checks() -> void:
	_equip("assault_rifle")
	await frames(30)
	p.melee.bloom = 0.0
	var still: float = p.melee.gun_spread()
	p.melee.ads_forced = true
	await frames(20)
	var aimed: float = p.melee.gun_spread()
	p.melee.ads_forced = false
	await frames(20)
	p.velocity = Vector3(4, 0, 0)
	var moving: float = p.melee.gun_spread()
	p.velocity = Vector3.ZERO
	p.try_jump()
	var air := 0.0
	for i in 40:
		await physics_frame
		if not p.is_on_floor(): air = maxf(air, p.melee.gun_spread())
	await frames(60)
	p.melee.bloom = 0.0
	for i in 6:
		p.melee._shot_done = false
		p.melee._gun_shot()
	var bloomed: float = p.melee.gun_spread()
	await create_timer(1.0).timeout
	var after: float = p.melee.gun_spread()
	print("dispersione (rad): ferma %.4f, mira %.4f, passo %.4f, salto %.4f, 6 colpi %.4f, 1 s dopo %.4f" % [still, aimed, moving, air, bloomed, after])
	check(aimed < still * 0.5, "Mirando la dispersione scende sotto metà")
	check(moving > still and air > moving, "Camminando cresce e in salto di più")
	check(bloomed > still * 1.5 and after < bloomed * 0.1 + still, "I colpi ravvicinati la allargano e poi torna")


## Mira fluida: lo zoom segue la mira delle braccia nello stesso fotogramma, senza un secondo ritardo.
func _ads_fov() -> void:
	_equip("assault_rifle")
	await frames(40)
	p.melee.ads_forced = true
	var worst := 0.0
	for i in 30:
		await process_frame
		var cam: Camera3D = p.rig.camera
		worst = maxf(worst, absf(cam.fov - (p.rig._base_fov - 20.0 * p.rig.aim_amount)))
	var full: bool = p.rig.aim_amount > 0.99
	p.melee.ads_forced = false
	await frames(30)
	check(full and worst < 0.01, "Mira: lo zoom segue la mira (scarto %.3f°)" % worst)


## Ricarica: tattica col colpo in canna (pieno + 1), da vuoto pieno, e il grilletto la interrompe se ci sono colpi.
func _reload_rules() -> void:
	_equip("assault_rifle")
	await frames(30)
	var full: int = Arsenal.magazine("assault_rifle")
	p.magazine = 10
	p.reload_weapon()
	while p.reload_left > 0.0: await physics_frame
	check(p.magazine == full + 1, "Ricarica tattica: il colpo in canna resta (%d/%d)" % [p.magazine, full])
	p.magazine = 0
	p.reload_weapon()
	while p.reload_left > 0.0: await physics_frame
	check(p.magazine == full, "Ricarica da vuoto: caricatore pieno (%d/%d)" % [p.magazine, full])
	p.magazine = 10
	p.reload_weapon()
	await frames(10)
	p.melee.begin_charge()
	await frames(2)
	check(p.reload_left <= 0.0 and p.magazine == 10, "Il grilletto interrompe la ricarica e i colpi restano (%d)" % p.magazine)
