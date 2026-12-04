class_name HumanIntent
extends IntentSource
## Reads the local player's devices. Only ever attached to this client's pawn.

var _pending_look := Vector2.ZERO
var _enabled := true
# Presses are latched until a physics consumer reads them. A single-frame edge sampled
# in _process can otherwise land between two weapon ticks and vanish, which showed up
# as an occasional dropped reload on a slower window.
var _reload_latch: bool = false
var _fire_latch: bool = false


func feed_mouse(relative: Vector2) -> void:
	_pending_look += relative


func set_enabled(value: bool) -> void:
	_enabled = value


func update(_delta: float) -> void:
	look_delta = _pending_look
	_pending_look = Vector2.ZERO
	if not _enabled or not Settings.is_mouse_captured():
		move_dir = Vector2.ZERO
		wish_jump = false
		wish_sprint = false
		wish_crouch = false
		wish_slide = false
		wish_fire = false
		wish_fire_pressed = false
		wish_ads = false
		wish_reload = false
		wish_ability = -1
		wish_weapon = -1
		wish_ultimate = false
		wish_ping = false
		ability_held = [false, false, false]
		_reload_latch = false
		_fire_latch = false
		return

	move_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	wish_jump = Input.is_action_pressed("jump")
	wish_sprint = Input.is_action_pressed("sprint")
	wish_crouch = Input.is_action_pressed("crouch")
	wish_slide = Input.is_action_pressed("slide")
	wish_fire = Input.is_action_pressed("fire")
	if Input.is_action_just_pressed("fire"):
		_fire_latch = true
	wish_fire_pressed = _fire_latch
	wish_ads = Input.is_action_pressed("ads")
	if Input.is_action_just_pressed("reload"):
		_reload_latch = true
	wish_reload = _reload_latch
	if Input.is_action_just_pressed("ability_1"):
		wish_ability = 0
	elif Input.is_action_just_pressed("ability_2"):
		wish_ability = 1
	elif Input.is_action_just_pressed("ability_3"):
		# The med kit every loadout carries, outside the two picked abilities.
		wish_ability = 2
	# Held state drives the charge abilities: a press casts, a hold channels.
	ability_held = [
		Input.is_action_pressed("ability_1"),
		Input.is_action_pressed("ability_2"),
		Input.is_action_pressed("ability_3"),
	]
	wish_weapon = -1
	if Input.is_action_just_pressed("weapon_primary"):
		wish_weapon = WEAPON_PRIMARY
	elif Input.is_action_just_pressed("weapon_secondary"):
		wish_weapon = WEAPON_SECONDARY
	elif Input.is_action_just_pressed("weapon_swap"):
		wish_weapon = WEAPON_SWAP
	wish_ultimate = Input.is_action_just_pressed("ultimate")
	wish_ping = Input.is_action_just_pressed("ping")


func consume_reload() -> void:
	_reload_latch = false
	wish_reload = false


func consume_fire_press() -> void:
	_fire_latch = false
	wish_fire_pressed = false
