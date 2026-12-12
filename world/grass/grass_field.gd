extends Node3D
# Prato GPU della Zona 1 (porting MIT di AndreVallestero/godot-grass-shader, vedi
# art/grass/ATTRIBUTION.md). Ciuffi, sottobosco, cespugli e fiori in un quadrato che segue il
# giocatore (LAYERS); l'altezza arriva dalla stessa griglia della mesh del terreno, la densità
# da una maschera che lascia spogli strade, edifici, acqua, arene e chiazze di terra.
# La maschera viene condivisa con lo shader del terreno, che dipinge la terra battuta.
const Route := preload("res://world/campaign/route.gd")
const RoadNet := preload("res://world/zona1_rifugio/roadnet.gd")
const Layout := preload("res://world/zona1_rifugio/refuge_layout.gd")
const Village := preload("res://world/villaggio/villaggio_layout.gd")
const ROWS := 170
const SPACING := 0.34
# Prolungamento asfaltato verso il lago (terrain.gd, _road_end): non fa parte
# della route, quindi va escluso esplicitamente dalla maschera dell'erba.
const ROAD_END_A := Vector2(6.0, -6.5)
const ROAD_END_B := Vector2(6.0, 2.6)
const CELL := 8.0
# Tutta la Zona 1, multipli di 8 come la griglia del terreno: a ovest la Rocca, a est e a nord le pareti fra le zone.
const ORIGIN := Vector2(-296, -1240)
const SIZE := Vector2(896, 1280)
const MASK_STEP := 2.0
# Imbuto degli incroci: in quanti metri il ramo torna largo come di norma (lo stesso in terrain.gd).
const FUNNEL := 8.0

# Specie del prato, come un prato vero e non un tappeto: ogni strato ha la sua
# pianta CC0 (art/nature), il suo colore, la sua altezza e le sue macchie (band =
# fascia del rumore in cui cresce), così le specie si alternano a gruppi.
const LAYERS := [
	# L'erba è fatta qui (blade_clump): cespi di fili affusolati e curvi, niente modelli già pronti.
	# blades = fili per cespo, segments = snodi del filo, width = larghezza alla base (m), curve = quanto si piega,
	# dryness = quanto è secco lo strato (grass_real.gdshader).
	# Erba da sottobosco (richiesta 2026-12-03): bassa, verde scura, poca paglia. Prima 0,72-0,92 m e color paglia.
	{"look": "blades", "rows": 120, "spacing": 0.4, "height": 0.4, "band": Vector2(0.0, 1.0), "keep": 1.0, "seed": 0.0, "blades": 16, "segments": 4, "width": 0.034, "curve": 0.35, "dryness": 0.12, "spread": 0.2},
	{"look": "blades", "rows": 80, "spacing": 0.58, "height": 0.52, "band": Vector2(0.42, 1.0), "keep": 1.0, "seed": 0.17, "blades": 9, "segments": 4, "width": 0.022, "curve": 0.5, "dryness": 0.3, "spread": 0.18},
	{"look": "blades", "rows": 80, "spacing": 0.5, "height": 0.24, "band": Vector2(0.0, 1.0), "keep": 1.0, "seed": 0.31, "blades": 12, "segments": 3, "width": 0.034, "curve": 0.25, "dryness": 0.05, "spread": 0.22},
	# Qualche macchia più secca, rada: il resto del prato resta verde.
	{"look": "blades", "rows": 64, "spacing": 0.8, "height": 0.28, "band": Vector2(0.62, 1.0), "keep": 1.0, "seed": 0.71, "blades": 9, "segments": 3, "width": 0.025, "curve": 0.45, "dryness": 0.55, "spread": 0.18},
	# Sottobosco rado, ognuno nelle sue macchie (offset): felci e piante a foglia larga, in toni oliva.
	{"mesh": "Fern_1", "rows": 40, "spacing": 1.5, "height": 0.4, "keep": 0.1, "color": Color(0.28, 0.32, 0.15), "seed": 0.23, "offset": 37.0, "lean": 0.08},
	{"mesh": "Plant_1_Big", "rows": 36, "spacing": 1.7, "height": 0.55, "keep": 0.07, "color": Color(0.32, 0.35, 0.16), "seed": 0.41, "offset": 81.0, "lean": 0.08},
	# Piccoli cespugli a gruppetti (il modello è rosso: qui prende il verde del prato). Non fermano chi cammina.
	{"look": "bush", "mesh": "Bush_Common", "rows": 30, "spacing": 2.4, "height": 0.7, "keep": 0.07, "color": Color(0.26, 0.30, 0.14), "seed": 0.63, "offset": 211.0, "lean": 0.05, "stiff": 0.3},
	# Fiori CC0: foglie spente come il prato (dull_mesh), petali di un colore fisso per specie. Pochi, a macchie.
	{"look": "flower", "mesh": "Flower_3_Group", "rows": 64, "spacing": 0.9, "height": 0.36, "keep": 0.08, "seed": 0.89, "lean": 0.1, "petal": Color(1.0, 0.94, 0.28)},
	{"look": "flower", "mesh": "Flower_4_Single", "rows": 44, "spacing": 1.3, "height": 0.3, "keep": 0.05, "seed": 0.47, "offset": 150.0, "lean": 0.1, "petal": Color(1.0, 0.86, 0.22)},
	# Prato lontano: cespi radi fino a ~70 m (preset Alta), vuoti vicino a te dove ci sono quelli veri. Prima finiva a 43 m
	# e dall'alto il prato era un disco attorno al giocatore; oltre, il terreno ha lo stesso verde (ground.gdshader).
	{"look": "blades", "rows": 130, "spacing": 1.3, "height": 0.36, "keep": 1.0, "seed": 0.07, "inner": 15.0, "lean": 0.15, "blades": 4, "segments": 2, "width": 0.06, "curve": 0.3, "dryness": 0.2, "spread": 0.4},
]
# VEGETAZIONE (basso, medio, alto, ultra): moltiplica le righe di ogni strato.
const QUALITY_SCALE := [0.55, 0.75, 0.9, 1.2]
# Chi apre l'erba camminando: giocatori e gli zombie più vicini (raggio in metri).
const PUSHERS := 8
const PLAYER_PUSH := 0.8
const ZOMBIE_PUSH := 0.65
# Il 4×4 in marcia: due cerchi sull'asse, a 1,1 m dal centro (lungo 3,9 m, largo 2,15 m).
const CAR_PUSH := 1.6
const CAR_PUSH_REACH := 1.1
# Niente erba dentro gli abitacoli: la maschera si azzera sotto relitti e 4×4 fermo. La maschera ha celle da 2 m
# lette in lineare (ogni punto pesca le celle entro 2 m), quindi si spegne anche un bordo di VEHICLE_MARGIN attorno
# (lì il terreno diventa terra battuta) e dentro, a 0,3 m dalla carrozzeria, non resta nemmeno un ciuffo.
const VEHICLE_MARGIN := 1.7
# Il fango sotto il 4×4 compare e sparisce in dissolvenza, non di colpo.
const CAR_FADE_TIME := 1.5
const VEHICLE_SCENES := ["res://art/zx_borgo/SM_Borgo_Car_Wreck", "res://art/zx_borgo/SM_Borgo_Police_Wreck", "res://art/zx_borgo/SM_Borgo_Truck_Wreck", "res://art/kaykit_city/car_"]

var world: Node3D
var layers: Array[GPUParticles3D] = []
var density_texture: ImageTexture
var process: ShaderMaterial
var _base: Image                 # maschera senza veicoli (null finché i thread la calcolano)
var _static: Image               # con le buche dei relitti
var _mask: Image                 # con anche il 4×4
var heights_texture: ImageTexture
var _task := -1
var _rows: Array = []            # righe calcolate dai thread: prima la maschera, poi le altezze
var _car_hole: Array = []        # [Transform3D, AABB] dell'ultimo parcheggio del 4×4
var _car_fade := 0.0             # 0 = erba piena sotto il 4×4, 1 = buca piena
var _car_rect := Rect2i()
var _pending: Array[Node3D] = []
var holes := {}                  # chiave di posizione -> [Transform3D, AABB locale]
var _boxes := {}                 # scena -> AABB locale delle mesh
var _dirty := false
var _clock := 0.0

func build(owner_world: Node3D) -> void:
	world = owner_world
	name = "GrassField"
	# La maschera di tutta la Zona 1 la calcolano i thread mentre c'è il menu; fino ad allora niente erba.
	density_texture = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RG8))
	heights_texture = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RF))
	_start_mask()
	world.get_tree().node_added.connect(_vehicle_added)
	for n in world.get_tree().root.find_children("*", "Node3D", true, false): _vehicle_added(n)
	add_to_group("grass_field")
	process = ShaderMaterial.new()
	process.shader = preload("res://world/grass/grass_particles.gdshader")
	process.set_shader_parameter("heights", heights_texture)
	process.set_shader_parameter("height_origin", ORIGIN)
	process.set_shader_parameter("height_cell", CELL)
	process.set_shader_parameter("height_size", Vector2i(1, 1))
	process.set_shader_parameter("density", density_texture)
	process.set_shader_parameter("bounds", Vector4(ORIGIN.x, ORIGIN.y, SIZE.x, SIZE.y))
	for spec in LAYERS:
		var mesh := _mesh_for(spec)
		var p: ShaderMaterial = process.duplicate()
		p.set_shader_parameter("spacing", spec.spacing)
		p.set_shader_parameter("keep", spec.keep)
		p.set_shader_parameter("patch_band", spec.get("band", Vector2(0.0, 1.0)))
		p.set_shader_parameter("seed_shift", spec.seed)
		p.set_shader_parameter("patch_offset", spec.get("offset", 0.0))
		p.set_shader_parameter("lean", spec.get("lean", 0.22))
		p.set_shader_parameter("inner", spec.get("inner", 0.0))
		p.set_shader_parameter("stiff", spec.get("stiff", 1.0))
		p.set_shader_parameter("scale_range", Vector2(0.75, 1.25) * (spec.height / maxf(mesh.get_aabb().size.y, 0.01)))
		p.set_shader_parameter("tall_range", Vector2(0.7, 1.25))
		var view := _particles(p, mesh)
		view.set_meta("spec", spec)
		layers.append(view)
	var settings = world.get("settings_data")
	set_quality(int(settings.get("vegetation", 2)) if settings is Dictionary else 2)
	# Il terreno usa la stessa maschera: dove manca l'erba compare terra battuta (i limiti arrivano con la maschera).
	world.terrain.ground_material.set_shader_parameter("grass_mask", density_texture)

func _start_mask() -> void:
	var clumps := _clumps()
	# Le cache statiche (indici delle strade, luoghi, rumori) nascono qui: i thread poi leggono soltanto.
	density_at(0.0, -300.0, clumps)
	world.terrain.ground_height(0.0, -300.0)
	Route.zone_wall(6.0, Route.WALL_Z)
	_rows.resize(int(SIZE.y / MASK_STEP) + int(SIZE.y / CELL) + 1)
	_task = WorkerThreadPool.add_group_task(_row.bind(clumps), _rows.size(), -1, false, "maschera dell'erba")
	# Il menu tiene l'albero in pausa: il controllo passa da process_frame, che gira lo stesso.
	world.get_tree().process_frame.connect(_poll_mask)

func _poll_mask() -> void:
	if _task >= 0 and not WorkerThreadPool.is_group_task_completed(_task): return
	world.get_tree().process_frame.disconnect(_poll_mask)
	finish_mask()

func _row(i: int, clumps: FastNoiseLite) -> void:
	var mask_rows := int(SIZE.y / MASK_STEP)
	if i < mask_rows:
		var bytes := PackedByteArray()
		bytes.resize(int(SIZE.x / MASK_STEP) * 2)
		var pz: float = ORIGIN.y + (i + 0.5) * MASK_STEP
		for x in int(SIZE.x / MASK_STEP):
			var pair := density_pair(ORIGIN.x + (x + 0.5) * MASK_STEP, pz, clumps)
			bytes[x * 2] = int(pair.x * 255.0)
			bytes[x * 2 + 1] = int(pair.y * 255.0)
		_rows[i] = bytes
	else:
		var floats := PackedFloat32Array()
		floats.resize(int(SIZE.x / CELL) + 1)
		var hz: float = ORIGIN.y + (i - mask_rows) * CELL
		for x in floats.size(): floats[x] = world.terrain.ground_height(ORIGIN.x + x * CELL, hz)
		_rows[i] = floats.to_byte_array()

## Raccoglie le righe dei thread. A GIOCA, se il menu è durato poco, aspetta qui la fine del calcolo.
func finish_mask() -> void:
	if _task < 0: return
	WorkerThreadPool.wait_for_group_task_completion(_task)
	_task = -1
	var mask_rows := int(SIZE.y / MASK_STEP)
	var bytes := PackedByteArray()
	for i in mask_rows: bytes.append_array(_rows[i])
	_base = Image.create_from_data(int(SIZE.x / MASK_STEP), mask_rows, false, Image.FORMAT_RG8, bytes)
	var heights := PackedByteArray()
	for i in range(mask_rows, _rows.size()): heights.append_array(_rows[i])
	var size := Vector2i(int(SIZE.x / CELL) + 1, _rows.size() - mask_rows)
	heights_texture.set_image(Image.create_from_data(size.x, size.y, false, Image.FORMAT_RF, heights))
	_rows.clear()
	_static = _base.duplicate()
	_mask = _base.duplicate()
	density_texture.set_image(_mask)
	for view in layers: view.process_material.set_shader_parameter("height_size", size)
	world.terrain.ground_material.set_shader_parameter("mask_bounds", Vector4(ORIGIN.x, ORIGIN.y, SIZE.x, SIZE.y))
	_dirty = true

func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1

func _particles(p: ShaderMaterial, mesh: Mesh) -> GPUParticles3D:
	var view := GPUParticles3D.new()
	# Mai rinascere (a fine vita il prato lampeggiava) e calcolo a ogni fotogramma, senza
	# interpolare: la piega intorno a chi cammina segue liscia anche oltre i 30 fps.
	view.lifetime = 86400.0
	view.explosiveness = 1.0
	view.fixed_fps = 0
	view.interpolate = false
	view.local_coords = false
	view.process_material = p
	view.draw_pass_1 = mesh
	view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	view.visibility_aabb = AABB(Vector3(-90, -40, -90), Vector3(180, 120, 180))
	add_child(view)
	return view

func _process(_delta: float) -> void:
	if world and is_instance_valid(world.player):
		global_position = world.player.global_position * Vector3(1, 0, 1)
		_update_pushers()
	if _task >= 0 and (world.get("started") or WorkerThreadPool.is_group_task_completed(_task)): finish_mask()
	_clock -= _delta
	if _clock <= 0.0 and _base:
		_clock = 0.1
		_update_holes(0.1)

func _vehicle_added(node: Node) -> void:
	if node is Node3D and node.scene_file_path != "":
		for prefix in VEHICLE_SCENES:
			if node.scene_file_path.begins_with(prefix): _pending.append(node)

## Le posizioni arrivano dopo add_child: le buche si scavano al giro dopo. La buca del 4×4 si apre da fermo e si
## richiude in marcia in CAR_FADE_TIME; si ridisegna solo il suo rettangolo, non tutte le buche dei relitti.
func _update_holes(step := 0.1) -> void:
	for node in _pending:
		if is_instance_valid(node) and node.is_inside_tree(): _hole(node, node.scene_file_path, node.global_transform)
	_pending.clear()
	var expedition = world.get("expedition")
	var car = expedition.get("car") if expedition else null
	var target := 0.0
	var moved := false
	if car and is_instance_valid(car) and car.visual and absf(car.speed) < 0.2:
		target = 1.0
		if _car_hole.is_empty() or _car_hole[0].origin.distance_to(car.global_position) > 0.5 or _car_hole[0].basis.z.dot(car.global_basis.z) < 0.995:
			_car_hole = [car.global_transform, _box(car.visual.model, "ranger")]
			moved = true
	var fade := move_toward(_car_fade, target, step / CAR_FADE_TIME)
	var changed := _dirty
	if _dirty:
		_dirty = false
		_static.copy_from(_base)
		for key in holes: _carve(_static, holes[key][0], holes[key][1], 1.0)
		_mask.copy_from(_static)
		_car_rect = Rect2i()
		moved = true
	if moved or fade != _car_fade:
		_car_fade = fade
		if _car_rect.has_area(): _mask.blit_rect(_static, _car_rect, _car_rect.position)
		_car_rect = _carve(_mask, _car_hole[0], _car_hole[1], _car_fade) if not _car_hole.is_empty() and _car_fade > 0.0 else Rect2i()
		changed = true
	if changed: density_texture.update(_mask)

func _hole(node: Node3D, scene: String, at: Transform3D) -> void:
	var c := at * _box(node, scene).get_center()
	# I relitti delle altre zone non toccano la maschera.
	if not Rect2(ORIGIN, SIZE).grow(VEHICLE_MARGIN + 6.0).has_point(Vector2(c.x, c.z)): return
	holes[str(at.origin.snapped(Vector3.ONE * 0.5))] = [at, _boxes[scene]]
	_dirty = true

func _box(node: Node3D, scene: String) -> AABB:
	if not _boxes.has(scene):
		var box := AABB()
		var inv := node.global_transform.affine_inverse()
		for mi in node.find_children("*", "MeshInstance3D", true, false):
			var b: AABB = (inv * (mi as MeshInstance3D).global_transform) * (mi as MeshInstance3D).mesh.get_aabb()
			box = b if box.size == Vector3.ZERO else box.merge(b)
		_boxes[scene] = box
	return _boxes[scene]

## Celle della maschera abbassate di "strength" dove cade il veicolo (rettangolo ruotato, più il margine).
## Restituisce il rettangolo di celle toccato.
func _carve(image: Image, at: Transform3D, box: AABB, strength: float) -> Rect2i:
	var turn := at.basis.orthonormalized().inverse()
	# Il margine è un quadrato allineato alla maschera: visto dal veicolo ruotato sporge di più (|cos| + |sin|).
	var a := atan2(at.basis.x.z, at.basis.x.x)
	var half := Vector2(box.size.x, box.size.z) * 0.5 * Vector2(at.basis.x.length(), at.basis.z.length()) + Vector2.ONE * VEHICLE_MARGIN * (absf(cos(a)) + absf(sin(a)))
	var reach := half.length()
	var c := at * box.get_center()
	var x0 := int(floor((c.x - reach - ORIGIN.x) / MASK_STEP)); var x1 := int(ceil((c.x + reach - ORIGIN.x) / MASK_STEP))
	var z0 := int(floor((c.z - reach - ORIGIN.y) / MASK_STEP)); var z1 := int(ceil((c.z + reach - ORIGIN.y) / MASK_STEP))
	var rect := Rect2i(Vector2i(maxi(x0, 0), maxi(z0, 0)), Vector2i.ZERO)
	rect.end = Vector2i(mini(x1, image.get_width() - 1) + 1, mini(z1, image.get_height() - 1) + 1)
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var w := Vector3(ORIGIN.x + (x + 0.5) * MASK_STEP, c.y, ORIGIN.y + (z + 0.5) * MASK_STEP)
			var l := turn * (w - c)
			if absf(l.x) <= half.x and absf(l.z) <= half.y: image.set_pixel(x, z, image.get_pixel(x, z) * (1.0 - strength))
	return rect if rect.has_area() else Rect2i()

## Giocatori e zombie vicini piegano l'erba: solo grafica, ogni macchina usa le posizioni che già vede.
func _update_pushers() -> void:
	var list := PackedVector4Array()
	var me: Vector3 = world.player.global_position
	var actors = world.get("actors")
	var bodies: Array = actors.values() if actors is Dictionary and not actors.is_empty() else [world.player]
	for body in bodies:
		if list.size() < PUSHERS and is_instance_valid(body) and body.is_inside_tree():
			list.append(_pusher(body.global_position, PLAYER_PUSH))
	# Il 4×4 in marcia apre l'erba davanti e dietro, invece di attraversarla (da fermo c'è già la buca).
	var expedition = world.get("expedition")
	var car = expedition.get("car") if expedition else null
	if car and is_instance_valid(car) and absf(car.speed) > 0.5 and me.distance_squared_to(car.global_position) < 900.0:
		for k in [-1.0, 1.0]:
			if list.size() < PUSHERS: list.append(_pusher(car.global_position + car.global_basis.z * k * CAR_PUSH_REACH, CAR_PUSH))
	var near: Array = []
	for t in world.get("targets") if world.get("targets") is Array else []:
		if is_instance_valid(t) and t.is_inside_tree():
			var d: float = me.distance_squared_to(t.global_position)
			if d < 900.0: near.append([d, t.global_position])
	near.sort_custom(func(a, b): return a[0] < b[0])
	for z in near:
		if list.size() >= PUSHERS: break
		list.append(_pusher(z[1], ZOMBIE_PUSH))
	list.resize(PUSHERS)
	for view in layers:
		view.process_material.set_shader_parameter("pushers", list)

static func _pusher(at: Vector3, radius: float) -> Vector4:
	return Vector4(at.x, at.y, at.z, radius)

## La mesh di uno strato: ciuffo a colore piatto, fiore con i suoi materiali, cespuglio a foglie, filo d'erba lontano.
func _mesh_for(spec: Dictionary) -> Mesh:
	var look: String = spec.get("look", "")
	if look == "blades":
		var clump := blade_clump(spec.blades, spec.segments, spec.width, spec.curve, spec.spread, int(spec.seed * 1000.0))
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://world/grass/grass_real.gdshader")
		mat.set_shader_parameter("dryness", spec.dryness)
		clump.surface_set_material(0, mat)
		return clump
	if look == "":
		return tuft(spec.mesh, spec.color)
	var source: Node3D = load("res://art/nature/" + spec.mesh + ".gltf").instantiate()
	var found: MeshInstance3D = source.find_children("*", "MeshInstance3D", true, false)[0]
	var mesh: ArrayMesh = found.mesh.duplicate() if look == "bush" else dull_mesh(found.mesh)
	source.free()
	if look == "flower":
		# Nelle particelle COLOR è il seme del ciuffo (grass_particles.gdshader), non il colore del modello: i petali
		# letti dai vertici uscivano verdi o rosa a caso. Ogni specie ha il suo colore fisso.
		mesh = mesh.duplicate()
		for s in mesh.get_surface_count():
			var m := mesh.surface_get_material(s)
			if m is BaseMaterial3D:
				var petal: BaseMaterial3D = m.duplicate()
				petal.vertex_color_use_as_albedo = false
				petal.albedo_texture = null   # i petali della texture sono rossi: il colore lo decide la specie
				petal.albedo_color = spec.petal
				mesh.surface_set_material(s, petal)
	if look == "bush":
		for s in mesh.get_surface_count():
			var mat := ShaderMaterial.new()
			mat.shader = preload("res://world/grass/bush_lowpoly.gdshader")
			var original := mesh.surface_get_material(s) as BaseMaterial3D
			if original: mat.set_shader_parameter("leaf", original.albedo_texture)
			mat.set_shader_parameter("base_color", spec.color)
			mat.set_shader_parameter("mesh_height", mesh.get_aabb().size.y)
			mesh.surface_set_material(s, mat)
	return mesh

# VEGETAZIONE: meno piante e raggio più corto sulle macchine lente; al minimo niente fiori.
func set_quality(level: int) -> void:
	var factor: float = QUALITY_SCALE[clampi(level, 0, QUALITY_SCALE.size() - 1)]
	for view in layers:
		var spec: Dictionary = view.get_meta("spec")
		view.visible = level > 0 or not spec.get("look", "") in ["flower", "bush"]
		var rows := int(spec.rows * factor)
		if view.amount == rows * rows: continue
		view.process_material.set_shader_parameter("rows", rows)
		view.process_material.set_shader_parameter("radius", rows * spec.spacing * 0.48)
		view.amount = rows * rows
		view.restart()

static func tuft(id: String, color: Color) -> ArrayMesh:
	var source: Node3D = load("res://art/nature/" + id + ".gltf").instantiate()
	var found: MeshInstance3D = source.find_children("*", "MeshInstance3D", true, false)[0]
	var mesh: ArrayMesh = found.mesh.duplicate()
	source.free()
	for s in mesh.get_surface_count():
		var mat := ShaderMaterial.new()
		mat.shader = preload("res://world/grass/grass_lowpoly.gdshader")
		var original := mesh.surface_get_material(s) as BaseMaterial3D
		mat.set_shader_parameter("base_color", original.albedo_color.lerp(color, 0.95) if original else color)
		mat.set_shader_parameter("mesh_height", mesh.get_aabb().size.y)
		mesh.surface_set_material(s, mat)
	return mesh

# Le piante CC0 (art/nature) prendono il colore dai vertici, un verde molto saturo, su atlanti chiari: foglie ed erba
# passano a oliva/paglia come il prato, petali, funghi e sassi restano coi loro colori, appena spenti.
const LEAF_TINT := Color(1.0, 0.86, 0.56)
const OTHER_TINT := Color(0.95, 0.9, 0.84)
static var _dulled := {}

## Copia spenta di un materiale (una per materiale originale, condivisa).
static func dull_material(mat: Material) -> Material:
	if not mat is BaseMaterial3D: return mat
	if not _dulled.has(mat):
		if _leafy(mat.albedo_texture):
			# Il verde dei vertici non si spegne moltiplicando: si lascia fuori e si desatura (shader del vento del prato).
			var leaf := ShaderMaterial.new()
			leaf.shader = preload("res://world/zona1_rifugio/foliage_wind.gdshader")
			leaf.set_shader_parameter("albedo_tex", mat.albedo_texture)
			leaf.set_shader_parameter("tint", LEAF_TINT)
			leaf.set_shader_parameter("fade", 0.6)
			leaf.set_shader_parameter("sway", 0.02)
			_dulled[mat] = leaf
		else:
			var copy: BaseMaterial3D = mat.duplicate()
			copy.albedo_color = mat.albedo_color * OTHER_TINT
			_dulled[mat] = copy
	return _dulled[mat]

## Foglie ed erba del pacchetto stanno in due atlanti (Leaves.png, Grass.png); petali, funghi e sassi in altri.
static func _leafy(tex: Texture2D) -> bool:
	return tex != null and (tex.resource_path.get_file().begins_with("Leaves") or tex.resource_path.get_file().begins_with("Grass"))

## Stessa mesh con i materiali spenti (cache per mesh: i MultiMesh e le particelle la condividono).
static func dull_mesh(mesh: Mesh) -> Mesh:
	if not _dulled.has(mesh):
		var copy: Mesh = mesh.duplicate()
		for s in copy.get_surface_count(): copy.surface_set_material(s, dull_material(mesh.surface_get_material(s)))
		_dulled[mesh] = copy
	return _dulled[mesh]

## Spegne i verdi di una pianta già nella scena (felci, ciuffi e fiori sparsi a mano).
static func dull(node: Node) -> void:
	if node is MeshInstance3D and node.mesh:
		for s in node.mesh.get_surface_count():
			var mat: Material = node.get_surface_override_material(s)
			node.set_surface_override_material(s, dull_material(mat if mat else node.mesh.surface_get_material(s)))
	for child in node.get_children(): dull(child)

## Un cespo d'erba: "count" fili che partono da un ciuffetto largo "spread" metri, si aprono a raggiera e si piegano
## verso l'esterno. Alto 1 m (le particelle lo scalano). UV come vuole grass_real.gdshader; UV2.x = caso del filo.
static func blade_clump(count: int, segments: int, width: float, curve: float, spread: float, seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + 9001
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in count:
		var yaw := rng.randf_range(0.0, TAU)
		var out := Vector3(cos(yaw), 0.0, sin(yaw))
		var root := out * sqrt(rng.randf()) * spread
		var tall := rng.randf_range(0.55, 1.0)
		var lean := rng.randf_range(0.05, 0.3)
		var bend := curve * rng.randf_range(0.6, 1.4)
		# Il filo è largo di traverso alla sua direzione, e un po' ruotato su sé stesso.
		var across := out.rotated(Vector3.UP, PI * 0.5 + rng.randf_range(-0.5, 0.5))
		var own := rng.randf()
		var spine: Array[Vector3] = []
		for k in segments + 1:
			var t := float(k) / segments
			spine.append(root + out * (lean * t + bend * t * t) * tall + Vector3.UP * tall * t * (1.0 - 0.25 * bend * t * t))
		for k in segments:
			var t0 := float(k) / segments
			var t1 := float(k + 1) / segments
			var w0 := width * pow(1.0 - t0, 0.7)
			var w1 := width * pow(1.0 - t1, 0.7)
			var a0 := spine[k] - across * w0; var b0 := spine[k] + across * w0
			var a1 := spine[k + 1] - across * w1; var b1 := spine[k + 1] + across * w1
			var facing := (spine[k + 1] - spine[k]).cross(across).normalized()
			var quad := [[a0, -1.0, t0], [b0, 1.0, t0], [b1, 1.0, t1], [a0, -1.0, t0], [b1, 1.0, t1], [a1, -1.0, t1]]
			for v in quad:
				st.set_normal((facing + across * v[1] * 0.35).normalized())
				st.set_uv(Vector2(v[1], v[2] * tall))
				st.set_uv2(Vector2(own, 0.0))
				st.add_vertex(v[0])
	return st.commit()

static var _yards = null   # luoghi fuori strada dentro la maschera (nascono sul thread principale, nel primo density_pair di _start_mask)
static var _tracks: Array = []   # piste di terra [da, a, mezza larghezza]: vialetti e raccordi con le strade

## Erba (x) per le particelle e prato dipinto sul suolo (y). Il suolo verde arriva fin sotto il bordo
## dell'asfalto: con celle da 2 m lette in lineare, altrimenti lungo ogni strada restava una banchina di sabbia.
static func density_pair(x: float, z: float, clumps: FastNoiseLite) -> Vector2:
	if _yards == null: _build_tracks()
	if z > 10.5: return Vector2.ZERO
	if Layout.occupied(x, z): return Vector2.ZERO
	if Village.corridor(x, z): return Vector2.ZERO
	var p := Vector2(x, z)
	# Rami: mezzo nastro (2,2 m) più l'imbuto degli incroci, con la stessa formula dell'asfalto (terrain.gd).
	var funnel := 1.0 + 0.55 * pow(1.0 - clampf(RoadNet.junction_distance(p) / FUNNEL, 0.0, 1.0), 2.0)
	var road: float = minf(Route.road_distance(p) - Route.ROAD_HALF - 0.1, RoadNet.distance(p) - RoadNet.WIDTH * 0.5 * funnel - 0.1)
	# Vie del Borgo: larghe come la statale, con l'imbocco aperto sulla statale (terrain.gd _side_roads).
	var flare := 1.0 + 0.9 * pow(1.0 - clampf(Route.road_distance(p) / 14.0, 0.0, 1.0), 2.0)
	road = minf(road, RoadNet.wide_distance(p) - RoadNet.WIDTH * 0.5 * RoadNet.VILLAGE_STREET_WIDTH * flare - 0.1)
	road = minf(road, _segment_distance(p, ROAD_END_A, ROAD_END_B) - 3.7)
	var d := smoothstep(5.0, 9.0, RoadNet.arena_distance(p))
	if Layout.yard(Vector3(x, 0, z)): d *= 0.25
	# Attorno alla torre l'erba arriva fino ai muri.
	d *= smoothstep(6.5, 8.0, p.distance_to(Vector2(RoadNet.SITES["dungeon"].x - 3.0, RoadNet.SITES["dungeon"].z)))
	# Verso il valico del deserto il prato si dirada; sulle pareti di roccia non cresce.
	d *= smoothstep(Route.WALL_Z, Route.WALL_Z + 60.0, z) * (1.0 - smoothstep(12.0, 30.0, Route.edge_rise(x, z)))
	# Niente erba dentro gli edifici dei luoghi sulla statale (la fattoria isolata): un'aia di terra battuta.
	for yard in _yards: d *= smoothstep(16.0, 24.0, p.distance_to(yard))
	# Vialetti e raccordi: terra battuta larga quanto un carro, dal bordo morbido.
	for t in _tracks: d *= smoothstep(t[2], t[2] + 0.9, _segment_distance(p, t[0], t[1]))
	# Chiazze di terra e ciuffi più fitti: il prato non è un tappeto uniforme.
	var n := clumps.get_noise_2d(x, z)
	d *= smoothstep(-0.8, -0.55, n)
	d = clampf(d * (0.75 + 0.25 * smoothstep(0.1, 0.5, n)), 0.0, 1.0)
	# Sterrati: i ciuffi partono a 30 cm dal bordo; le celle da 2 m lette in lineare ne portano qualcuno rado fino
	# al ciglio, come su una strada di campagna, ma non in mezzo alla carreggiata.
	return Vector2(d * smoothstep(0.4, 0.9, road), d * smoothstep(-1.6, -1.0, road))

static func density_at(x: float, z: float, clumps: FastNoiseLite) -> float:
	return density_pair(x, z, clumps).x

## Ogni costruzione vicino a una strada ha il suo accesso, ogni ramo cieco arriva alla sua radura.
static func _build_tracks() -> void:
	_yards = PackedVector2Array()
	_tracks = []
	for place in Route.places():
		var at := Vector2(place.at.x, place.at.z)
		if place.kind in Route.ON_ROAD or not Rect2(ORIGIN, SIZE).has_point(at): continue
		_yards.append(at)
		var road: Vector3 = Route.nearest_road(place.at)
		_tracks.append([at, Vector2(road.x, road.z), 1.4])
	# Fattoria diroccata: dalla porta (lato nord, primo modulo) al ramo più vicino.
	var door := Vector2(Layout.FARM.x + 2.0, Layout.FARM.z - 1.0)
	_tracks.append([door, _nearest_on_paths(door), 1.2])
	# Casa del Vecchio: dalla porta est al portone ovest del recinto (town_fence.gd, WEST_GATE_Z = -9).
	_tracks.append([Vector2(Layout.CABIN.x + Layout.RUIN_SIZE + 1.0, Layout.CABIN.z + 2.0), Vector2(Layout.FENCE_MIN.x - 1.5, -9.0), 1.1])
	# Rami ciechi: l'asfalto finisce, una pista di terra porta fino alla radura dell'arena.
	for path in RoadNet.paths():
		for end in [path[0], path[path.size() - 1]]:
			var tip := Vector2(end.x, end.z)
			if RoadNet.junction_distance(tip) < 1.0 or Route.road_distance(tip) < 4.0 or Village.inside(end.x, end.z): continue
			for arena in RoadNet.arenas():
				var center := Vector2(arena.x, arena.z)
				if tip.distance_to(center) < 45.0 and tip.distance_to(center) > 6.0: _tracks.append([tip, center, 1.5])

static func _nearest_on_paths(p: Vector2) -> Vector2:
	var best := p
	var distance := INF
	for path in RoadNet.paths():
		for i in range(path.size() - 1):
			var a := Vector2(path[i].x, path[i].z)
			var ab := Vector2(path[i + 1].x, path[i + 1].z) - a
			var on := a + ab * clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
			if p.distance_to(on) < distance: distance = p.distance_to(on); best = on
	return best

static func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
	return p.distance_to(a + ab * t)

static func _clumps() -> FastNoiseLite:
	var clumps := FastNoiseLite.new()
	clumps.seed = 4417
	clumps.frequency = 0.045
	return clumps
