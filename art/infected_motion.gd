extends RefCounted
# Keyframed infected animation set (21 clips, art/zombie_motion/zombie_motion.res) for the infected.
# Clips are stored as skeleton-space rotation deltas over the T-pose rest, applied exactly like
# survivor_visual.transform_bone():  pose = Pparent^-1 * R * Pparent * rest  -> they fit any rig with these bone names.
# Picks the clip from the actor state (zombie_ai.gd): walk / run / idle / scream / attacks / hits / deaths / crawl,
# crossfades between clips and keeps the existing head split + hitboxes working.
# Usato da tutti gli infetti e dai boss (art/zx_infected, stesso rig a 65 ossa).

const DATA_PATH := "res://art/zombie_motion/zombie_motion.res"
const Ragdoll := preload("res://art/zombie_ragdoll.gd")
## Pose delle lesioni (braccio penzolante, zoppia): le scrive il pacchetto lesioni, qui si usano se il file c'è.
const INJURY_PATH := "res://art/infected_injury_pose.gd"
static var _injury = null
const WALK_SPEED := 0.9        # m/s the walk clips were authored for
const RUN_SPEED := 4.0         # m/s of Z_Run
const DEATHS := ["Z_Death_Back", "Z_Death_Front", "Z_Death_Spin", "Z_Death_Front"]
const HITS := ["Z_Hit_Front", "Z_Hit_Head", "Z_Hit_L", "Z_Hit_R"]
## Dopo un colpo a vuoto resta sbilanciato così a lungo (zombie_ai allunga l'attacco, qui si vede il corpo che cede).
const WHIFF_SECONDS := 0.45

static var _data: Resource
static var _rigs := {}          # model id -> {index, parent_basis, rest_basis, rest_origin, scale}


static func data() -> Resource:
	if _data == null and ResourceLoader.exists(DATA_PATH):
		_data = load(DATA_PATH)
		# La zoppia specchiata (gamba buona dall'altra parte): metà degli inseguitori la usa, così non zoppicano tutti uguale.
		if _data.clips.has("Z_Patrol_Walk_Limp") and not _data.clips.has(LIMP_MIRROR):
			_data.clips[LIMP_MIRROR] = _mirror(_data, "Z_Patrol_Walk_Limp")
	return _data


const LIMP_MIRROR := "Z_Patrol_Walk_Limp_M"
## Passo per tipo, dal più lento al più veloce: si sceglie la clip che, alla velocità vera, va più vicino a 1×.
## (I piedi restano fermi a terra solo se clip e corpo vanno alla stessa velocità.)
const GAITS := {"walk": ["Z_Walk_A", "Z_Patrol_Walk_Limp", "Z_Run"], "walk_b": ["Z_Walk_B", LIMP_MIRROR, "Z_Run"],
	"limp": ["Z_Patrol_Walk_Limp", "Z_Run"], "tank": ["Z_Tank_Walk", "Z_Tank_Run"]}


## Clip specchiata sinistra/destra: stessi fotogrammi, ossa _l e _r scambiate e rotazioni riflesse sul piano YZ
## (spazio del personaggio, +X a sinistra): (x, y, z, w) -> (x, -y, -z, w), spostamento del bacino x -> -x.
static func _mirror(d: Resource, src: String) -> Dictionary:
	var c: Dictionary = d.clips[src].duplicate()
	var nb: int = d.bones.size()
	var names: Array = []
	for b in d.bones: names.append(String(b).to_lower())
	var twin := PackedInt32Array()
	for i in nb:
		var n: String = names[i]
		var other := n
		if n.ends_with("_l"): other = n.left(-2) + "_r"
		elif n.ends_with("_r"): other = n.left(-2) + "_l"
		var j: int = names.find(other)
		twin.append(j if j >= 0 else i)
	var q: PackedFloat32Array = d.clips[src].q
	var p: PackedFloat32Array = d.clips[src].p
	var mq := PackedFloat32Array()
	mq.resize(q.size())
	var mp := PackedFloat32Array()
	mp.resize(p.size())
	for f in int(c.frames) + 1:
		if (f + 1) * nb * 4 > q.size(): break
		for b in nb:
			var s := (f * nb + twin[b]) * 4
			var o := (f * nb + b) * 4
			mq[o] = q[s]
			mq[o + 1] = -q[s + 1]
			mq[o + 2] = -q[s + 2]
			mq[o + 3] = q[s + 3]
		if f * 3 + 2 < p.size():
			mp[f * 3] = -p[f * 3]
			mp[f * 3 + 1] = p[f * 3 + 1]
			mp[f * 3 + 2] = p[f * 3 + 2]
	c.q = mq
	c.p = mp
	return c


## Quanto è lunga la gamba di questo modello rispetto a quella per cui sono fatte le clip (bacino a 0,95 m):
## un boss alto 1,7 volte fa passi 1,7 volte più lunghi, quindi la stessa clip copre più strada.
static func _leg_scale(v: Node3D, a: Node3D, d: Resource) -> float:
	var sk: Skeleton3D = v.skeleton
	var pelvis: int = v.bone_ids.get("pelvis", -1)
	if pelvis < 0: return 1.0
	var h: float = (sk.global_transform * sk.get_bone_global_rest(pelvis).origin).y - a.global_position.y
	return clampf(h / float(d.pelvis_height), 0.5, 3.0)


## La clip del passo per questa velocità: quella che va più vicino alla velocità vera; la clip in corso resta finché
## regge (0,6–1,7×), così non salta avanti e indietro tra due clip al confine.
static func _gait(d: Resource, options: Array, pace: float, k: float, current: String) -> Array:
	var best := ""
	var best_rate := 1.0
	var best_score := INF
	for clip in options:
		if not d.clips.has(clip): continue
		var r: float = pace / maxf(_clip_speed(d, clip, WALK_SPEED) * k, 0.05)
		if clip == current and r >= 0.6 and r <= 1.7: return [clip, r]
		var score := absf(log(r))
		if score < best_score:
			best_score = score
			best = clip
			best_rate = r
	return [best, best_rate]


## Attack clip used by an infected for its n-th attack. Shared by zombie_ai (timing) and the visual (pose),
## deterministic so network replicas pick the same clip without extra sync.
static func pick_attack(kind: int, id: int, serial: int, crawling: bool) -> String:
	if crawling:
		return "Z_Crawl_Attack"
	var clips: Dictionary = data().clips if data() else {}
	match kind:
		1: return "Z_Attack_Leap" if serial % 3 != 2 else "Z_Attack_Swipe_R"
		# Il bruto alterna lo schianto dall'alto, la manata e il pugno.
		2:
			if clips.has("Z_Tank_Swipe"): return ["Z_Attack_Overhead_Smash", "Z_Tank_Swipe", "Z_Tank_Punch"][serial % 3]
			return ["Z_Attack_Overhead_Smash", "Z_Attack_Swipe_R"][serial % 2]
		3: return ["Z_Attack_Headbutt", "Z_Attack_Swipe_L"][serial % 2]
		4: return "Z_Spit"
		5: return ["Z_Attack_Overhead_Smash", "Z_Attack_Leap", "Z_Attack_Swipe_R"][serial % 3]
	if clips.has("Z_Attack_Jab"): return ["Z_Attack_Swipe_R", "Z_Attack_Headbutt", "Z_Attack_Swipe_L", "Z_Attack_Jab"][(id + serial) % 4]
	return ["Z_Attack_Swipe_R", "Z_Attack_Headbutt", "Z_Attack_Swipe_L"][(id + serial) % 3]


## Velocità vera delle clip del passo: mediana del piede (delle mani per la striscia) entro 2,5 cm dal suolo, per una
## gamba da 0,95 m (tests/zombie_anim_checks.gd). Il bake dava la striscia a 0,23 invece di 0,47. Negativo = la clip
## spinge all'indietro (la zoppia di Mixamo): si suona al contrario e diventa un passo in avanti.
const MEASURED_SPEED := {"Z_Walk_A": 0.32, "Z_Walk_B": 0.315, "Z_Patrol_Walk_Limp": -0.80, LIMP_MIRROR: -0.80, "Z_Run": 2.77,
	"Z_Tank_Walk": 1.18, "Z_Tank_Run": 2.23, "Z_Crawl": 0.47}


## A che velocità va una clip del passo (sempre positiva; il verso lo dà _clip_dir).
static func _clip_speed(d: Resource, clip: String, fallback: float) -> float:
	if MEASURED_SPEED.has(clip): return absf(float(MEASURED_SPEED[clip]))
	var speed: float = float(d.clips[clip].get("speed", 0.0)) if d.clips.has(clip) else 0.0
	return speed if speed > 0.15 else fallback


static func _clip_dir(clip: String) -> float:
	return -1.0 if float(MEASURED_SPEED.get(clip, 1.0)) < 0.0 else 1.0


## [length s, hit time s, reach m, lunge speed m/s]
static func attack_timing(clip: String) -> Array:
	var d := data()
	if d and d.attacks.has(clip):
		return d.attacks[clip]
	return [1.25, 0.62, 1.8, 0.0]


static func apply(v: Node3D, delta: float) -> void:
	var d := data()
	if d == null:
		push_error("infected_motion: manca " + DATA_PATH)
		return
	var a: Node3D = v.actor
	# Morto, vicino e nel budget: la posa la fanno i corpi rigidi (art/zombie_ragdoll.gd). Gli altri usano la clip qui sotto.
	if a.dead and a.get("hit_age") != null and Ragdoll.drive(v, a):
		_attach(v, a)
		return
	var rig := _rig(v, d)
	var st: Dictionary = v.get_meta("zm") if v.has_meta("zm") else {"clip": "", "t": 0.0, "prev": "", "pt": 0.0, "blend": 1.0,
		"fade": 0.2, "hit": "", "stag": false, "hits": 0, "state": 0, "serial": 0, "scream": 0.0}
	# Il corpo a volte gira di colpo (si volta verso chi l'ha spinto, il boss si gira per una carica): il modello
	# gira in ~0,2 s invece che in un fotogramma. Solo grafica: l'IA e le hitbox seguono già il corpo vero.
	var yaw: float = a.global_rotation.y
	var turn_rate := 0.0
	if st.has("yaw"):
		var dy: float = wrapf(yaw - float(st.yaw), -PI, PI)
		if absf(dy) > deg_to_rad(20.0): st.yaw_off = float(st.get("yaw_off", 0.0)) - dy
		elif delta > 0.0: turn_rate = dy / delta
	st.yaw = yaw
	# Al massimo ~13° per fotogramma (800°/s), più lento verso la fine: mezzo giro in ~0,3 s.
	var off: float = float(st.get("yaw_off", 0.0))
	st.yaw_off = move_toward(off, 0.0, delta * clampf(absf(off) * 10.0, 2.0, deg_to_rad(800.0)))
	v.rotation = Vector3(0, st.yaw_off, 0)
	v.position = Vector3.ZERO
	var pace: float = Vector2(a.velocity.x, a.velocity.z).length()
	var id: int = a.get("network_id") if a.get("network_id") != null else 0
	var state: int = a.get("state") if a.get("state") != null else 0
	var clip := "Z_Idle"
	var t: float = st.t
	var rate := 1.0
	var fade := 0.2
	# attack serial counted on every entry into ATTACK (same on host and replicas)
	if state == 2 and st.state != 2:
		st.serial += 1
	if state == 1 and st.state == 0 and a.get("alert_time") != null and a.alert_time > 0:
		st.scream = a.alert_time
	elif state == 1 and st.state == 0 and not a.crawling:
		# Ti ha sentito (nessun urlo d'allerta): un sussulto, la testa che scatta, poi parte.
		st.startle = 0.4
	st.state = state
	st.scream = maxf(0.0, st.scream - delta)
	st.startle = maxf(0.0, float(st.get("startle", 0.0)) - delta)
	var stag: bool = a.stagger > 0.03 and not a.dead and a.kind != 2 and a.kind != 5
	if stag and not st.stag:
		st.hits += 1
		st.hit = "Z_Stagger_Heavy" if a.stagger > 0.4 else _hit_clip(a)
	st.stag = stag
	if a.dead:
		clip = DEATHS[a.death_style % DEATHS.size()]
		t = a.death_clock
		if a.crawling or a.death_style == 4:
			# Muore strisciando: solo la fine della caduta in avanti, così resta disteso a terra e non torna su.
			clip = "Z_Death_Front"
			t = float(d.clips[clip].frames) * 0.72 / d.fps + a.death_clock
		elif a.kind == 5:
			clip = "Z_Boss_Death_Collapse"
		rate = 0.0
		fade = 0.12
	elif a.get("reaction") != null and a.reaction != "":
		# Reazione direzionale al colpo (Z_React_*): ha la precedenza sulle hit generiche.
		clip = a.reaction_clip()
		t = a.reaction_clip_time()
		rate = 0.0
		fade = 0.1
	elif stag:
		clip = st.hit
		# 0,12 s: da una carica a braccia alzate alla clip del colpo, 0,06 s facevano saltare il braccio di ~29° per fotogramma.
		fade = 0.12
	elif state == 2:
		clip = a.attack_clip if a.get("attack_clip") and a.attack_clip != "" else pick_attack(a.kind, id, st.serial, a.crawling)
		# il boss attacca più lento e pesante: anim_scale allunga la clip
		t = a.attack_clock / maxf(float(a.get("anim_scale")) if a.get("anim_scale") != null else 1.0, 0.1)
		rate = 0.0
		fade = 0.1
	elif st.scream > 0 and not a.crawling:
		clip = "Z_Roar" if a.kind == 5 else "Z_Scream"
	elif a.crawling:
		clip = "Z_Crawl"
		rate = clampf(pace / (_clip_speed(d, clip, 0.23) * _k(st, v, a, d)), 0.15, 2.6)
	elif pace > 0.08:
		# Il passo: la clip la sceglie la velocità vera (e la gamba di questo modello), la velocità della clip segue
		# il corpo, così il piede d'appoggio resta fermo a terra. Chi arretra (lo sputatore) cammina all'indietro.
		var options: Array = GAITS["walk" if id % 2 == 0 else "walk_b"]
		if a.kind in [2, 5] and d.clips.has("Z_Tank_Walk"): options = GAITS["tank"]
		elif a.kind == 0 and (id % 5 == 1 or (state == 0 and id % 2 == 0 and a.get("patrol") != null and a.patrol.size() > 0)):
			options = GAITS["limp"]                  # uno su cinque zoppica sempre, e chi fa la ronda
		var pick: Array = _gait(d, options, pace, _k(st, v, a, d), st.clip)
		clip = pick[0]
		rate = clampf(pick[1], 0.3, 2.4) * _clip_dir(clip)
		var forward: Vector3 = -a.global_basis.z
		if Vector2(a.velocity.x, a.velocity.z).normalized().dot(Vector2(forward.x, forward.z)) < -0.3: rate = -rate
	elif absf(turn_rate) > 0.7 and state != 2:
		# Girata sul posto: passi brevi invece di ruotare sui piedi fermi.
		clip = "Z_Tank_Walk" if a.kind in [2, 5] and d.clips.has("Z_Tank_Walk") else ("Z_Walk_A" if id % 2 == 0 else "Z_Walk_B")
		rate = clampf(absf(turn_rate) * 0.9, 0.6, 1.8)
	elif state == 0 and id % 4 == 3:
		clip = "Z_Feed_Kneel"
	elif a.kind in [2, 5] and d.clips.has("Z_Tank_Idle"):
		clip = "Z_Tank_Idle"
	elif d.clips.has("Z_Idle2") and id % 3 == 1:
		clip = "Z_Idle2"
	elif d.clips.has("Z_Idle3") and id % 3 == 2:
		clip = "Z_Idle3"
	if clip != st.clip:
		st.prev = st.clip
		st.pt = st.t
		st.blend = 0.0 if st.clip != "" else 1.0
		st.fade = fade
		st.clip = clip
		# La dissolvenza parte dalla posa mostrata adesso (anche se era a metà di un'altra dissolvenza),
		# non dall'inizio della clip vecchia: niente salti quando un colpo interrompe un cambio in corso.
		if st.has("base_q"):
			st.from_q = st.base_q
			st.from_p = st.base_p
		if rate != 0.0:
			t = 0.0 if not clip.begins_with("Z_Walk") else fposmod(float(id) * 0.37, 1.0)
	if rate != 0.0:
		t += delta * rate
	st.t = t
	st.blend = minf(1.0, st.blend + delta / maxf(st.fade, 0.01))
	v.set_meta("zm", st)
	var pose := _sample(d, clip, t)
	if st.blend < 1.0 and st.prev != "":
		var old: Dictionary = {"q": st.from_q, "p": st.from_p} if st.has("from_q") else _sample(d, st.prev, st.pt)
		var w: float = smoothstep(0.0, 1.0, st.blend)
		for i in pose.q.size():
			pose.q[i] = (old.q[i] as Quaternion).slerp(pose.q[i], w)
		pose.p = (old.p as Vector3).lerp(pose.p, w)
	st.base_q = (pose.q as Array).duplicate()
	st.base_p = pose.p
	_layers(v, a, st, pose, rig, delta, id)
	_write(v, rig, pose)
	if a.get("kind") == 2 or (a.get("kind") == 5 and a.get("custom_skin") == ""): _bulk(v)
	v.skeleton.force_update_all_bone_transforms()
	if a.dead: _ground_corpse(v, a)
	_attach(v, a)


static func _k(st: Dictionary, v: Node3D, a: Node3D, d: Resource) -> float:
	if not st.has("k"): st.k = _leg_scale(v, a, d)
	return float(st.k)


## Clip del colpo dalla direzione (hit_dir è nello spazio del modello, +X a sinistra: x < 0 = spinto verso destra,
## cioè colpito da sinistra; z < 0 = spinto indietro, colpito da davanti). Testa e collo hanno la loro.
static func _hit_clip(a: Node3D) -> String:
	var zone := str(a.get("hit_zone"))
	if zone == "head" or zone == "neck": return "Z_Hit_Head"
	var dir: Vector3 = a.hit_dir if a.get("hit_dir") != null else Vector3.ZERO
	if dir.z < 0.0 and absf(dir.z) >= absf(dir.x): return "Z_Hit_Front"
	return "Z_Hit_L" if dir.x <= 0.0 else "Z_Hit_R"


## Testa staccabile e hitbox seguono lo scheletro.
static func _attach(v: Node3D, a: Node3D) -> void:
	v.head_piece.visible = not a.beheaded
	if v.head_piece.visible:
		v.head_piece.global_transform = v.skeleton.global_transform * v.skeleton.get_bone_global_pose(v.bone_ids["head"])
	a.update_hitboxes()


## Il cadavere sta a terra: finita la caduta, se il busto resta sollevato (colpo che l'ha alzato, clip che
## finisce in aria) il modello scende finché la parte più bassa del busto tocca il pavimento.
static func _ground_corpse(v: Node3D, a: Node3D) -> void:
	var lowest := INF
	for bone in ["pelvis", "spine_02", "spine_03", "head"]:
		if v.bone_ids.has(bone):
			lowest = minf(lowest, (v.skeleton.global_transform * v.skeleton.get_bone_global_pose(v.bone_ids[bone])).origin.y)
	if lowest == INF: return
	var ray := PhysicsRayQueryParameters3D.create(a.global_position + Vector3.UP * 0.5, a.global_position + Vector3.DOWN * 4.0, 1)
	var hit: Dictionary = a.get_world_3d().direct_space_state.intersect_ray(ray)
	var floor_y: float = (hit.position as Vector3).y if not hit.is_empty() else a.global_position.y
	var drop: float = clampf(lowest - floor_y - 0.14, 0.0, 3.5) * clampf((float(a.death_clock) - 0.9) / 0.5, 0.0, 1.0)
	if drop > 0.0:
		v.global_position.y -= drop
		v.skeleton.force_update_all_bone_transforms()


## Il bruto è grosso davvero: torace e spalle larghi, braccia e cosce spesse, testa della misura giusta.
static func _bulk(v: Node3D) -> void:
	var sk: Skeleton3D = v.skeleton
	for row in [["spine_02", 1.14], ["spine_03", 1.12], ["neck_01", 0.78], ["upperarm_l", 1.08], ["upperarm_r", 1.08], ["lowerarm_l", 1.0], ["lowerarm_r", 1.0],
			["hand_l", 0.85], ["hand_r", 0.85], ["thigh_l", 1.18], ["thigh_r", 1.18], ["calf_l", 0.94], ["calf_r", 0.94]]:
		var i: int = v.bone_ids.get(row[0], -1)
		if i >= 0: sk.set_bone_pose_scale(i, Vector3.ONE * float(row[1]))


## Ruota un osso sopra la clip. Spazio del personaggio: +Z avanti, +Y su, +X sinistra.
static func _bend(pose: Dictionary, named: Dictionary, bone: String, axis: Vector3, angle: float) -> void:
	if named.has(bone):
		pose.q[named[bone]] = Quaternion(axis, angle) * (pose.q[named[bone]] as Quaternion)


## Quello che le clip da sole non danno: il corpo che incassa il colpo da dove arriva, la carica prima di colpire,
## la testa che ti segue, le braccia protese, il respiro. Ogni infetto è diverso dagli altri.
static func _layers(v: Node3D, a: Node3D, st: Dictionary, pose: Dictionary, rig: Dictionary, delta: float, id: int) -> void:
	# I boss hanno il loro modo di incassare i colpi.
	if a.get("hit_age") == null: return
	var named: Dictionary = rig.named
	var heavy: bool = a.kind == 2 or a.kind == 5
	# Da morto con la clip (ragdoll fuori budget, lontano o boss): ogni colpo lo fa sobbalzare. È un ripiego animato, non fisica.
	if a.dead:
		var kick: float = a.ragdoll_kick
		if kick > 0.01:
			_bend(pose, named, "spine_01", Vector3.RIGHT, -kick * 0.3)
			_bend(pose, named, "spine_03", Vector3.RIGHT, kick * 0.22)
		return
	var seed: float = float(id % 97) * 0.731
	var t: float = v.clock
	# Respiro e testa ciondolante: ognuno la tiene storta a modo suo.
	_bend(pose, named, "spine_02", Vector3.RIGHT, sin(t * (1.5 + fposmod(seed, 0.5)) + seed) * 0.022)
	_bend(pose, named, "head", Vector3.BACK, (float(id % 5) - 2.0) * 0.07 + sin(t * 0.9 + seed) * 0.03)
	if heavy:
		_bend(pose, named, "spine_01", Vector3.RIGHT, 0.10)
	if _injury == null: _injury = load(INJURY_PATH) if ResourceLoader.exists(INJURY_PATH) else false
	if _injury: _injury.apply(pose, named, a)
	# Ti ha sentito: busto che si tira indietro, testa che scatta su, braccia che si aprono, poi parte.
	var startle: float = float(st.get("startle", 0.0))
	if startle > 0.0:
		var e: float = sin(clampf(1.0 - startle / 0.4, 0.0, 1.0) * PI)
		_bend(pose, named, "spine_03", Vector3.RIGHT, -0.28 * e)
		_bend(pose, named, "head", Vector3.RIGHT, -0.35 * e)
		_bend(pose, named, "upperarm_l", Vector3.BACK, 0.3 * e)
		_bend(pose, named, "upperarm_r", Vector3.BACK, -0.3 * e)
	# Scavalca (zombie_ai._climb_top): mani avanti sull'ostacolo, busto chino, una gamba che sale.
	var climbing: bool = a.get("_climb_top") != null and float(a._climb_top) > -1.0e20
	var climb: float = move_toward(float(st.get("climb", 0.0)), 1.0 if climbing else 0.0, delta * (8.0 if climbing else 4.0))
	st["climb"] = climb
	if climb > 0.01:
		# Le braccia vanno verso una posa (avanti e un po' su), da qualunque clip: girare quella della clip non basta,
		# nella zoppia il braccio pende di lato e una rotazione attorno a X lo alzava di pochi centimetri.
		# Direzione misurata sullo scheletro (le braccia a T del modello sono già un po' basse): mani ~0,5 m avanti
		# e ~0,18 m sopra la spalla.
		var reach_dir := Vector3(0, 1, 0.6).normalized()
		for side in ["l", "r"]:
			var arm: String = "upperarm_" + side
			if named.has(arm):
				var from_rest := Vector3(1, 0, 0) if side == "l" else Vector3(-1, 0, 0)     # braccio a T: di lato
				pose.q[named[arm]] = (pose.q[named[arm]] as Quaternion).slerp(Quaternion(from_rest, reach_dir), climb * 0.9)
			if named.has("lowerarm_" + side):
				pose.q[named["lowerarm_" + side]] = (pose.q[named["lowerarm_" + side]] as Quaternion).slerp(Quaternion.IDENTITY, climb * 0.7)
		_bend(pose, named, "spine_01", Vector3.RIGHT, 0.32 * climb)
		_bend(pose, named, "thigh_" + ("l" if id % 2 == 0 else "r"), Vector3.RIGHT, -0.9 * climb)
		_bend(pose, named, "calf_" + ("l" if id % 2 == 0 else "r"), Vector3.RIGHT, 1.1 * climb)
	var state: int = a.get("state") if a.get("state") != null else 0
	var world = a.get("world")
	# Chi è più lontano di 30 m non ha bisogno del resto.
	var watcher: Node3D = world.player if world != null and is_instance_valid(world.get("player")) else null
	if watcher == null or watcher.global_position.distance_squared_to(a.global_position) > 900.0:
		return
	# La testa segue il giocatore.
	var look_goal := Vector2.ZERO
	if (state == 1 or state == 2) and not a.crawling:
		var local: Vector3 = a.to_local(watcher.global_position + Vector3.UP * 1.3)
		var yaw: float = clampf(atan2(-local.x, -local.z), -1.0, 1.0)
		var pitch: float = clampf(atan2(1.4 - local.y, Vector2(local.x, local.z).length()), -0.5, 0.5)
		look_goal = Vector2(yaw, pitch)
	var look: Vector2 = st.get("look", Vector2.ZERO)
	look = look.lerp(look_goal, 1.0 - exp(-delta * 7.0))
	st["look"] = look
	_bend(pose, named, "neck_01", Vector3.UP, look.x * 0.35)
	_bend(pose, named, "head", Vector3.UP, look.x * 0.55)
	_bend(pose, named, "head", Vector3.RIGHT, look.y * 0.7)
	# Le braccia si allungano quando ti è vicino e ti insegue.
	var reach: float = st.get("reach", 0.0)
	var wants: float = 1.0 if state == 1 and a.kind in [0, 3] and id % 3 != 0 and not a.crawling else 0.0
	reach = move_toward(reach, wants, delta * 2.2)
	st["reach"] = reach
	if reach > 0.01:
		var swing: float = sin(t * 3.1 + seed) * 0.09
		_bend(pose, named, "upperarm_l", Vector3.RIGHT, -reach * (0.85 + swing))
		_bend(pose, named, "upperarm_r", Vector3.RIGHT, -reach * (0.72 - swing))
		_bend(pose, named, "lowerarm_l", Vector3.RIGHT, -reach * 0.25)
		_bend(pose, named, "lowerarm_r", Vector3.RIGHT, -reach * 0.25)
	# Attacco: carica all'indietro, poi tutto il peso sul colpo.
	# Carica e colpo restano anche dopo un'interruzione (colpito durante la carica) e si spengono in ~0,1 s:
	# prima sparivano in un fotogramma insieme allo stato di attacco.
	var force: float = 1.35 if heavy else 1.0
	if not (state == 2 and a.get("attack_hit") != null and a.attack_hit > 0.01):
		var fade_out: float = exp(-delta * 22.0)
		st["back"] = float(st.get("back", 0.0)) * fade_out
		st["throw"] = float(st.get("throw", 0.0)) * fade_out
		if absf(float(st.back)) + absf(float(st.throw)) > 0.002:
			_bend(pose, named, "spine_01", Vector3.RIGHT, (-0.1 * float(st.back) + 0.14 * float(st.throw)) * force)
			_bend(pose, named, "spine_03", Vector3.RIGHT, (-0.15 * float(st.back) + 0.24 * float(st.throw)) * force)
	if state == 2 and a.get("attack_hit") != null and a.attack_hit > 0.01:
		var windup: float = clampf(a.attack_clock / a.attack_hit, 0.0, 1.0)
		var after: float = maxf(0.0, a.attack_clock - a.attack_hit)
		var spit: bool = str(a.attack_clip) == "Z_Spit"
		var back: float = sin(windup * PI * 0.5) * exp(-after * 16.0)
		var throw_in: float = (1.0 - exp(-after * 22.0)) * exp(-after * 3.5)
		st["back"] = back
		st["throw"] = throw_in
		_bend(pose, named, "spine_01", Vector3.RIGHT, (-0.1 * back + 0.14 * throw_in) * force)
		_bend(pose, named, "spine_03", Vector3.RIGHT, (-0.15 * back + 0.24 * throw_in) * force)
		# Colpo a vuoto: la clip è finita ma l'attacco no. Il peso lo porta avanti, testa giù, poi si riprende.
		# Solo a vuoto davvero (zombie_ai.whiffed): uno schianto lungo che va a segno dopo la clip non deve accasciarsi.
		var whiffed: bool = a.get("whiffed") == true
		var length: float = float(a.attack_len) if a.get("attack_len") != null else float(attack_timing(str(a.attack_clip))[0]) * (float(a.anim_scale) if a.get("anim_scale") != null else 1.0)
		var over: float = a.attack_clock - length
		if whiffed and over > 0.0 and a.kind < 4:
			var slump: float = sin(clampf(over / WHIFF_SECONDS, 0.0, 1.0) * PI)
			_bend(pose, named, "spine_01", Vector3.RIGHT, 0.24 * slump)
			_bend(pose, named, "spine_03", Vector3.RIGHT, 0.2 * slump)
			_bend(pose, named, "head", Vector3.RIGHT, 0.3 * slump)
		if spit:
			# Sputare: inghiotte, butta indietro la testa, frusta in avanti.
			_bend(pose, named, "neck_01", Vector3.RIGHT, -0.38 * back + 0.42 * throw_in)
			_bend(pose, named, "head", Vector3.RIGHT, -0.55 * back + 0.5 * throw_in)
			_bend(pose, named, "spine_02", Vector3.RIGHT, -0.2 * back + 0.3 * throw_in)
		_spit_glow(v, a, windup if spit and after <= 0.0 else 0.0)
	else:
		_spit_glow(v, a, 0.0)
	# Il colpo incassato: il corpo cede da dove è arrivato, poi torna con un rimbalzo.
	var age: float = a.hit_age
	if age < 0.9:
		var env: float = minf(age / 0.05, 1.0) * exp(-age * 5.2) * a.hit_power * (0.6 if heavy else 1.0)
		var rebound: float = env * cos(age * 11.0)
		var dir: Vector3 = a.hit_dir
		if dir.length_squared() < 0.01: dir = Vector3.BACK * -1.0
		var axis: Vector3 = Vector3.UP.cross(dir).normalized()
		# Zone fini del pacchetto lesioni (calf_r, forearm_l...) o vecchie (legs, feet). Il lato è quello colpito:
		# dal nome della zona, sennò da dove spinge il colpo (spinta verso -X = colpo arrivato da sinistra, +X).
		var zone := str(a.hit_zone)
		var side := zone.right(1) if zone.ends_with("_l") or zone.ends_with("_r") else ("l" if dir.x <= 0.0 else "r")
		var group := "torso"
		if zone in ["head", "neck"]: group = "head"
		elif zone == "legs" or zone == "feet" or zone.begins_with("thigh") or zone.begins_with("calf") or zone.begins_with("foot"): group = "legs"
		elif zone.begins_with("upperarm") or zone.begins_with("forearm") or zone.begins_with("hand"): group = "arm"
		match group:
			"head":
				_bend(pose, named, "head", axis, rebound * 0.75)
				_bend(pose, named, "neck_01", axis, rebound * 0.4)
				_bend(pose, named, "spine_03", axis, rebound * 0.14)
			"legs":
				pose.p = (pose.p as Vector3) + Vector3.DOWN * env * 0.07
				_bend(pose, named, "pelvis", axis, rebound * 0.12)
				_bend(pose, named, "spine_02", axis, -rebound * 0.2)
				_bend(pose, named, "thigh_" + side, Vector3.RIGHT, -env * 0.25)
				_bend(pose, named, "calf_" + side, Vector3.RIGHT, env * 0.35)
			"arm":
				_bend(pose, named, "spine_03", axis, rebound * 0.12)
				_bend(pose, named, "upperarm_" + side, axis, env * 0.5)
				_bend(pose, named, "lowerarm_" + side, axis, env * 0.3)
			_:
				_bend(pose, named, "spine_01", axis, rebound * 0.24)
				_bend(pose, named, "spine_02", axis, rebound * 0.26)
				_bend(pose, named, "spine_03", axis, rebound * 0.24)
				_bend(pose, named, "head", axis, -rebound * 0.2)
				# Le braccia seguono il corpo in ritardo.
				_bend(pose, named, "upperarm_l", axis, -env * 0.3)
				_bend(pose, named, "upperarm_r", axis, -env * 0.3)


## Il liquido che si raccoglie in bocca prima dello sputo: si vede arrivare e si fa in tempo a scansarsi.
static func _spit_glow(v: Node3D, a: Node3D, amount: float) -> void:
	if a.kind != 4: return
	var ball: Node3D = v.get_node_or_null("SpitGlow")
	if ball == null:
		if amount <= 0.0: return
		ball = MeshInstance3D.new()
		ball.name = "SpitGlow"
		var mesh := SphereMesh.new()
		mesh.radius = 0.09
		mesh.height = 0.18
		mesh.radial_segments = 8
		mesh.rings = 4
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color("8fd14a")
		mat.emission_enabled = true
		mat.emission = Color("6dff3a")
		mat.emission_energy_multiplier = 2.6
		mesh.material = mat
		(ball as MeshInstance3D).mesh = mesh
		v.add_child(ball)
		ball.top_level = true
	ball.visible = amount > 0.02
	if ball.visible and v.head_piece:
		ball.global_position = a.mouth_position()
		ball.scale = Vector3.ONE * lerpf(0.2, 1.15, amount)


static func _sample(d: Resource, clip: String, t: float) -> Dictionary:
	var c: Dictionary = d.clips[clip]
	var n: int = c.frames
	var f: float = t * d.fps
	if c.loop:
		f = fposmod(f, float(n))
	else:
		f = clampf(f, 0.0, float(n))
	var f0 := int(floor(f))
	var f1 := mini(f0 + 1, n) if not c.loop else (f0 + 1) % n
	var w := f - f0
	var nb: int = d.bones.size()
	var q: PackedFloat32Array = c.q
	var p: PackedFloat32Array = c.p
	var out := []
	for b in nb:
		var i0 := (f0 * nb + b) * 4
		var i1 := (f1 * nb + b) * 4
		var qa := Quaternion(q[i0], q[i0 + 1], q[i0 + 2], q[i0 + 3])
		var qb := Quaternion(q[i1], q[i1 + 1], q[i1 + 2], q[i1 + 3])
		out.append(qa.slerp(qb, w))
	var pa := Vector3(p[f0 * 3], p[f0 * 3 + 1], p[f0 * 3 + 2])
	var pb := Vector3(p[f1 * 3], p[f1 * 3 + 1], p[f1 * 3 + 2])
	return {"q": out, "p": pa.lerp(pb, w)}


static func _rig(v: Node3D, d: Resource) -> Dictionary:
	var key: String = v.model_id
	if _rigs.has(key):
		return _rigs[key]
	var sk: Skeleton3D = v.skeleton
	var info := {"index": [], "pb": [], "rest": [], "pelvis": -1, "porigin": Vector3.ZERO, "ppb": Basis.IDENTITY, "scale": 1.0, "named": {}}
	for name in d.bones:
		var i: int = v.bone_ids.get(String(name).to_lower(), -1)
		info.named[String(name).to_lower()] = info.index.size()
		info.index.append(i)
		if i < 0:
			info.pb.append(Basis.IDENTITY)
			info.rest.append(Basis.IDENTITY)
			continue
		var parent := sk.get_bone_parent(i)
		info.pb.append(sk.get_bone_global_rest(parent).basis if parent >= 0 else Basis.IDENTITY)
		info.rest.append(sk.get_bone_rest(i).basis)
	var pelvis: int = v.bone_ids.get("pelvis", -1)
	if pelvis >= 0:
		info.pelvis = pelvis
		info.porigin = sk.get_bone_rest(pelvis).origin
		var parent := sk.get_bone_parent(pelvis)
		info.ppb = sk.get_bone_global_rest(parent).basis if parent >= 0 else Basis.IDENTITY
		# clip offsets are metres for a 0.95 m pelvis; rescale to this skeleton's units and size
		var h: float = sk.get_bone_global_rest(pelvis).origin.y
		var ppb: Basis = info.ppb
		info.scale = (h / float(d.pelvis_height)) if h > 0.01 else 1.0
	_rigs[key] = info
	return info


static func _write(v: Node3D, rig: Dictionary, pose: Dictionary) -> void:
	var sk: Skeleton3D = v.skeleton
	sk.reset_bone_poses()
	for b in rig.index.size():
		var i: int = rig.index[b]
		if i < 0:
			continue
		var pb: Basis = rig.pb[b]
		var R := Basis(pose.q[b])
		sk.set_bone_pose_rotation(i, (pb.inverse() * R * pb * rig.rest[b]).get_rotation_quaternion())
	if rig.pelvis >= 0:
		var off: Vector3 = (rig.ppb as Basis).inverse() * (pose.p * rig.scale)
		sk.set_bone_pose_position(rig.pelvis, rig.porigin + off)
