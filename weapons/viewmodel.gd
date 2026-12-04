class_name Viewmodel
extends Node3D
## Procedural first-person weapon, built from primitives from the weapon's own stats.
## Handles hip/ADS poses, sway, recoil kick, the per-weapon reload and muzzle flash.

var pawn: Pawn
var stats: ComputedStats

var _gun: GunModel
var _muzzle: Node3D
var _flash: MeshInstance3D
var _flash_light: OmniLight3D
var _rig: Node3D

var _base_scale := 0.55
var _sight := 0.075
## Distance from the eye to the weapon at ADS, at the standard sight's magnification: an
## arm's length, close enough that the receiver and the optic read at full size in the
## sight picture instead of floating at the far end of the frame.
const ADS_DIST := 0.47

## The hold each archetype gets while aiming. 0.47 m is the base, and the bulky guns are
## a little further out: a shotgun's receiver is 90 mm wide against the AR's 70 and its
## stock reaches 0.26 m back, so at arm's length its own body took 13.6% of the frame's
## width and 37% of the band under the reticle, against 9.8% and 29% at 0.55 m. They
## still read as held close - a 0.55 m shotgun under the aim magnification is 40% larger
## on screen than a 0.59 m one at the old hip zoom - they just stop covering the target.
const ADS_HOLDS := {
	"smg": 0.47,
	"ar": 0.47,
	"arc": 0.47,
	"dmr": 0.47,
	"sniper": 0.47,
	"lmg": 0.52,
	"shotgun": 0.55,
}
## The sight every weapon ships with. The hold is only pushed out by what a mounted optic
## magnifies above this, so the standard sight's pose is the same on every weapon.
const STANDARD_ZOOM := 1.5
## Muzzle flash size in metres at the muzzle, before the weapon's own scale. A 0.22 m
## emissive quad one metre from the eye, bloomed at 4x, washed a third of the frame white
## on every shot; the flash marks the shot, it is not a screen effect.
const FLASH_SIZE := 0.12
## Share of the frame height the flash is fitted to. A fixed world size cannot work: the
## same sprite is a spark on a rifle a metre out and 18% of the frame on a pistol half a
## metre from the eye, and narrows again under an optic's zoom.
const FLASH_SCREEN := 0.06
var _hip_pos := HIP_POS
var _hip_rot := HIP_ROT

var _sway := Vector2.ZERO
var _sway_target := Vector2.ZERO
var _kick := 0.0
var _flash_t := 0.0
var _reload_t := 0.0
var _reload_total := 0.0
var _reload_rounds: int = 0
var _reload_pose: Dictionary = {}
var _mag_home := Vector3.ZERO
var _mag_glow_energy := 1.0
var _bob := 0.0
var _sprint_dip := 0.0
## The smoothed hip/ADS/sway pose, kept apart from the gun node's transform: the node
## is base + reload overlay, so it cannot double as the smoothing state.
var _base_pos := Vector3.ZERO
var _base_rot := Vector3.ZERO

# Hip holds are authored around the shooter's hands, not around the middle of the frame:
# the grip sits 0.36-0.52 m from the eye, just inside the bottom-right corner, with the
# stock behind it and the muzzle converging toward screen centre. The old holds put the
# whole weapon 0.68-0.82 m out, so it floated in front of the camera like a display model.
const HIP_POS := Vector3(0.245, -0.190, -0.45)
const HIP_ROT := Vector3(-0.02, 0.20, 0.02)

# Per-archetype hold: a pistol sits nearer the centre line, long guns are pushed out and
# down. Silhouette and screen size then differ by weapon, not just by length.
const HOLDS := {
	"pistol": [Vector3(0.195, -0.170, -0.36), Vector3(-0.01, 0.10, 0.02)],
	"smg": [Vector3(0.225, -0.180, -0.42), Vector3(-0.02, 0.16, 0.02)],
	"ar": [Vector3(0.245, -0.190, -0.45), Vector3(-0.02, 0.20, 0.02)],
	"arc": [Vector3(0.238, -0.186, -0.43), Vector3(-0.02, 0.18, 0.02)],
	"shotgun": [Vector3(0.255, -0.185, -0.47), Vector3(-0.02, 0.22, 0.03)],
	"lmg": [Vector3(0.258, -0.188, -0.48), Vector3(-0.02, 0.23, 0.03)],
	"dmr": [Vector3(0.250, -0.185, -0.47), Vector3(-0.02, 0.22, 0.03)],
	"sniper": [Vector3(0.265, -0.180, -0.52), Vector3(-0.02, 0.24, 0.03)],
}


func _ready() -> void:
	_reload_pose = ReloadAnim.rest_pose()
	_rebuild_fx()


func build(p_pawn: Pawn, p_stats: ComputedStats) -> void:
	pawn = p_pawn
	stats = p_stats
	for child in get_children():
		if child != _flash and child != _flash_light:
			child.queue_free()
	_build_gun()
	_rebuild_gun_state()
	_rebuild_fx()


func _rebuild_fx() -> void:
	if _flash != null:
		return
	_flash = MeshInstance3D.new()
	_flash.name = "Flash"
	var quad := QuadMesh.new()
	quad.size = Vector2(FLASH_SIZE, FLASH_SIZE)
	_flash.mesh = quad
	# The kit's radial additive sprite, not a flat quad: a solid square at this size reads
	# as a yellow card pasted on the barrel, and its hard edges are what made the flash
	# feel like it covered the view. Duplicated so adding billboarding cannot reach the
	# reticle dots that share the cached material.
	var fm := (Kit.holo_material(Color(1.0, 0.82, 0.45), 1.8, 2) as StandardMaterial3D).duplicate() as StandardMaterial3D
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_flash.material_override = fm
	_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_flash.visible = false
	_flash.top_level = false
	add_child(_flash)

	_flash_light = OmniLight3D.new()
	_flash_light.light_color = Color(1.0, 0.8, 0.45)
	_flash_light.light_energy = 0.0
	# A short pool of light on the surroundings, not a lamp that relights the room.
	_flash_light.omni_range = 3.5
	add_child(_flash_light)


func _build_gun() -> void:
	if stats == null:
		return
	var accent_color := Color(0.2, 0.9, 1.0)
	# Opaque black counts as "has an emissive" by alpha alone, and ballistic weapons ship
	# exactly that, which handed the model a black accent: reticles and every glow part
	# were then drawn in black. Require actual light before preferring the emissive.
	if stats.emissive.a > 0.0 and stats.emissive.r + stats.emissive.g + stats.emissive.b > 0.05:
		accent_color = stats.emissive
	elif pawn != null and pawn.class_def != null:
		accent_color = pawn.class_def.accent

	var model := GunModel.build(stats, accent_color)
	_gun = model
	# A first-person weapon hangs 0.4 m from the eye, so any light behind the player throws
	# a rifle-shaped shadow across the wall they are looking at. The head lamp made that
	# shadow obvious: the gun is lit by the world like everything else and its silhouette
	# landed right on the surface the lamp was lighting. The viewmodel is not a body in the
	# room, so it casts nothing; the third-person weapon still does.
	for child in _gun.find_children("*", "MeshInstance3D", true, false):
		(child as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_gun)

	# The viewmodel renders with the world FOV, so a life-size rifle 0.4 m from the eye
	# subtends far more than it would in a dedicated viewmodel pass. The correction is
	# deliberately partial (square root, not proportional): a sniper must still read
	# clearly longer than a pistol instead of every weapon filling the same screen box.
	# Sized up with the closer holds: a weapon held at arm's length has to look the part.
	_base_scale = clampf(0.522 / sqrt(maxf(0.3, model.overall_length)), 0.42, 0.80)
	var hold: Array = HOLDS.get(stats.archetype, [HIP_POS, HIP_ROT])
	_hip_pos = hold[0]
	_hip_rot = hold[1]
	model.scale = Vector3.ONE * _base_scale
	model.position = _hip_pos
	model.rotation = _hip_rot
	_sight = model.sight_height

	_build_rig()

	_muzzle = model.muzzle
	if _flash != null:
		_flash.reparent(_muzzle, false)
	if _flash_light != null:
		_flash_light.reparent(_muzzle, false)


## A three-point rig that exists only for the weapon. Directional lights with a cull
## mask of the weapon layer cannot touch the map, so the Foundry's lighting is
## untouched while the weapon gets a key from camera-left, a cool fill and a rim.
func _build_rig() -> void:
	if _rig != null:
		_rig.queue_free()
	_rig = Node3D.new()
	_rig.name = "ViewmodelRig"
	add_child(_rig)

	var key := DirectionalLight3D.new()
	key.name = "Key"
	key.light_color = Color(1.0, 0.95, 0.88)
	key.light_energy = 1.2
	key.light_cull_mask = GunModel.RENDER_LAYER & ~1
	# Near-zero specular: a flat top face must not turn into a white hotspot.
	key.light_specular = 0.15
	key.shadow_enabled = false
	key.rotation = Vector3(deg_to_rad(-38), deg_to_rad(-42), 0)
	_rig.add_child(key)

	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.light_color = Color(0.6, 0.75, 1.0)
	fill.light_energy = 0.55
	fill.light_cull_mask = GunModel.RENDER_LAYER & ~1
	fill.light_specular = 0.08
	fill.shadow_enabled = false
	fill.rotation = Vector3(deg_to_rad(-8), deg_to_rad(52), 0)
	_rig.add_child(fill)

	# Rim from behind the weapon separates the stock and receiver from the dark hall.
	var rim := DirectionalLight3D.new()
	rim.name = "Rim"
	rim.light_color = Color(0.45, 0.85, 1.0)
	rim.light_energy = 0.9
	rim.light_cull_mask = GunModel.RENDER_LAYER & ~1
	rim.light_specular = 0.08
	rim.shadow_enabled = false
	rim.rotation = Vector3(deg_to_rad(-16), deg_to_rad(158), 0)
	_rig.add_child(rim)


func trigger_fire() -> void:
	_kick = minf(_kick + 1.0, 2.2)
	_flash_t = 0.05
	# Aimed, the muzzle sits about 0.3 m from the eye and inside the sight picture, so the
	# flash flared over the exact pixels the player was aiming at. A shot down the optic
	# shows none of it: the map, the recoil and the report already say the gun fired.
	var aimed: bool = pawn != null and pawn.ads_frac() > 0.5
	if _flash != null:
		_flash.visible = not aimed
		# No size or spin jitter: the sprite is a radial gradient, so spinning it changes
		# nothing a player can see while it inflated the quad's bounding box by up to 41%,
		# and a random size swung the footprint 15% either way. The flash is fitted, full
		# stop: every weapon, every shot, the same share of the frame.
		_flash.scale = Vector3.ONE * _flash_scale_for_screen()
	if _flash_light != null:
		_flash_light.light_energy = 0.0 if aimed else 1.8


## Scale for the quad that covers FLASH_SCREEN of the frame height where the muzzle is,
## using the camera's live field of view so an aimed shot is fitted like a hip one.
func _flash_scale_for_screen() -> float:
	if _muzzle == null or not is_inside_tree():
		return 1.0
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam == null:
		return 1.0
	# Depth along the view axis, not the straight-line distance. The muzzle sits off to the
	# right and below the eye, so the 3D distance is longer than the distance down the
	# barrel and fitted every off-centre weapon a few percent too large.
	var depth := maxf(0.05, -cam.global_transform.basis.z.dot(_muzzle.global_position - cam.global_position))
	var frame := 2.0 * tan(deg_to_rad(cam.fov * 0.5)) * FLASH_SCREEN * depth
	return frame / maxf(0.001, FLASH_SIZE * _base_scale)


## `rounds` is how many rounds actually go in: the shotgun feeds one shell per round.
func trigger_reload(duration: float, rounds: int = 0) -> void:
	_reload_total = maxf(0.001, duration)
	_reload_t = _reload_total
	_reload_rounds = maxi(1, rounds)


func add_look(delta: Vector2) -> void:
	_sway_target += Vector2(-delta.x, -delta.y) * 0.0006
	_sway_target = _sway_target.limit_length(0.05)


func _process(delta: float) -> void:
	if _gun == null or pawn == null or stats == null:
		return

	var ads: float = pawn.ads_frac()
	var speed := Vector2(pawn.velocity.x, pawn.velocity.z).length()

	_bob += delta * speed * 1.5
	var bob_amt := 0.006 * (1.0 - ads * 0.8)
	var bob_off := Vector3(cos(_bob) * bob_amt, absf(sin(_bob)) * bob_amt * 0.8, 0)

	# Exponential factors stay inside (0, 1) at any frame time. A raw delta * rate clamps
	# to 1 on a hitch and extrapolates past the target above it, which snapped the sway
	# and the sprint dip in a single frame.
	_sprint_dip = lerpf(_sprint_dip, 1.0 if pawn.is_sprinting() else 0.0, 1.0 - exp(-delta * 6.0))
	_sway = _sway.lerp(_sway_target, 1.0 - exp(-delta * 10.0))
	_sway_target = _sway_target.lerp(Vector2.ZERO, 1.0 - exp(-delta * 6.0))

	_kick = maxf(0.0, _kick - delta * 7.0)
	_reload_t = maxf(0.0, _reload_t - delta)
	var reloading_now := _reload_t > 0.0

	# ADS puts the real sight line on screen centre, at the height the optic geometry
	# actually sits, so reticle and sight agree at every weapon scale. The aim distance
	# tracks the model scale (0.59/0.52 = 0.522/0.46), so the closer hip hold does not
	# also push a 35% larger receiver into the sight picture.
	#
	# The viewmodel is drawn under the world FOV, so a sight's zoom magnifies the gun
	# exactly as it magnifies the map. At 4x the sniper's butt plate - 0.29 m behind the
	# optic - stretched over half the frame height and ran off the bottom of the screen,
	# so the hold backs off in step with the magnification above the standard sight. Every
	# weapon that keeps that sight holds at ADS_DIST; the cap keeps the sniper 1.14 m out
	# rather than the 2 m a full zoom-for-zoom correction would ask for, past which a wall
	# could swallow the weapon. The sight line is on the camera axis at any distance, so
	# the reticle stays on centre.
	var ads_base: float = float(ADS_HOLDS.get(stats.archetype, ADS_DIST))
	var ads_dist: float = ads_base * clampf(stats.zoom / STANDARD_ZOOM, 1.0, 2.2)
	var ads_pos := Vector3(0.0, -_sight * _base_scale, -ads_dist)
	var pos := _hip_pos.lerp(ads_pos, ads)
	var rot := _hip_rot.lerp(Vector3(0, 0, 0), ads)

	pos += bob_off * (1.0 - ads * 0.7)
	pos += Vector3(_sway.x, _sway.y, 0) * (1.0 - ads * 0.5)
	pos.y -= _sprint_dip * 0.09
	# Recoil throws the weapon back toward the eye. At the hip that reads as punch, but
	# aimed it drove the stock into the sight picture for the whole burst, so the aim pose
	# takes a third of the shove and half the pitch.
	pos.z += _kick * 0.035 * (1.0 - ads * 0.7)
	rot.x -= _kick * 0.09 * (1.0 - ads * 0.5)
	rot.z += _sprint_dip * 0.25

	# Smooth a base pose of our own, never the node's transform. Lerping the node fed its
	# reload overlay back into the base every frame, so the gun settled at
	# target + overlay/k (about 3x the authored dip at 60 fps) and snapped back at the
	# end of a reload. The exponential factor is also hitch-proof: it never reaches 1.
	# 24/s rather than 18: the aim pose should arrive with the zoom, not trail it, so the
	# sight is steady on the target a beat sooner after the button goes down.
	var k := 1.0 - exp(-delta * 24.0)
	_base_pos = _base_pos.lerp(pos, k)
	_base_rot = _base_rot.lerp(rot, k)
	# The reload overlay goes on top of the smoothed pose, not through it: the choreography
	# is already smooth, and lerping it would turn the magazine's slap into mush. It is
	# exactly zero at both ends, so starting or finishing a reload cannot pop the pose.
	if reloading_now:
		var t := clampf(1.0 - _reload_t / maxf(0.001, _reload_total), 0.0, 1.0)
		ReloadAnim.sample(stats.archetype, t, _reload_rounds, _reload_pose)
	else:
		ReloadAnim.rest(_reload_pose)
	# Compose, never accumulate: the overlay is added to the smoothed base afresh each
	# frame, so it cannot leak into the sway/ADS pose.
	_gun.position = _base_pos + (_reload_pose["gun_pos"] as Vector3)
	_gun.rotation = _base_rot + (_reload_pose["gun_rot"] as Vector3)
	_apply_parts()
	# Nothing on the weapon is hidden as the aim blends. The stock, grip and magazine used
	# to be switched off past ads 0.55 on the reasoning that a shooter's eye moves past
	# them, but the ADS hold is 0.59 m out at 1x and 1.15 m at 4x: the butt plate is in
	# front of the camera either way, so the toggle did not remove something unseen, it
	# made the rear of the gun disappear mid-blend and the receiver float.

	if _flash_t > 0.0:
		_flash_t -= delta
		if _flash_t <= 0.0 and _flash != null:
			_flash.visible = false
	if _flash_light != null:
		_flash_light.light_energy = maxf(0.0, _flash_light.light_energy - delta * 30.0)


## Caches the rest pose of the parts a reload moves. Called once per weapon build.
func _rebuild_gun_state() -> void:
	_reload_t = 0.0
	_reload_total = 0.0
	_reload_rounds = 0
	_reload_pose = ReloadAnim.rest_pose()
	_base_pos = _hip_pos
	_base_rot = _hip_rot
	_mag_home = Vector3.ZERO
	_mag_glow_energy = 1.0
	if _gun == null:
		return
	if _gun.magazine != null:
		_mag_home = _gun.mag_home
	if _gun.mag_glow != null:
		_mag_glow_energy = _gun.mag_glow.emission_energy_multiplier
	_apply_parts()


## Applies the sampled reload pose to the gun's moving parts. Runs every frame, so the
## rest state is restored the moment a reload ends without a separate reset path.
func _apply_parts() -> void:
	if _gun == null:
		return
	var mag := _gun.magazine
	if mag != null:
		mag.position = _mag_home + (_reload_pose["mag_pos"] as Vector3)
		mag.rotation = _reload_pose["mag_rot"] as Vector3
		mag.scale = Vector3.ONE * float(_reload_pose["mag_scale"])
		mag.visible = bool(_reload_pose["mag_visible"])
	if _gun.mag_glow != null:
		_gun.mag_glow.emission_energy_multiplier = _mag_glow_energy * float(_reload_pose["glow"])
	var part_pos := _reload_pose["part_pos"] as Vector3
	var part_rot := _reload_pose["part_rot"] as Vector3
	if _gun.charging != null:
		_gun.charging.position = _gun.charging_home + part_pos
		_gun.charging.rotation = part_rot
	if _gun.bolt != null:
		_gun.bolt.position = _gun.bolt_home + part_pos
		_gun.bolt.rotation = part_rot
	if _gun.pump != null:
		_gun.pump.position = _gun.pump_home + part_pos
		_gun.pump.rotation = part_rot
	if _gun.shell != null:
		_gun.shell.position = _gun.shell_port + (_reload_pose["shell_pos"] as Vector3)
		_gun.shell.rotation = _reload_pose["shell_rot"] as Vector3
		_gun.shell.visible = bool(_reload_pose["shell_visible"])


## Capture hook: draw the room without the weapon in it. The pawn re-asserts the
## viewmodel's own `visible` every frame from the ability and first-person state, so a
## capture that toggled only the root was silently undone one frame later and every
## "with/without the weapon" frame pair it took was two copies of the same frame. The
## gun's node is not touched by that sync, so gating it here survives.
func set_visible_weapon(value: bool) -> void:
	visible = value
	if _gun != null:
		_gun.visible = value


## QA hook: where the optic's sight line sits relative to the camera's centre line.
## (0, 0) means the sight and the reticle agree; used by the live weapon capture so
## sight alignment is measured per weapon instead of assumed.
func ads_sight_error() -> Vector2:
	if _gun == null:
		return Vector2(999.0, 999.0)
	# Where the optic's actual sight line lands, not a re-derivation of the pose maths:
	# that way a misplaced optic cannot hide behind a matching constant.
	var sight := _gun.position + _gun.sight_local * _gun.scale.x
	return Vector2(sight.x, sight.y)
