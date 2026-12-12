# Nodo: Player/CameraRig (Node3D top_level) nella scena player.tscn.
# Figli: SpringArm3D/Camera3D. Il padre è il CharacterBody3D da seguire.
extends Node3D

const Balance = preload("res://autoload/balance.gd")
@onready var arm: SpringArm3D = $SpringArm3D
@onready var camera: Camera3D = $SpringArm3D/Camera3D
@onready var subject: CharacterBody3D = get_parent() as CharacterBody3D
var trauma: float = 0.0
var sensitivity: float = 1.0
var yaw: float = 0.0
var pitch: float = Balance.CAMERA_PITCH_DEFAULT
var controls_enabled: bool = true
var bob_clock: float = 0.0
const STEP_WALK := 1.3            # metri per passo camminando (4 m/s: ~3 passi al secondo)
const STEP_RUN := 1.8             # correndo (7 m/s: ~3,9 passi al secondo)
var dip: float = 0.0
var lean: float = 0.0
var was_airborne: bool = false
# Dialogo con sceriffo/mercante: ci si sporge sul bancone (0..1, dal viewmodel).
var focus_lean: float = 0.0
# Colpo subito: la testa scatta dalla parte opposta e torna. Da stordito o avvelenato la vista ondeggia.
var punch := Vector2.ZERO
var wobble_clock: float = 0.0
# Mira (0..1) e lo sguardo che segue il peso del fendente.
var aim_amount: float = 0.0
var swing_roll: float = 0.0
var _base_fov: float = 75.0
## Scossa: una botta su una molla smorzata (rad, x = rollio, y = beccheggio), integrata a passo fisso.
## Prima era rumore casuale a ogni fotogramma: "friggeva" e cambiava con gli FPS. Ora è uguale a 30 e a 144 FPS.
const SHAKE_STEP := 1.0 / 120.0
const SHAKE_K := 700.0
const SHAKE_D := 26.0
const SHAKE_KICK := 0.9            # rad/s per unità di scossa
var shake_p := Vector2.ZERO
var shake_v := Vector2.ZERO
var _shake_acc := 0.0
## Sensibilità in mira: lo sguardo rallenta con la mira (0..1 da fp_arms).
const AIM_SENSITIVITY := 0.6

func _ready() -> void:
	top_level = true
	arm.spring_length = 0.0
	arm.collision_mask = 0
	camera.position = Vector3.ZERO
	camera.near = 0.04
	arm.add_excluded_object(subject.get_rid())
	reset_follow()

func _unhandled_input(event: InputEvent) -> void:
	if not controls_enabled or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if event is InputEventMouseMotion:
		var k: float = Balance.CAMERA_SENSITIVITY * sensitivity * lerpf(1.0, AIM_SENSITIVITY, aim_amount)
		yaw -= event.relative.x * k
		pitch = clampf(pitch - event.relative.y * k,
			Balance.CAMERA_PITCH_MIN, Balance.CAMERA_PITCH_MAX)

func _physics_process(delta: float) -> void:
	if controls_enabled:
		var stick := Input.get_vector("look_left", "look_right", "look_up", "look_down")
		var pad: float = Balance.CAMERA_PAD_SPEED * delta * lerpf(1.0, AIM_SENSITIVITY, aim_amount)
		yaw -= stick.x * pad
		pitch = clampf(pitch - stick.y * pad,
			Balance.CAMERA_PITCH_MIN, Balance.CAMERA_PITCH_MAX)
	# Follow the collision body without horizontal lag or third-person orbit.
	var speed: float = Vector2(subject.velocity.x, subject.velocity.z).length()
	var walking: float = clampf(speed / 3.2, 0.0, 1.0)
	# Un passo ogni PI di bob_clock, lungo quanto la falcata: la cadenza segue la velocità vera
	# (accucciato, azzoppato, contro un muro o in accelerazione i passi rallentano). I passi sonori
	# partono da qui (step_index), così suono e ondeggio cadono insieme.
	var stride: float = lerpf(STEP_WALK, STEP_RUN, clampf((speed - Balance.WALK_SPEED) / (Balance.SPRINT_SPEED - Balance.WALK_SPEED), 0.0, 1.0))
	if subject.is_on_floor(): bob_clock += delta * PI * speed / stride
	var bob := Vector3(cos(bob_clock) * 0.012, absf(sin(bob_clock)) * 0.020, 0.0) * walking
	if subject.crouching: bob *= 0.55
	# Atterraggio: piccolo cedimento elastico invece di uno scatto secco.
	if not subject.is_on_floor():
		was_airborne = true
	elif was_airborne:
		was_airborne = false
		dip = 0.055
	dip = move_toward(dip, 0.0, delta * 0.28)
	global_position = subject.global_position + Vector3.UP * (subject.eye_height - dip)
	rotation = Vector3(0, yaw, 0)
	arm.rotation.x = pitch - focus_lean * 0.10
	camera.position = Vector3(0, -0.05, -0.07) * focus_lean
	# Inclinazione laterale quando si corre di lato, più una leggera rotazione del polso.
	var input: Vector2 = Input.get_vector("move_left", "move_right", "move_forward", "move_back") if subject.local_control else subject.network_move
	var target_lean: float = -input.x * (0.045 if subject.sprinting else 0.025)
	lean = lerpf(lean, target_lean, 1.0 - exp(-delta * 6.0))
	step_shake(delta)
	camera.h_offset = bob.x - lean * 0.35
	camera.v_offset = bob.y
	# La mira segue aim_amount (già addolcito in 0,14 s dalle braccia): niente secondo ritardo sullo zoom.
	var target_fov := (79.0 if subject.sprinting else 75.0) + (3.0 if subject.melee.attacking and aim_amount < 0.1 else 0.0)
	_base_fov = lerpf(_base_fov,target_fov,1.0-exp(-delta*5))
	camera.fov = _base_fov - 20.0 * aim_amount
	punch = punch.lerp(Vector2.ZERO, 1.0 - exp(-delta * 7.0))
	wobble_clock += delta
	var woozy: float = subject.status.wobble() if subject.get("status") else 0.0
	camera.rotation.z = lean + sin(bob_clock * 0.5) * 0.0035 * walking + punch.x + swing_roll + sin(wobble_clock * 1.7) * 0.035 * woozy + shake_p.x
	camera.rotation.x = punch.y + sin(wobble_clock * 1.1) * 0.012 * woozy + shake_p.y

## from: da dove è arrivato il colpo, nel mondo. forza 0..1.
func hit_punch(from: Vector3, force: float) -> void:
	var to: Vector3 = from - subject.global_position
	var right: Vector3 = Basis(Vector3.UP, yaw) * Vector3.RIGHT
	var front: Vector3 = Basis(Vector3.UP, yaw) * Vector3.FORWARD
	var sideways: float = clampf(right.dot(to.normalized()), -1.0, 1.0)
	punch += Vector2(sideways * 0.09, front.dot(to.normalized()) * 0.05 + 0.02) * clampf(force, 0.2, 1.2)

func add_shake(amount: float) -> void:
	var dir := Vector2.from_angle(randf() * TAU)
	dir.y = absf(dir.y) * 0.6 + 0.4                 # la botta va un po' più in su che di lato
	shake_v += dir.normalized() * clampf(amount, 0.0, 1.5) * SHAKE_KICK
	trauma = minf(1.0, trauma + amount)             # resta per chi lo legge (HUD, prove)

## Avanza la molla della scossa a passi fissi da 1/120 s: stessa curva a qualunque frame rate.
func step_shake(delta: float) -> void:
	trauma = move_toward(trauma, 0, delta * 2.5)
	_shake_acc = minf(_shake_acc + delta, 0.25)
	while _shake_acc >= SHAKE_STEP:
		_shake_acc -= SHAKE_STEP
		shake_v += (-shake_p * SHAKE_K - shake_v * SHAKE_D) * SHAKE_STEP
		shake_p += shake_v * SHAKE_STEP

func reset_follow() -> void:
	global_position = subject.global_position + Vector3.UP * subject.eye_height
	rotation = Vector3(0, yaw, 0)
	arm.rotation.x = pitch

func movement_direction(input: Vector2) -> Vector3:
	# Si usa solo lo yaw: inclinare la camera non altera la velocità del personaggio.
	return Basis(Vector3.UP, yaw) * Vector3(input.x, 0, input.y)
