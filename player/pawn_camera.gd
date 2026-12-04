class_name PawnCamera
extends Camera3D
## First-person camera: ADS zoom, headbob, slide roll, recoil kick and trauma shake.
## Everything here is cosmetic and runs only on the owning client.

var pawn: Pawn

var trauma: float = 0.0
var _bob: float = 0.0
var _noise := FastNoiseLite.new()
var _t: float = 0.0
var _roll: float = 0.0
var _offset := Vector3.ZERO
var _kick := 0.0


func _ready() -> void:
	fov = Settings.fov_base
	near = 0.03
	far = 500.0
	_noise.seed = 1337
	_noise.frequency = 0.9


func add_trauma(amount: float) -> void:
	trauma = clampf(trauma + amount, 0.0, 1.0)


func add_kick(amount: float) -> void:
	_kick = minf(_kick + amount, 1.5)


func current_spread_pixels() -> float:
	return 0.0


func _process(delta: float) -> void:
	_t += delta
	if pawn == null:
		return

	var ads := pawn.ads_frac()
	var zoom := 1.0
	if pawn.stats != null:
		zoom = pawn.stats.zoom if ads > 0.01 else 1.0
	var target_fov := Settings.fov_base
	if ads > 0.001:
		target_fov = clampf(Settings.fov_base / maxf(1.0, zoom), 14.0, Settings.fov_base)
		target_fov = lerpf(Settings.fov_base, minf(target_fov, 55.0), ads)
	fov = lerpf(fov, target_fov, clampf(delta * 14.0, 0.0, 1.0))

	var horiz := Vector2(pawn.velocity.x, pawn.velocity.z).length()
	if Settings.headbob_enabled and pawn.is_on_floor():
		_bob += delta * horiz * 1.7
		var amp := 0.016 * (1.0 - ads * 0.75)
		_offset = Vector3(cos(_bob) * amp, absf(sin(_bob)) * amp, 0.0)
	else:
		_offset = _offset.lerp(Vector3.ZERO, delta * 6.0)

	# Slide roll plus a little lean when strafing.
	var target_roll := 0.0
	if pawn.is_sliding():
		target_roll = deg_to_rad(-4.0)
	else:
		target_roll = -pawn.lateral_input() * deg_to_rad(1.4) * (1.0 - ads * 0.6)
	_roll = lerpf(_roll, target_roll, clampf(delta * 8.0, 0.0, 1.0))

	_kick = maxf(0.0, _kick - delta * 6.0)
	trauma = maxf(0.0, trauma - delta * 1.6)
	var shake := trauma * trauma
	var shake_off := Vector3(
		_noise.get_noise_2d(_t * 40.0, 0.0) * 0.06,
		_noise.get_noise_2d(0.0, _t * 40.0) * 0.05,
		0.0
	) * shake

	# The eye trails the body through a step (Pawn.step_view_offset) so a flight of stairs is
	# a rise rather than a series of 0.6 m jumps; the body itself snapped on the physics side.
	position = _offset + shake_off + Vector3(0, 0, _kick * 0.03) - Vector3.UP * pawn.step_view_offset()
	rotation.z = _roll + _noise.get_noise_2d(_t * 30.0, 5.0) * shake * 0.05
