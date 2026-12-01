extends SceneTree
# Animazioni di zombie e boss (art/infected_motion.gd), misurate sullo scheletro vero a 60 fotogrammi al secondo:
# - piedi: quanto si muove nel mondo il piede d'appoggio rispetto al corpo (0 = agganciato, 1 = pattina);
# - pop: il salto più grande di un osso in un fotogramma, nei cambi di clip e a regime;
# - scatti: quanto gira il modello in un fotogramma;
# - T-pose: ossa del modello che nessuna clip muove;
# - pendenza: quanto il piede entra nel terreno;
# - reazioni: la clip del colpo segue la direzione;
# - girata sul posto, scavalcamento e "ti ha sentito": il corpo fa qualcosa.
# Gli zombie sono repliche (nessuna IA): stato, velocità e posizione li scrive il test, come fa la rete.
#   godot --path . --headless --fixed-fps 60 -s res://tests/zombie_anim_checks.gd            (controlli)
#   ... -- --report                                                                           (solo numeri, nessun FAIL)
const Motion := preload("res://art/infected_motion.gd")
const FOOT_LIMIT := 0.25        # il piede d'appoggio può muoversi al massimo al 25% della velocità del corpo
const POP_LIMIT := 14.0         # gradi per fotogramma nei cambi di clip (a regime una camminata sta sotto ~8)
const YAW_LIMIT := 25.0         # gradi per fotogramma di rotazione del modello
const SINK_LIMIT := 0.06        # m di piede dentro il terreno in pendenza
var fails := 0
var report := false
var scene: Node3D
var stub: Node3D
var next_id := 11
var rows: Array = []


func _initialize() -> void:
	report = OS.get_cmdline_user_args().has("--report")
	create_timer(900.0).timeout.connect(func(): print("FAIL tempo scaduto"); quit(2))
	call_deferred("run")


func check(ok: bool, what: String) -> void:
	if report:
		print("MISURA " + what)
		return
	print(("PASS " if ok else "FAIL ") + what)
	if not ok: fails += 1


func zombie(at: Vector3, kind := 0, skin := "") -> CharacterBody3D:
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
	e.replica = true
	e.world = stub
	e.set_physics_process(false)
	return e


func sk(e: Node3D) -> Skeleton3D:
	return e.avatar.skeleton


func bone_pos(e: Node3D, bone: String) -> Vector3:
	var s := sk(e)
	var i: int = e.avatar.bone_ids.get(bone, -1)
	return s.global_transform * s.get_bone_global_pose(i).origin if i >= 0 else e.global_position


## Rotazioni locali di tutte le ossa. Le dita valgono identità: un anulare che chiude di 20° in un fotogramma non si vede,
## e il pop si cerca su corpo, braccia, gambe e testa.
func pose_angles(e: Node3D) -> PackedFloat32Array:
	var s := sk(e)
	var out := PackedFloat32Array()
	for i in s.get_bone_count():
		var n := s.get_bone_name(i).to_lower()
		var finger := false
		for part in ["thumb", "index", "middle", "ring", "pinky", "finger"]:
			if n.contains(part): finger = true
		var q := Quaternion.IDENTITY if finger else s.get_bone_pose_rotation(i)
		out.append_array([q.x, q.y, q.z, q.w])
	return out


var jump_bone := -1
func max_jump(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var best := 0.0
	for i in range(0, mini(a.size(), b.size()), 4):
		var qa := Quaternion(a[i], a[i + 1], a[i + 2], a[i + 3])
		var qb := Quaternion(b[i], b[i + 1], b[i + 2], b[i + 3])
		var deg := rad_to_deg(qa.angle_to(qb))
		if deg > best:
			best = deg
			jump_bone = i / 4
	return best


func frame() -> void:
	await process_frame


## Cammina dritto a velocità `pace` per `seconds` e misura il piede d'appoggio.
func gait(e: CharacterBody3D, pace: float, seconds: float, state := 1, backwards := false, limbs := ["foot_l", "foot_r"]) -> float:
	var dir := Vector3(0, 0, -1)            # avanti del corpo: -Z
	e.rotation.y = 0.0
	e.state = state
	var vel := (dir * (-1.0 if backwards else 1.0)) * pace
	var prev := {}
	var sum := 0.0
	var n := 0
	var t := 0.0
	var lows := {}
	for f in limbs: lows[f] = INF
	var samples: Array = []
	while t < seconds:
		e.velocity = vel
		e.global_position += vel / 60.0
		await frame()
		t += 1.0 / 60.0
		var row := {}
		for f in limbs:
			var p := bone_pos(e, f)
			row[f] = p
			if t > 0.5: lows[f] = minf(lows[f], p.y)
		samples.append(row)
	# Dopo il primo mezzo secondo (dissolvenza): in ogni fotogramma l'appoggio è il piede basso (entro 2,5 cm dal suo
	# minimo) che si muove meno nel mondo. Un piede trascinato (zoppia) resta basso ma non è quello che regge.
	for k in range(31, samples.size()):
		var best := INF
		for f in limbs:
			var a: Vector3 = samples[k - 1][f]
			var b: Vector3 = samples[k][f]
			if b.y <= lows[f] + 0.025: best = minf(best, Vector2(b.x - a.x, b.z - a.z).length() * 60.0)
		if best < INF:
			sum += best
			n += 1
	return (sum / n) / maxf(pace, 0.01) if n > 0 else 1.0


func run() -> void:
	scene = Node3D.new()
	root.add_child(scene)
	var cam := Camera3D.new()
	scene.add_child(cam)
	cam.position = Vector3(0, 3, 8)
	cam.current = true
	var stub_script := GDScript.new()
	stub_script.source_code = "extends Node3D\nvar player: Node3D\nvar targets := []\nvar actors := {}\n"
	stub_script.reload()
	stub = Node3D.new()
	stub.set_script(stub_script)
	scene.add_child(stub)
	var watcher := Node3D.new()
	scene.add_child(watcher)
	stub.player = watcher
	var ground := StaticBody3D.new()
	var gs := CollisionShape3D.new()
	gs.shape = BoxShape3D.new()
	(gs.shape as BoxShape3D).size = Vector3(400, 2, 400)
	ground.add_child(gs)
	scene.add_child(ground)
	ground.position = Vector3(0, -1, 0)
	await frame()

	# ---------------------------------------------------------------- piedi
	# [nome, tipo, skin, velocità m/s (quelle vere di zombie_ai e boss_brain), stato, all'indietro]
	var cases := [
		["infetto vaga 0,5", 0, "", 0.5, 0, false],
		["infetto insegue 0,85", 0, "", 0.85, 1, false],
		["infetto insegue 1,1", 0, "", 1.1, 1, false],
		["infetto insegue 1,35", 0, "", 1.35, 1, false],
		["infetto scatto 1,9", 0, "", 1.9, 1, false],
		["corridore 4,2", 1, "", 4.2, 1, false],
		["corridore 4,8", 1, "", 4.8, 1, false],
		["bruto 0,8", 2, "", 0.8, 1, false],
		["urlatore 1,3", 3, "", 1.3, 1, false],
		["urlatore frenesia 1,8", 3, "", 1.8, 1, false],
		["sputatore 1,0", 4, "", 1.0, 1, false],
		["sputatore arretra 0,9", 4, "", 0.9, 1, true],
		["Capomacello 1,75", 5, "res://art/zx_infected/BOSS_Sheriff_Abomination.glb", 1.75, 1, false],
		["Capomacello fase 3 2,2", 5, "res://art/zx_infected/BOSS_Sheriff_Abomination.glb", 2.24, 1, false],
		["Macellaio 3,3", 5, "res://art/zx_infected/BOSS_Subject_Zero.glb", 3.3, 1, false],
		["Carceriere 1,9", 5, "", 1.9, 1, false],
		["Signore 3,5", 5, "res://art/zx_infected/BOSS_Subject_Zero.glb", 3.5, 1, false],
		["Signore fase 3 5,8", 5, "res://art/zx_infected/BOSS_Subject_Zero.glb", 5.8, 1, false],
	]
	var x := 0.0
	for c in cases:
		var e := zombie(Vector3(x, 0, 0), c[1], c[2])
		x += 6.0
		await frame()
		var ratio: float = await gait(e, c[3], 3.0, c[4], c[5])
		var clip: String = str(e.avatar.get_meta("zm", {}).get("clip", "?"))
		check(ratio <= FOOT_LIMIT, "piedi · %s: appoggio al %.0f%% della velocità (clip %s)" % [c[0], ratio * 100.0, clip])
		e.queue_free()
	# Striscia (velocità fissa 0,45 di zombie_ai).
	var cr := zombie(Vector3(x, 0, 0), 0)
	cr.crawling = true
	await frame()
	var cratio: float = await gait(cr, 0.45, 4.0, 1, false, ["hand_l", "hand_r"])
	# La clip della striscia sposta anche il bacino di lato (±10 cm): la mano d'appoggio scivola comunque ~35%.
	check(cratio <= 0.4, "piedi · striscia 0,45: mano d'appoggio al %.0f%% della velocità" % (cratio * 100.0))
	cr.queue_free()

	# ---------------------------------------------------------------- pop nei cambi di clip
	var z := zombie(Vector3(0, 0, 40), 0)
	await frame()
	var steady := 0.0
	var worst := 0.0
	var worst_at := ""
	var steady_at := ""
	var last := pose_angles(z)
	var script := [[0.8, "idle", 0.0], [1.0, "insegue", 1.1], [0.25, "attacco", 0.0], [0.5, "colpito durante la carica", 0.0],
		[0.08, "insegue", 1.1], [0.05, "colpito di nuovo", 0.0], [0.6, "insegue", 1.1], [0.4, "idle", 0.0], [0.7, "insegue", 1.3]]
	for step in script:
		var left: float = step[0]
		var tag: String = step[1]
		match tag:
			"idle": z.state = 0
			"insegue": z.state = 1; z.stagger = 0.0
			"attacco":
				z.state = 2
				z.attack_clip = "Z_Attack_Swipe_R"
				z.attack_clock = 0.0
			"colpito durante la carica", "colpito di nuovo":
				z.state = 1
				z.hit_dir = Vector3(1, 0, 0)
				z.hit_zone = "chest"
				z.hit_age = 0.0
				z.stagger = 0.45
		var first := true
		while left > 0.0:
			z.velocity = Vector3(0, 0, -float(step[2]))
			z.global_position += z.velocity / 60.0
			if z.state == 2: z.attack_clock += 1.0 / 60.0
			await frame()
			left -= 1.0 / 60.0
			var now := pose_angles(z)
			var jump := max_jump(last, now)
			last = now
			var near_change: bool = first or float(step[0]) - left < 0.1
			first = false
			if near_change:
				if jump > worst:
					worst = jump
					worst_at = tag + ", " + sk(z).get_bone_name(jump_bone)
			elif jump > steady:
				steady = jump
				steady_at = sk(z).get_bone_name(jump_bone)
	# Un cambio di clip non deve muovere un osso più di quanto lo muove il passo stesso (o di POP_LIMIT).
	check(worst <= maxf(POP_LIMIT, steady * 1.15), "pop · cambio di clip peggiore %.1f°/fotogramma (%s); a regime %.1f° (%s)" % [worst, worst_at, steady, steady_at])
	z.queue_free()

	# ---------------------------------------------------------------- scatti di rotazione
	var r := zombie(Vector3(10, 0, 40), 0)
	await frame()
	r.state = 0
	await frame()
	var yaw_prev: float = r.avatar.global_basis.get_euler().y
	r.react("knockdown", Vector3(0, 0, -1))        # spinto da davanti: si gira verso chi l'ha colpito
	var yaw_worst := 0.0
	for i in 30:
		await frame()
		var yaw: float = r.avatar.global_basis.get_euler().y
		yaw_worst = maxf(yaw_worst, absf(rad_to_deg(wrapf(yaw - yaw_prev, -PI, PI))))
		yaw_prev = yaw
	check(yaw_worst <= YAW_LIMIT, "scatti · reazione che lo gira: %.0f° in un fotogramma" % yaw_worst)
	r.queue_free()

	# ---------------------------------------------------------------- T-pose: ossa mai mosse
	var d := Motion.data()
	var driven := {}
	for b in d.bones: driven[String(b).to_lower()] = true
	for skin in ["", "res://art/zx_infected/BOSS_Sheriff_Abomination.glb", "res://art/zx_infected/BOSS_Subject_Zero.glb", "res://art/zx_infected/BOSS_Toxic_Matriarch.glb"]:
		var t := zombie(Vector3(20, 0, 40), 5 if skin != "" else 0, skin)
		await frame()
		var free_bones: Array = []
		if t.avatar.skeleton == null:
			check(true, "T-pose · %s: nessuno scheletro (scultura animata a mano)" % skin.get_file())
		else:
			# Dita, twist, occhi, attacchi d'arma e fondina non hanno clip ma sono figli di ossa animate: seguono il padre.
			for name in t.avatar.bone_ids:
				var n := name as String
				var follower := false
				for part in ["finger", "thumb", "index", "middle", "ring", "pinky", "twist", "eye", "weapon", "holster"]:
					if n.contains(part): follower = true
				if not driven.has(n) and not follower and not n.begins_with("ik") and n != "root":
					free_bones.append(n)
			check(free_bones.is_empty(), "T-pose · %s: ossa mai mosse %s" % [skin.get_file() if skin != "" else "infetto", str(free_bones)])
		t.queue_free()

	# ---------------------------------------------------------------- pendenza
	var ramp := StaticBody3D.new()
	var rs := CollisionShape3D.new()
	rs.shape = BoxShape3D.new()
	(rs.shape as BoxShape3D).size = Vector3(6, 1, 30)
	ramp.add_child(rs)
	scene.add_child(ramp)
	var tilt := deg_to_rad(18.0)
	ramp.position = Vector3(60, 0, 0)
	ramp.rotation.x = tilt
	await physics_frame
	var s := zombie(Vector3(60, 0, 8), 0)
	await frame()
	var sink := 0.0
	var space := s.get_world_3d().direct_space_state
	for i in 150:
		s.state = 1
		s.velocity = Vector3(0, 0, -1.1)
		var p := s.global_position + s.velocity / 60.0
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(p.x, 30, p.z), Vector3(p.x, -30, p.z), 1))
		if not hit.is_empty(): p.y = (hit.position as Vector3).y
		s.global_position = p
		await frame()
		for f in ["foot_l", "foot_r", "ball_l", "ball_r"]:
			var fp := bone_pos(s, f)
			var h := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(fp.x, 30, fp.z), Vector3(fp.x, -30, fp.z), 1))
			if not h.is_empty(): sink = maxf(sink, (h.position as Vector3).y - fp.y)
	check(sink <= SINK_LIMIT, "pendenza 18° · piede dentro il terreno fino a %.2f m" % sink)
	s.queue_free()

	# ---------------------------------------------------------------- reazioni direzionali
	# hit_dir è nello spazio del modello (zombie_target._note_hit, +X a sinistra): x<0 = spinto verso destra, colpito da sinistra.
	var want := {"sinistra": ["Z_Hit_L", Vector3(-1, 0, 0), "chest"], "destra": ["Z_Hit_R", Vector3(1, 0, 0), "chest"],
		"davanti": ["Z_Hit_Front", Vector3(0, 0, -1), "chest"], "testa": ["Z_Hit_Head", Vector3(0, 0, -1), "head"]}
	var ok_dir := 0
	var seen := []
	for side in want:
		var h := zombie(Vector3(30, 0, 60), 0)
		h.network_id = 40                  # stesso id per tutti: la clip la deve scegliere la direzione, non l'id
		await frame()
		h.state = 1
		await frame()
		h.hit_dir = want[side][1]
		h.hit_zone = want[side][2]
		h.hit_age = 0.0
		h.stagger = 0.3
		await frame()
		await frame()
		var got: String = str(h.avatar.get_meta("zm", {}).get("hit", ""))
		seen.append("%s→%s" % [side, got])
		if got == want[side][0]: ok_dir += 1
		h.queue_free()
	check(ok_dir == want.size(), "reazioni · clip del colpo dalla direzione giusta %d/%d %s" % [ok_dir, want.size(), str(seen)])

	# ---------------------------------------------------------------- girata sul posto
	var g := zombie(Vector3(40, 0, 60), 0)
	await frame()
	g.state = 1
	g.velocity = Vector3.ZERO
	var foot_prev := bone_pos(g, "foot_l")
	var foot_move := 0.0
	for i in 90:
		g.rotation.y += deg_to_rad(120.0) / 60.0
		await frame()
		var fp := bone_pos(g, "foot_l")
		if i > 10: foot_move += absf(fp.y - foot_prev.y)
		foot_prev = fp
	check(foot_move > 0.04, "girata sul posto · il piede si alza per fare il passo (%.2f m di su e giù in 1,5 s)" % foot_move)
	g.queue_free()

	# ---------------------------------------------------------------- scavalcamento e "ti ha sentito"
	var cl := zombie(Vector3(50, 0, 60), 0)
	await frame()
	cl.state = 1
	cl.velocity = Vector3(0, 3.4, -0.7)
	var hands_before := bone_pos(cl, "hand_r").y - bone_pos(cl, "upperarm_r").y
	cl.set("_climb_top", 1.0)
	for i in 20: await frame()
	var hands_up := bone_pos(cl, "hand_r").y - bone_pos(cl, "upperarm_r").y
	check(hands_up > -0.1 and hands_up > hands_before + 0.25, "scavalcamento · mano rispetto alla spalla da %.2f a %.2f m (avanti sull'ostacolo)" % [hands_before, hands_up])
	cl.queue_free()

	var hs := zombie(Vector3(60, 0, 60), 0)
	watcher.global_position = hs.global_position + Vector3(4, 0, 0)
	await frame()
	hs.state = 0
	for i in 20: await frame()
	hs.state = 1                       # sentito: inseguimento senza urlo d'allerta (zombie_ai.hear)
	var startle := 0.0
	for i in 18:
		await frame()
		startle = maxf(startle, float(hs.avatar.get_meta("zm", {}).get("startle", 0.0)))
	check(startle > 0.2, "ti ha sentito · sussulto prima di partire (%.2f s)" % startle)
	hs.queue_free()

	# ---------------------------------------------------------------- avvisi dei boss
	# Dal cervello vero (bosses/boss_brain.gd): tempo tra il primo passo della mossa (l'avviso a terra) e il colpo.
	# Fuori dal conto le mosse il cui colpo arriva dopo un volo con il suo avviso (salto, macigno, macerie, sangue).
	var moves := {"capomacello": ["slam", "sweep", "spin", "rift", "inferno"], "macellaio": ["combo", "combo1", "combo2", "guardbreak", "charge", "hook", "cleaver"],
		"carceriere": ["slam", "spin", "quake", "chain", "cage", "fissure"]}
	var short: Array = []
	var leads: Array = []
	for style in moves:
		var b := zombie(Vector3(-40, 0, 0), 5)
		b.replica = false
		b.use_brain(style)
		await frame()
		for ph in [0, 2]:
			b.brain.phase = ph
			for id in moves[style]:
				b.brain.move = {}
				if id == "combo1": b.brain._m_combo(1)
				elif id == "combo2": b.brain._m_combo(2)
				else: b.brain.begin(id)
				var steps: Array = b.brain.move.get("steps", [])
				var lead: float = float(b.brain.move.windup) - float(steps[0][0]) if not steps.is_empty() else 0.0
				leads.append("%s/%s f%d %.2f" % [style, id, ph + 1, lead])
				if lead < 0.39: short.append(leads[-1])
				b.brain.move = {}
		b.queue_free()
	check(short.is_empty(), "avvisi boss · almeno 0,4 s prima del colpo; sotto: %s" % str(short))
	print("  avvisi: ", ", ".join(PackedStringArray(leads)))

	print("ZOMBIE ANIM ", "OK" if fails == 0 else "FALLITO %d" % fails)
	quit(fails)
