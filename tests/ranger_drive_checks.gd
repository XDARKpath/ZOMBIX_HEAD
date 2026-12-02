extends SceneTree
# Fisica del 4×4 su una piattaforma piatta di prova (y=150, sopra la Zona 1), con l'input di un conducente remoto
# (valori esatti). Misura e controlla: 0-50 km/h, frenata, raggio a passo d'uomo, curva veloce al limite di aderenza
# (sottosterzo, niente testacoda), rollio e beccheggio delle sospensioni, gradino da 30 cm, salto da una rampa,
# muretto e sbarramento che fermano. Stampa una riga "MISURA" per ogni grandezza.
# godot --headless --path . -s res://tests/ranger_drive_checks.gd
const Y := 150.0
const C := Vector3(0, Y, -150)
const G := 9.8
var world: Node3D
var car: CharacterBody3D
var cmd := Vector2.ZERO
var results := {}


func _initialize() -> void:
	call_deferred("run")


func _feed() -> void:
	if car: car.drive_input = cmd; car.input_age = 0.0


func wait(n: int) -> void:
	for i in n: await physics_frame


func box(size: Vector3, at: Vector3) -> void:
	var b := StaticBody3D.new(); b.collision_layer = 1; b.collision_mask = 0
	var s := CollisionShape3D.new(); var sh := BoxShape3D.new(); sh.size = size; s.shape = sh; b.add_child(s)
	world.add_child(b); b.global_position = at


func wedge(length: float, deg: float, at: Vector3) -> float:
	var h := length * tan(deg_to_rad(deg))
	var b := StaticBody3D.new(); b.collision_layer = 1
	var s := CollisionShape3D.new(); var sh := ConvexPolygonShape3D.new()
	sh.points = PackedVector3Array([Vector3(-4, 0, 0), Vector3(4, 0, 0), Vector3(-4, 0, -length), Vector3(4, 0, -length), Vector3(-4, h, -length), Vector3(4, h, -length)])
	s.shape = sh; b.add_child(s); world.add_child(b); b.global_position = at
	return h


func place(at: Vector3, yaw := 0.0) -> void:
	cmd = Vector2.ZERO
	car.position = at; car.rotation.y = yaw; car.speed = 0.0; car.velocity = Vector3.ZERO; car.yaw_rate = 0.0
	car.safe_position = at
	await wait(40)


func check(name: String, ok: bool) -> void:
	results[name] = ok
	print("RANGER_DRIVE ", "PASS " if ok else "FAIL ", name)


func measure(name: String, value) -> void:
	print("MISURA ", name, " ", value)


## Porta il 4×4 a v (m/s) col gas e poi la tiene con un controllo semplice.
func reach(v: float) -> void:
	cmd = Vector2(0, -1)
	var t := 0
	while car.speed < v and t < 1200: await physics_frame; t += 1


func hold(v: float, steer: float, frames: int) -> void:
	for i in frames:
		cmd = Vector2(steer, -1.0 if car.speed < v else 0.0)
		await physics_frame


## Curva a sterzo pieno a velocità quasi costante: raggio del cerchio, accelerazione laterale, angolo di deriva, rollio.
func circle(v: float) -> Dictionary:
	await place(C + Vector3(0, 0.3, 120), 0)
	await reach(v)
	await hold(v, -1.0, 150)
	var pts: Array = []; var turned := 0.0; var prev: float = car.rotation.y; var t := 0; var slip := 0.0; var roll := 0.0
	while absf(turned) < TAU and t < 4000:
		cmd = Vector2(-1.0, -1.0 if car.speed < v else 0.0)
		await physics_frame; t += 1
		turned += wrapf(car.rotation.y - prev, -PI, PI); prev = car.rotation.y
		pts.append(Vector2(car.position.x, car.position.z))
		var fwd: Vector3 = -car.global_basis.z
		var flat := Vector3(car.velocity.x, 0, car.velocity.z)
		if flat.length() > 0.5: slip = maxf(slip, fwd.angle_to(flat))
		roll += car.visual.dyn.y
	var diam := 0.0
	for i in pts.size():
		diam = maxf(diam, (pts[i] as Vector2).distance_to(pts[(i + pts.size() / 2) % pts.size()]))
	var r := diam / 2.0
	return {"raggio": r, "a_lat": car.speed * car.speed / maxf(r, 0.01), "deriva": slip, "rollio": roll / maxf(t, 1)}


## Guida dritta a v verso z=-60 dal centro; true se passa oltre l'ostacolo. Registra il minimo dell'affondamento.
func crosses(x: float, v: float) -> Array:
	await place(C + Vector3(x, 0.3, 100), 0)
	await reach(v)
	var t := 0; var heave := 0.0
	while t < 600:
		cmd = Vector2(0, -1.0 if car.speed < v else 0.0)
		await physics_frame; t += 1
		heave = minf(heave, car.visual.dyn.z)
		if car.position.z < C.z + 56.0: return [true, heave]
		if t > 60 and car.speed < 0.5: return [false, heave]
	return [false, heave]


func run() -> void:
	world = load("res://world/zona1_rifugio/zombix.tscn").instantiate()
	root.add_child(world)
	for i in 10: await process_frame
	root.get_node("Session").launch()
	world.automated = true
	await wait(30)
	world.spawner.set_process(false)
	for e in world.targets:
		if is_instance_valid(e): e.set_physics_process(false); e.global_position += Vector3(0, -400, 0)
	car = world.expedition.car
	world.expedition.collected = [true, true, true]; world.expedition.stage = 2
	car.repaired = true
	box(Vector3(300, 1, 300), C - Vector3(0, 0.5, 0))
	await place(C + Vector3(0, 0.3, 100), 0)
	var drv: CharacterBody3D = load("res://player/player.tscn").instantiate()
	drv.local_control = false; drv.name = "FakeDriver"; world.add_child(drv)
	drv.rig.controls_enabled = false; drv.rig.set_physics_process(false); drv.rig.camera.current = false
	world.actors[2] = drv; drv.reset_at(car.to_global(Vector3(-2.0, 0.3, 0))); await wait(5)
	check("conducente seduto", car.interact(2))
	physics_frame.connect(_feed)

	# Spunto: 0-50 km/h e beccheggio (il muso si alza partendo).
	await place(C + Vector3(-120, 0.3, 140), 0)
	cmd = Vector2(0, -1)
	var t := 0; var squat := 0.0
	while car.speed < 50.0 / 3.6 and t < 900: await physics_frame; t += 1; squat = maxf(squat, car.visual.dyn.x)
	var t50 := t / 60.0
	measure("0-50 km/h s", snappedf(t50, 0.01))
	measure("muso su allo spunto gradi", snappedf(rad_to_deg(squat), 0.01))
	check("0-50 km/h in %.2f s (3–6, pick-up pesante)" % t50, t50 > 3.0 and t50 < 6.0)
	while car.speed < 23.0 and t < 2400: await physics_frame; t += 1
	measure("0-83 km/h s", snappedf(t / 60.0, 0.01))
	# Frenata da 22 m/s (80 km/h) con S: spazio e muso che si abbassa. 24 m/s è un asintoto: non ci si arriva in pista.
	await place(C + Vector3(-100, 0.3, 140), 0)
	await reach(22.0)
	cmd = Vector2(0, 1)
	var start: Vector3 = car.position; var dive := 0.0; t = 0
	while car.speed > 0.0 and t < 600: await physics_frame; t += 1; dive = minf(dive, car.visual.dyn.x)
	var brake := start.distance_to(car.position)
	cmd = Vector2.ZERO
	measure("frenata da 22 m/s m", snappedf(brake, 0.1))
	measure("muso giù in frenata gradi", snappedf(rad_to_deg(dive), 0.01))
	check("S frena da 22 m/s in %.1f m (24–34: 22²/(2·0,9g) = 27 m)" % brake, brake > 24.0 and brake < 34.0)
	check("in frenata il muso si abbassa (%.1f°, 1–5)" % rad_to_deg(-dive), -dive > deg_to_rad(1.0) and -dive < deg_to_rad(5.0))
	# Raggio a passo d'uomo (sterzo a bicicletta, ben sotto il limite di aderenza).
	var slow: Dictionary = await circle(3.0)
	measure("raggio a 3 m/s m", snappedf(slow.raggio, 0.01))
	check("raggio a 3 m/s %.2f m (4–5,2)" % slow.raggio, slow.raggio > 4.0 and slow.raggio < 5.2)
	# Curva media: rollio verso l'esterno.
	var mid: Dictionary = await circle(10.0)
	measure("curva a 10 m/s: raggio m, a_lat g, rollio gradi", [snappedf(mid.raggio, 0.1), snappedf(mid.a_lat / G, 0.01), snappedf(rad_to_deg(mid.rollio), 0.01)])
	check("in curva a sinistra la carrozzeria rolla verso destra (%.1f°, 2–7)" % rad_to_deg(-mid.rollio), -mid.rollio > deg_to_rad(2.0) and -mid.rollio < deg_to_rad(7.0))
	# Curva veloce: aderenza al limite, si allarga (sottosterzo) e il muso segue la traiettoria.
	var fast: Dictionary = await circle(20.0)
	measure("curva a 20 m/s: raggio m, a_lat g, deriva gradi", [snappedf(fast.raggio, 0.1), snappedf(fast.a_lat / G, 0.01), snappedf(rad_to_deg(fast.deriva), 0.1)])
	check("a 20 m/s la curva si allarga a %.0f m (a_lat %.2f g ≤ 0,9)" % [fast.raggio, fast.a_lat / G], fast.a_lat / G <= 0.92 and fast.raggio > 35.0)
	check("niente testacoda: deriva massima %.1f° (< 6)" % rad_to_deg(maxf(slow.deriva, fast.deriva)), maxf(slow.deriva, fast.deriva) < deg_to_rad(6.0))
	# Ostacoli trasversali.
	box(Vector3(7, 0.28, 0.3), C + Vector3(-120, 0.14, 60))
	box(Vector3(7, 0.5, 0.3), C + Vector3(-96, 0.25, 60))
	box(Vector3(6.5, 1.2, 0.8), C + Vector3(-84, 0.6, 60)) # come world/campaign/roadblocks.gd
	var step: Array = await crosses(-120, 5.0)
	measure("gradino 0,28 m a 5 m/s: passa, affondamento cm", [step[0], snappedf(step[1] * 100.0, 0.1)])
	check("gradino 0,28 m superato a 5 m/s, con un colpo alle sospensioni (%.1f cm)" % (step[1] * 100.0), step[0] and step[1] < -0.005)
	check("muretto 0,5 m ferma a 15 m/s", not (await crosses(-96, 15.0))[0])
	check("sbarramento stradale ferma a 20 m/s", not (await crosses(-84, 20.0))[0])
	# Salto: rampa di 15° lunga 10 m presa a ~20 m/s.
	var ramp_at := C + Vector3(60, 0, -20)
	var top := wedge(10.0, 15.0, ramp_at)
	await place(C + Vector3(60, 0.3, 140), 0)
	var air := 0; var peak := 0.0; var landed := false; var flew := 0.0; var land_heave := 0.0; var takeoff := Vector3.ZERO
	t = 0
	while t < 900:
		cmd = Vector2(0, -1.0 if car.speed < 20.0 else 0.0)
		await physics_frame; t += 1
		if car.position.z < ramp_at.z - 10.0:
			if not car.is_on_floor():
				if air == 0: takeoff = car.position
				air += 1; peak = maxf(peak, car.position.y - (ramp_at.y + top))
			elif air > 0 and not landed:
				landed = true; flew = Vector2(car.position.x, car.position.z).distance_to(Vector2(takeoff.x, takeoff.z))
			if landed: land_heave = minf(land_heave, car.visual.dyn.z)
			if landed and t > 0 and car.position.z < ramp_at.z - 10.0 - flew - 20.0: break
	measure("salto: in volo s, quota sopra la rampa m, lungo m, compressione all'atterraggio cm", [snappedf(air / 60.0, 0.01), snappedf(peak, 0.01), snappedf(flew, 0.1), snappedf(land_heave * 100.0, 0.1)])
	check("dalla rampa decolla e atterra (%.2f s in volo, %.1f m)" % [air / 60.0, flew], air > 20 and landed and flew > 8.0)
	check("all'atterraggio le sospensioni si comprimono (%.1f cm)" % (land_heave * 100.0), land_heave < -0.02)
	cmd = Vector2.ZERO
	root.get_node("Session").leave()
	quit(0 if results.values().all(func(ok): return ok) else 1)
