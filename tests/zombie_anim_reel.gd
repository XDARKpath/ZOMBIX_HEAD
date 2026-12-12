extends SceneTree
# Filmato delle animazioni di zombie e boss per il confronto prima/dopo, con camera fissa di lato su un palco piatto
# e chiaro: la sagoma scura si separa bene dal fondo e si misura con OpenCV (piede d'appoggio, salti di posa,
# comparsa dell'avviso a terra contro il colpo). Stampa "SCENA <nome> <primo fotogramma>" per ogni scena.
#   godot --path . --resolution 1280x720 --fixed-fps 30 --write-movie reel.avi -s res://tests/zombie_anim_reel.gd
const SKINS := {"capomacello": "res://art/zx_infected/BOSS_Sheriff_Abomination.glb", "macellaio": "res://art/zx_infected/BOSS_Subject_Zero.glb"}
var scene: Node3D
var stub: Node3D
var cam: Camera3D
var dummy: CharacterBody3D
var frame := 0
var next_id := 21


func _initialize() -> void:
	create_timer(900.0).timeout.connect(func(): quit(2))
	call_deferred("run")


func tick(n := 1) -> void:
	for i in n:
		await process_frame
		frame += 1


func say(name: String) -> void:
	print("SCENA %s %d" % [name, frame])


func zombie(at: Vector3, kind := 0, skin := "", replica := true) -> CharacterBody3D:
	var e := CharacterBody3D.new()
	e.set_script(load("res://enemies/zombie_ai.gd"))
	e.network_id = next_id
	next_id += 1
	scene.add_child(e)
	e.global_position = at
	e.setup(e.network_id % 3)
	if skin != "": e.custom_skin = skin
	if kind != 0 or skin != "":
		e.set_kind(kind)
		if skin != "": e._dress()
	e.replica = replica
	e.world = stub
	e.set_physics_process(not replica)
	e.bar.visible = false
	return e


## Attraversa l'inquadratura da sinistra a destra (asse X) alla velocità data.
func walk(name: String, kind: int, skin: String, pace: float, seconds := 3.0, crawl := false, backwards := false) -> void:
	say(name)
	var e := zombie(Vector3(-pace * seconds * 0.5, 0, 0), kind, skin)
	e.crawling = crawl
	e.state = 1
	e.rotation.y = PI / 2 if backwards else -PI / 2          # avanti del corpo = -Z ruotato: -PI/2 guarda verso +X
	var vel := Vector3(pace, 0, 0)
	var left := seconds
	while left > 0.0:
		e.velocity = vel
		e.global_position += vel / 30.0
		await tick()
		left -= 1.0 / 30.0
	e.queue_free()
	await tick()


func run() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	scene = Node3D.new()
	root.add_child(scene)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.93, 0.93, 0.9)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.8, 0.8, 0.8)
	scene.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-60, 30, 0)
	scene.add_child(sun)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(200, 2, 200)
	floor_body.add_child(shape)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	(mesh.mesh as BoxMesh).size = Vector3(200, 2, 200)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.9, 0.86)
	mesh.material_override = mat
	floor_body.add_child(mesh)
	scene.add_child(floor_body)
	floor_body.position = Vector3(0, -1, 0)
	var script := GDScript.new()
	script.source_code = """extends Node3D
var player: Node3D
var targets := []
var actors := {}
func boss_fx(kind: String, at: Vector3, data: Dictionary) -> void:
	if kind in ["say", "sound", "pop"]: return
	preload("res://bosses/boss_fx.gd").play(self, kind, at, data)
func hit_player(_a, _d, _fx, _from) -> bool: return true
func nearest_player(_at): return actors.get(1)
func announce(_t, _s = 3.0) -> void: pass
"""
	script.reload()
	stub = Node3D.new()
	stub.set_script(script)
	scene.add_child(stub)
	cam = Camera3D.new()
	scene.add_child(cam)
	cam.current = true
	cam.fov = 40
	cam.position = Vector3(0, 1.0, 11)
	cam.look_at(Vector3(0, 0.9, 0))
	# Un bersaglio finto con i campi che leggono zombie_ai e boss_brain (dead, velocity, melee.blocking).
	var body_script := GDScript.new()
	body_script.source_code = "extends CharacterBody3D
var dead := false
var melee := {\"blocking\": false}
func knock(_v): pass
"
	body_script.reload()
	dummy = CharacterBody3D.new()
	dummy.set_script(body_script)
	scene.add_child(dummy)
	dummy.position = Vector3(0, 0, 30)
	stub.player = dummy
	await tick(10)

	await walk("infetto_insegue_1.1", 0, "", 1.1)
	await walk("infetto_scatto_1.9", 0, "", 1.9)
	await walk("corridore_4.5", 1, "", 4.5, 2.0)
	await walk("bruto_0.8", 2, "", 0.8)
	await walk("urlatore_1.3", 3, "", 1.3)
	await walk("sputatore_arretra_0.9", 4, "", 0.9, 3.0, false, true)
	await walk("striscia_0.45", 0, "", 0.45, 3.0, true)
	cam.position = Vector3(0, 1.8, 17)
	cam.look_at(Vector3(0, 1.5, 0))
	await walk("capomacello_1.75", 5, SKINS.capomacello, 1.75)
	await walk("macellaio_3.3", 5, SKINS.macellaio, 3.3, 2.0)
	await walk("carceriere_1.9", 5, "", 1.9)
	cam.position = Vector3(0, 1.0, 9)
	cam.look_at(Vector3(0, 0.9, 0))

	# Colpito mentre carica: il braccio passa dalla carica alla clip del colpo.
	say("colpito_durante_la_carica")
	var z := zombie(Vector3.ZERO, 0)
	z.rotation.y = -PI / 2
	z.state = 1
	await tick(20)
	z.state = 2
	z.attack_clip = "Z_Attack_Swipe_R"
	for i in 9:
		z.attack_clock += 1.0 / 30.0
		await tick()
	z.state = 1
	z.hit_dir = Vector3(1, 0, 0)
	z.hit_zone = "chest"
	z.hit_age = 0.0
	z.stagger = 0.45
	await tick(40)
	z.queue_free()

	# Spinto: il corpo si gira di colpo verso chi l'ha colpito.
	say("reazione_che_lo_gira")
	var r := zombie(Vector3.ZERO, 0)
	r.rotation.y = PI / 2
	await tick(15)
	r.react("knockdown", Vector3(1, 0, 0))
	await tick(60)
	r.queue_free()

	# Gira sul posto (aspetta il turno attorno al giocatore).
	say("girata_sul_posto")
	var g := zombie(Vector3.ZERO, 0)
	g.state = 1
	for i in 75:
		g.rotation.y += deg_to_rad(120.0) / 30.0
		await tick()
	g.queue_free()

	# Scavalca un ostacolo di 0,9 m.
	say("scavalcamento")
	var box := StaticBody3D.new()
	var bm := MeshInstance3D.new()
	bm.mesh = BoxMesh.new()
	(bm.mesh as BoxMesh).size = Vector3(0.4, 0.9, 2.0)
	box.add_child(bm)
	scene.add_child(box)
	box.position = Vector3(0.3, 0.45, -0.6)
	var c := zombie(Vector3(-1.5, 0, 0), 0)
	c.rotation.y = -PI / 2
	c.state = 1
	for i in 75:
		var climbing := i > 15 and i < 40
		c.set("_climb_top", 1.0 if climbing else -INF)
		var v := Vector3(0.8, 0, 0)
		c.velocity = v
		c.global_position += v / 30.0
		c.global_position.y = clampf((float(i) - 15.0) / 20.0, 0.0, 1.0) * 0.9 if i < 45 else maxf(0.0, 0.9 - (float(i) - 45.0) * 0.09)
		await tick()
	c.queue_free()
	box.queue_free()

	# Avvisi dei boss: segno a terra, poi il colpo. Vista dall'alto di sbieco, su un suolo color terra di tono medio
	# come in partita (sul fondo chiaro l'avviso "acciaio" quasi sparisce).
	mat.albedo_color = Color(0.42, 0.37, 0.3)
	cam.position = Vector3(0, 9, 10)
	cam.look_at(Vector3(0, 0, -1))
	dummy.position = Vector3(0, 0, 0)
	stub.actors = {1: dummy}
	for row in [["capomacello", "sweep"], ["macellaio", "combo"], ["macellaio", "charge"], ["macellaio", "guardbreak"], ["carceriere", "chain"]]:
		say("avviso_%s_%s" % [row[0], row[1]])
		var b := zombie(Vector3(0, 0, -3.0), 5, SKINS.get(row[0], ""), false)
		b.use_brain(row[0])
		await tick(5)
		b.brain.move = {}
		b.brain.target = dummy
		b.target = dummy
		b.brain.begin(row[1])
		print("WINDUP %s %.3f INIZIO %d" % [row[1], float(b.brain.move.get("windup", 0.0)), frame])
		await tick(60)
		b.queue_free()
		await tick(10)
	say("fine")
	quit(0)
