class_name HealthPickup
extends Area3D
## A walk-over health pack. Availability is owned by the server (or by an
## offline game); clients only request a pickup and wait for the heal broadcast.

const HEAL_AMOUNT := 50.0
const RESPAWN_TIME := 25.0
const TRIGGER_RADIUS := 1.35
## Server-side tolerance for a client request: trigger radius plus latency.
const PICK_RANGE := 2.6
const CHECK_INTERVAL := 0.2
const REQUEST_INTERVAL := 0.35
const COLOR := Color(0.28, 1.0, 0.55)

var index: int = 0
var available: bool = true

var _cooldown: float = 0.0
var _check_timer: float = 0.0
var _request_timer: float = 0.0
var _anim: float = 0.0
var _visual: Node3D
var _float: Node3D


func _ready() -> void:
	collision_layer = Kit.INTERACT_LAYER
	collision_mask = Kit.PAWN_LAYER
	monitoring = true
	monitorable = false
	var shape := SphereShape3D.new()
	shape.radius = TRIGGER_RADIUS
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(0.0, 0.5, 0.0)
	add_child(cs)
	_build_visual()


func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)

	var pad := Kit.make_cylinder(0.72, 0.03, Kit.solid_material(COLOR, 1.6))
	pad.position = Vector3(0.0, 0.015, 0.0)
	_visual.add_child(pad)

	_float = Node3D.new()
	_float.name = "Pack"
	_visual.add_child(_float)

	var shell := Kit.make_rounded_box(Vector3(0.5, 0.32, 0.38), Kit.solid_material(Color(0.86, 0.95, 0.9), 0.05), 0.05, 3)
	shell.position = Vector3(0.0, 0.42, 0.0)
	_float.add_child(shell)

	var cross_mat := Kit.solid_material(COLOR, 2.2)
	var cross_h := Kit.make_box(Vector3(0.28, 0.06, 0.08), cross_mat)
	cross_h.position = Vector3(0.0, 0.6, 0.0)
	_float.add_child(cross_h)
	var cross_v := Kit.make_box(Vector3(0.08, 0.06, 0.28), cross_mat)
	cross_v.position = Vector3(0.0, 0.6, 0.0)
	_float.add_child(cross_v)

	var light := OmniLight3D.new()
	light.position = Vector3(0.0, 0.7, 0.0)
	light.light_color = COLOR
	light.light_energy = 1.1
	light.omni_range = 3.2
	light.shadow_enabled = false
	_visual.add_child(light)


func _process(delta: float) -> void:
	if available and _float != null:
		_anim += delta
		_float.rotation.y = _anim * 1.1
		_float.position.y = sin(_anim * 2.0) * 0.05
	tick(delta)


## Advances cooldown and detection. Public so tests can drive it without frames.
func tick(delta: float) -> void:
	if not available:
		if _is_authority():
			_cooldown -= delta
			if _cooldown <= 0.0:
				set_available(true)
		return
	if not Game.has_match() or not Game.is_live():
		return
	_check_timer -= delta
	_request_timer = maxf(0.0, _request_timer - delta)
	if _check_timer > 0.0:
		return
	_check_timer = CHECK_INTERVAL
	for body in get_overlapping_bodies():
		var pawn := body as Pawn
		if pawn == null or not pawn.is_alive:
			continue
		if pawn.health.hp >= pawn.health.max_hp:
			continue
		if _is_authority():
			# Only consume for pawns this process controls (host, bots). A remote
			# client's pawn is interpolated here, so its owner sends the request
			# instead and the server validates it with that request.
			if pawn.is_controlled_here():
				consume(pawn)
				return
			continue
		if pawn.is_local and _request_timer <= 0.0:
			_request_timer = REQUEST_INTERVAL
			Net.send_health_pickup(index)
			return


## Server/offline path: restores health, hides the pack and starts the respawn.
func consume(pawn: Pawn) -> float:
	if not available or not _is_authority():
		return 0.0
	if pawn == null or not pawn.is_alive:
		return 0.0
	var healed := pawn.heal(HEAL_AMOUNT)
	if healed <= 0.0:
		return 0.0
	set_available(false)
	Audio.play_3d("ability_buff", global_position, -3.0)
	AbilityFx.spawn_ring(pawn, global_position, 1.1, COLOR)
	if pawn.is_local:
		Events.hud_toast.emit("+%d HEALTH" % int(healed))
	if Net.online and multiplayer.is_server():
		Net.send_heal(pawn.slot, healed)
		Game.push_match_state()
	return healed


func set_available(value: bool) -> void:
	available = value
	_cooldown = 0.0 if value else RESPAWN_TIME
	_check_timer = 0.0
	if _visual != null:
		_visual.visible = value


func _is_authority() -> bool:
	return not Net.online or multiplayer.is_server()
