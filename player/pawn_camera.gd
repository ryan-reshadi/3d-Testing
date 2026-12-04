class_name PawnCamera
extends Camera3D
## First-person camera: ADS zoom, headbob, slide roll, recoil kick and trauma shake.
## Everything here is cosmetic and runs only on the owning client.

## The arena lights the deck from a sun above the roof, so the underpass, the spawn bays and
## the stairwells sit in shadow with nothing to read them by. A head lamp aimed down the eye
## line lights whatever the player looks at. It casts shadows, because a light that reads
## through a wall would show enemies in the next room.
##
## The cone is a little wider than the view so the pool covers the frame, and the falloff is
## deliberately slower than physical (attenuation 0.5 rather than 1.0): at 1.0 the lamp lit
## the crate in the underpass but vanished by the far side of a spawn bay, five metres away,
## while the deck it was already lit by the sun never needed help. Range covers the longest
## sightline under the deck, so the lamp reaches the end of the corridor it is lighting.
const FLASHLIGHT_RANGE := 28.0
const FLASHLIGHT_ANGLE := 38.0
const FLASHLIGHT_ENERGY := 3.0
const FLASHLIGHT_ATTENUATION := 0.5

var pawn: Pawn
## Local only, and only while this camera is the active view.
var flashlight: SpotLight3D

## Magnification aiming adds on top of the sight's own zoom. The standard sight is 1.5x,
## and at exactly its own zoom the narrowed view barely read as aiming: the map came a
## little closer and the optic stayed small in the frame. Times this, the standard sight
## aims at 1.95x and the 4x sniper reaches the 14 degree floor.
const ADS_MAGNIFY := 1.3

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
	_build_flashlight()


## Hand-held rather than eye-mounted: a little below and to the right of the eye, pitched
## down a few degrees, so it pools light on the floor ahead instead of flat-washing the wall
## the player is staring at.
func _build_flashlight() -> void:
	flashlight = SpotLight3D.new()
	flashlight.name = "Flashlight"
	flashlight.light_color = Color(1.0, 0.96, 0.88)
	flashlight.light_energy = FLASHLIGHT_ENERGY
	flashlight.light_specular = 0.12
	flashlight.spot_range = FLASHLIGHT_RANGE
	flashlight.spot_angle = FLASHLIGHT_ANGLE
	flashlight.spot_angle_attenuation = 1.1
	flashlight.spot_attenuation = FLASHLIGHT_ATTENUATION
	flashlight.shadow_enabled = true
	flashlight.shadow_bias = 0.04
	flashlight.position = Vector3(0.16, -0.12, 0.0)
	flashlight.rotation_degrees = Vector3(-3.0, 0.0, 0.0)
	flashlight.visible = false
	add_child(flashlight)


## The magnification a shot is aimed at: the optic's own zoom times the aim boost. The
## viewmodel holds the weapon at this magnification too, so the pose and the view stay in
## step when either number moves.
static func ads_magnification(zoom: float) -> float:
	return maxf(1.0, zoom) * ADS_MAGNIFY


## Camera FOV for a sight at ADS, on the same scale the look speed is derived from.
## `base_fov` is passed in rather than read from the settings autoload, which a static
## function cannot reach; the capture harness measures the same number.
static func ads_fov(zoom: float, base_fov: float) -> float:
	return clampf(base_fov / ads_magnification(zoom), 14.0, 55.0)


func add_trauma(amount: float) -> void:
	trauma = clampf(trauma + amount, 0.0, 1.0)


func add_kick(amount: float) -> void:
	_kick = minf(_kick + amount, 1.5)


func current_spread_pixels() -> float:
	return 0.0


func _process(delta: float) -> void:
	_t += delta
	if flashlight != null:
		# The lamp belongs to the player looking through this camera: a bot's camera is never
		# current, and a dead player's view has been handed to the spectator camera.
		flashlight.visible = current and pawn != null and pawn.is_local
	if pawn == null:
		return

	var ads := pawn.ads_frac()
	var zoom := 1.0
	if pawn.stats != null:
		zoom = pawn.stats.zoom if ads > 0.01 else 1.0
	var target_fov := Settings.fov_base
	if ads > 0.001:
		target_fov = lerpf(Settings.fov_base, ads_fov(zoom, Settings.fov_base), ads)
	# A touch quicker than the viewmodel's pose: the magnified view leads and the weapon
	# follows into it, so the sight is never settling behind a zoom that has already
	# finished.
	fov = lerpf(fov, target_fov, clampf(delta * 18.0, 0.0, 1.0))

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
