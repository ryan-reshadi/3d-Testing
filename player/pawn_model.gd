class_name PawnModel
extends Node3D
## A modular primitive humanoid, posed in code. No skeleton, no imported meshes.
## Reads as the class at gameplay distance: armour bulk, visor colour, weapon silhouette.

var team_color: Color = Color(0.4, 0.6, 1.0)
var accent: Color = Color(0.2, 1.0, 1.0)
var bulk: float = 1.0

var _torso: MeshInstance3D
var _chest: MeshInstance3D
var _head: MeshInstance3D
var _visor: MeshInstance3D
var _visor_plate: MeshInstance3D
var _pack: MeshInstance3D
var _leg_l: Node3D
var _leg_r: Node3D
var _shin_l: Node3D
var _shin_r: Node3D
var _foot_l: Node3D
var _foot_r: Node3D
## Points on the torso, in torso space. A crouch folds that torso, so the plate on its
## chest, the pack on its back, the pads on its shoulders and the head above it all ride
## with the lean instead of being left where the standing body put them.
var _torso_base := Vector3.ZERO
var _chest_off := Vector3.ZERO
var _pack_off := Vector3.ZERO
var _head_off := Vector3.ZERO
var _visor_off := Vector3.ZERO
var _visor_plate_off := Vector3.ZERO
var _pad_off := Vector3.ZERO
## Arm chain per side: upper arm, forearm and a hand, all posed in model space onto the
## weapon's two grips.
var _upper_l: Node3D
var _upper_r: Node3D
var _fore_l: Node3D
var _fore_r: Node3D
var _hand_l: MeshInstance3D
var _hand_r: MeshInstance3D
var _gun: Node3D
var _shoulder_l: Node3D
var _shoulder_r: Node3D
var _tag: Label3D
var _tag_color: Color = Color.WHITE
var _tag_enabled: bool = false
var _hp_bar: Node3D
var _hp_bg: MeshInstance3D
var _hp_fill: MeshInstance3D
var _hp_bg_mat: StandardMaterial3D
var _hp_fill_mat: StandardMaterial3D
var _glow_mat: StandardMaterial3D
var _glow_bars: Array[MeshInstance3D] = []
## Per bar: which axis it runs along and how long its edge is, so its cross-section can
## be re-cut for distance without ever moving it off the body.
var _bar_axis: Array[int] = []
var _bar_len: Array[float] = []
var _bar_thick: float = -1.0
var _tracked: bool = false
var _glow_t: float = 0.0

var _walk_cycle: float = 0.0
## Lead of each thigh in the walk cycle, in radians, before the crouch fold is added.
var _step_l: float = 0.0
var _step_r: float = 0.0
var _crouch: float = 0.0
var _aim_pitch: float = 0.0
var _dead: bool = false
var _dead_t: float = 0.0
var display_name: String = ""
var is_visible_enemy: bool = true

## Hip pivot: the top of the leg chain. Standing, the thigh, the shin and the boot sum to
## exactly this, so the body stands on the floor; folding them is what lowers a crouch.
const HIP := 0.9
const THIGH_LEN := 0.44
const SHIN_LEN := 0.375
const HIP_X := 0.13
const BOOT_H := 0.085
## Where the ankle sits with both bones straight down. The boot's sole is the floor.
const ANKLE_Y := HIP - THIGH_LEN - SHIN_LEN
## Where the hips ride in a full crouch, and how far back: a squat, knees out in front and
## the weight over the heels.
const CROUCH_HIP := 0.62
const CROUCH_HIP_Z := 0.05
## Where the torso's centre rides in a full crouch, and how far it folds over the hips. One
## target poses the whole folded body: the head, plate, pack and pads are rigid points on
## this torso, so the crouch reads as a body that folded, not one that shrank where it stood.
const CROUCH_TORSO := Vector3(0.0, 0.6, 0.02)
const CROUCH_LEAN := -0.55
## How far the weapon comes forward of the chest plate once the torso leans over it.
const CROUCH_GUN_GAP := 0.05
## The name tag hangs this far above the head, so it descends with the body.
const TAG_ABOVE_HEAD := 0.49
## Arm reach. The chain starts at the shoulder pad's centre and has to cover both grips
## on the widest class (0.33 m pads, 0.28 m of weapon in front of the chest): 0.70 m puts
## the right hand on the weapon's origin (GunModel's origin is the grip) and lets the left
## arm cross to the handguard on a Vanguard.
const UPPER_ARM := 0.35
const FOREARM := 0.35
## Arm pivot height while standing, and the pad centre below it: the sleeve starts inside
## the pad, so there is no seam and no gap for it to drift through.
const SHOULDER_Y := 1.34
const SHOULDER_X := 0.33
const PAD_DROP := 0.08
## Where the weapon is held, in model space: in front of the chest plate and close enough
## to the centre line that the left arm can reach the handguard.
const GUN_HOLD := Vector3(0.08, 1.24, -0.27)
## The left hand's grip in weapon-local space: on the handguard, far enough forward of the
## magwell that the support hand does not sit on the magazine. The gun node is scaled 0.8,
## so the transform shortens this to a 0.18 m reach down the handguard.
const FOREGRIP_LOCAL := Vector3(0.0, -0.05, -0.23)
## How far back along the pistol grip the firing hand wraps, in weapon-local space.
const GRIP_BACK := 0.02

## The teammate health bar is drawn screen-constant, like the name tag above it.
const HP_BAR_WIDTH := 0.9
const HP_BAR_HEIGHT := 0.058
const HP_BAR_PIXELS := 96.0

## A tracked enemy wears a cage of glowing bars along the edges of its own volumes: a
## hollow outline, drawn with depth testing off, so a contact the recon kit has painted
## is outlined through walls while the body inside the outline stays the body.
const REVEAL_BAR := 0.012
## Four bars along each axis, per body volume.
const REVEAL_BARS_PER_VOLUME := 12
## How hard the cage breathes while a track is live, and how fast.
const REVEAL_GLOW_MIN := 1.2
const REVEAL_GLOW_SWING := 0.4
const REVEAL_GLOW_RATE := 7.0
const REVEAL_ALPHA := 0.85
## A rim has to be a couple of pixels wide at any range, so its bars thicken in screen
## space as the target gets further away. The cap is the margin the rim is allowed to
## stand proud of the body surface: the cage itself never grows off the silhouette.
const REVEAL_BAR_PIXELS := 1.4
const REVEAL_BAR_MAX := 0.06


func build(class_def: ClassDef, p_team_color: Color, loadout: Loadout, p_name: String) -> void:
	team_color = p_team_color
	display_name = p_name
	if class_def != null:
		accent = class_def.accent
		bulk = clampf(class_def.armor / 110.0, 0.85, 1.3)

	var suit := Kit.solid_material(team_color.darkened(0.45))
	var trim := Kit.solid_material(accent, 2.2)

	# Worn volumes are rounded rather than extruded: soft armour reads as armour, and
	# the class is still width-first (bulk) before colour.
	_torso = Kit.make_rounded_box(Vector3(0.5 * bulk, 0.62, 0.28 * bulk), suit, 0.06 * bulk, 4)
	_torso.position = Vector3(0, 1.22, 0)
	_torso_base = _torso.position
	add_child(_torso)

	var chest := Kit.make_rounded_box(Vector3(0.34 * bulk, 0.2, 0.06), Kit.solid_material(team_color, 0.6), 0.022, 4)
	chest.position = Vector3(0, 1.36, -0.16 * bulk)
	add_child(chest)
	_chest = chest

	_head = Kit.make_rounded_box(Vector3(0.22, 0.24, 0.22), suit, 0.075, 5)
	_head.position = Vector3(0, 1.66, 0)
	add_child(_head)

	# Two-layer visor: an emissive plate and a translucent cover over it. The glass is the
	# node called _visor, so the team flash and the death hide keep working on it.
	_visor_plate = Kit.make_box(Vector3(0.17, 0.055, 0.02), trim)
	_visor_plate.position = Vector3(0, 1.67, -0.105)
	add_child(_visor_plate)
	_visor = Kit.make_rounded_box(Vector3(0.185, 0.075, 0.026),
		Kit.glass_material(accent.lightened(0.2), 0.62, 1.1), 0.028, 4)
	_visor.position = Vector3(0, 1.67, -0.121)
	add_child(_visor)

	# Scaled pack: bulk on the back keeps the silhouette read from behind.
	_pack = Kit.make_rounded_box(Vector3(0.3 * bulk, 0.34, 0.14), Kit.solid_material(team_color.darkened(0.6)), 0.055, 4)
	_pack.position = Vector3(0, 1.28, 0.19 * bulk)
	add_child(_pack)

	_build_reveal_glow()

	# Shoulders scale with armour: Vanguards visibly wider than Sentinels.
	_shoulder_l = _limb(Vector3(0.16 * bulk, 0.16 * bulk, 0.2), suit, Vector3(-SHOULDER_X * bulk, SHOULDER_Y + PAD_DROP, 0), 0.07 * bulk)
	_shoulder_r = _limb(Vector3(0.16 * bulk, 0.16 * bulk, 0.2), suit, Vector3(SHOULDER_X * bulk, SHOULDER_Y + PAD_DROP, 0), 0.07 * bulk)

	# The sleeves are a two-bone chain hanging off the pads, not one limb pinned to the
	# chest: the top of the chain is inside shoulder geometry, and _pose_arms() puts the
	# far end on a grip, so the arm can never separate from the body.
	var hand_mat := Kit.solid_material(team_color.darkened(0.55))
	_upper_l = _segment(0.055, UPPER_ARM, suit)
	_fore_l = _segment(0.05, FOREARM, suit)
	_hand_l = Kit.make_rounded_box(Vector3(0.085, 0.1, 0.085), hand_mat, 0.024, 3)
	add_child(_hand_l)
	_upper_r = _segment(0.055, UPPER_ARM, suit)
	_fore_r = _segment(0.05, FOREARM, suit)
	_hand_r = Kit.make_rounded_box(Vector3(0.085, 0.1, 0.085), hand_mat, 0.024, 3)
	add_child(_hand_r)

	# The legs are chains too: hip, knee, ankle and a boot, so a crouch folds them under a
	# planted foot instead of scissoring two rigid capsules out from under the body.
	var boot_mat := Kit.solid_material(team_color.darkened(0.62))
	_leg_l = _leg_chain(-HIP_X, suit, boot_mat)
	_leg_r = _leg_chain(HIP_X, suit, boot_mat)

	# Same builder the first-person viewmodel uses, so a bot's silhouette matches the
	# weapon it actually shoots: a Sentinel carries a long scoped rifle, a Vanguard an LMG.
	var gun_stats: ComputedStats = loadout.computed() if loadout != null else null
	var gun_model := GunModel.build(gun_stats, accent)
	gun_model.scale = Vector3.ONE * 0.8
	_gun = gun_model
	_gun.position = GUN_HOLD
	add_child(_gun)

	_tag_color = team_color.lightened(0.25)
	_tag = Label3D.new()
	_tag.text = display_name
	_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	# Depth-tested: a name behind a crate stays behind it instead of floating over the map.
	_tag.no_depth_test = false
	_tag.fixed_size = true
	_tag.pixel_size = 0.0012
	_tag.font_size = 28
	_tag.modulate = _tag_color
	_tag.outline_size = 6
	_tag.outline_modulate = Color(0, 0, 0, 0.7)
	_tag.position = Vector3(0, 2.15, 0)
	add_child(_tag)
	_tag.visible = false
	# Taken after everything is placed, so a fold of the torso carries each of them with it.
	_chest_off = _chest.position - _torso.position
	_pack_off = _pack.position - _torso.position
	_head_off = _head.position - _torso.position
	_visor_off = _visor.position - _head.position
	_visor_plate_off = _visor_plate.position - _head.position
	_pad_off = _shoulder_r.position - _torso.position
	_build_health_bar()


func _limb(size: Vector3, mat: Material, pivot: Vector3, radius: float = -1.0) -> Node3D:
	var root := Node3D.new()
	root.position = pivot
	add_child(root)
	var mesh: MeshInstance3D
	if radius >= 0.0:
		mesh = Kit.make_rounded_box(size, mat, radius, 4)
	else:
		mesh = Kit.make_box(size, mat)
	mesh.position = Vector3(0, -size.y * 0.5, 0)
	root.add_child(mesh)
	return root


## Limbs are capsules now: a sleeve has no corners at gameplay distance.
func _limb_capsule(radius: float, length: float, mat: Material, pivot: Vector3) -> Node3D:
	var root := Node3D.new()
	root.position = pivot
	add_child(root)
	var mesh := Kit.make_capsule(radius, length, mat, 10)
	mesh.position = Vector3(0, -length * 0.5, 0)
	root.add_child(mesh)
	return root


## A leg from the hip down: the thigh hangs off the hip pivot, the shin off the knee and the
## boot off the ankle, so the chain can fold twice and still keep the sole on the floor.
func _leg_chain(x: float, suit: Material, boot_mat: Material) -> Node3D:
	var thigh := _limb_capsule(0.088, THIGH_LEN, suit, Vector3(x, HIP, 0))
	var shin := Node3D.new()
	shin.position = Vector3(0, -THIGH_LEN, 0)
	thigh.add_child(shin)
	var shin_mesh := Kit.make_capsule(0.072, SHIN_LEN, suit, 10)
	shin_mesh.position = Vector3(0, -SHIN_LEN * 0.5, 0)
	shin.add_child(shin_mesh)
	var foot := Node3D.new()
	foot.position = Vector3(0, -SHIN_LEN, 0)
	shin.add_child(foot)
	# The boot hangs off the ankle with its toe forward, so the sole is what touches the ground.
	var boot := Kit.make_rounded_box(Vector3(0.19, BOOT_H, 0.28), boot_mat, 0.04, 4)
	boot.position = Vector3(0, -BOOT_H * 0.5, -0.05)
	foot.add_child(boot)
	# The rest of the chain is kept here: the hip node is the only handle the pose needs.
	if x < 0.0:
		_shin_l = shin
		_foot_l = foot
	else:
		_shin_r = shin
		_foot_r = foot
	return thigh


## One arm segment: a capsule centred on its own node, so a segment is placed by its two
## endpoints and needs no pivot offset.
func _segment(radius: float, length: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	add_child(root)
	root.add_child(Kit.make_capsule(radius, length, mat, 10))
	return root


## Basis whose local Y runs along `dir`, used to lay a capsule between two points. The
## reference axis only picks the roll, which a round capsule does not show.
static func _limb_basis(dir: Vector3) -> Basis:
	var y := dir.normalized()
	var ref := Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := ref.cross(y).normalized()
	return Basis(x, y, x.cross(y).normalized())


## Analytic two-bone IK: the upper arm leaves `shoulder` and the hand lands on `target`,
## with the elbow bent out toward `pole`. A target past full reach leaves the arm straight
## and pointing at it, which still keeps the chain together.
func _pose_arm(shoulder: Vector3, upper: Node3D, fore: Node3D, hand: MeshInstance3D, target: Vector3, pole: Vector3) -> void:
	var to := target - shoulder
	var dist := to.length()
	if dist < 0.02:
		return
	var dir := to / dist
	var upper_dir := dir
	var reach := UPPER_ARM + FOREARM
	if dist < reach - 0.001:
		var cos_a := clampf((UPPER_ARM * UPPER_ARM + dist * dist - FOREARM * FOREARM) / (2.0 * UPPER_ARM * dist), -1.0, 1.0)
		var axis := dir.cross(pole)
		if axis.length() > 0.001:
			upper_dir = dir.rotated(axis.normalized(), acos(cos_a))
	var elbow := shoulder + upper_dir * UPPER_ARM
	var fore_dir := target - elbow
	fore_dir = fore_dir.normalized() if fore_dir.length() > 0.001 else upper_dir
	upper.position = shoulder + upper_dir * (UPPER_ARM * 0.5)
	upper.basis = _limb_basis(upper_dir)
	fore.position = elbow + fore_dir * (FOREARM * 0.5)
	fore.basis = _limb_basis(fore_dir)
	hand.position = elbow + fore_dir * FOREARM
	hand.basis = _limb_basis(fore_dir)


## Poses both arms onto the weapon each frame, so the hands stay on the grips while the
## weapon pitches and the body crouches.
func _pose_arms() -> void:
	if _gun == null or _upper_l == null:
		return
	var pad_l := _shoulder_l.position + Vector3(0, -PAD_DROP, 0)
	var pad_r := _shoulder_r.position + Vector3(0, -PAD_DROP, 0)
	# The firing hand takes the weapon's own grip, not the weapon's origin, and sits at the
	# back of it the way a firing hand does: the grip is behind the origin, so the hand lands
	# on the handle instead of over the magazine.
	var grip_r: Vector3 = Vector3(0, 0, GRIP_BACK)
	if _gun.grip != null:
		grip_r += _gun.grip.position
	# Elbows hang down and slightly out, the way a rifle is carried: bending them out
	# level with the shoulders folds the arms across the chest instead.
	_pose_arm(pad_l, _upper_l, _fore_l, _hand_l, _gun.transform * FOREGRIP_LOCAL, Vector3(-0.45, -1.0, 0.5))
	_pose_arm(pad_r, _upper_r, _fore_r, _hand_r, _gun.transform * grip_r, Vector3(0.45, -1.0, 0.5))


## Swaps the third-person silhouette when the pawn changes weapons, so what other
## players see always matches what is actually being fired.
func set_weapon(stats: ComputedStats) -> void:
	if _gun != null:
		_gun.queue_free()
	var gun_model := GunModel.build(stats, accent)
	gun_model.scale = Vector3.ONE * 0.8
	gun_model.position = GUN_HOLD
	_gun = gun_model
	add_child(_gun)


## Hides the carried weapon (and the hands on it) while an ability keeps the gun away,
## such as Precise Deflection. The rest of the silhouette stays: a Sentinel is still a
## body standing behind their pane, not an invisible man.
func set_gun_visible(value: bool) -> void:
	if _gun != null:
		_gun.visible = value
	if _hand_l != null:
		_hand_l.visible = value
	if _hand_r != null:
		_hand_r.visible = value


func set_name_tag_visible(value: bool) -> void:
	_tag_enabled = value
	if _tag != null:
		_tag.visible = value
	if not value and _hp_bar != null:
		_hp_bar.visible = false


## Teammates carry their health over their head. The backing and fill are quads whose
## frame is rebuilt against the camera each frame, so the bar stays level and square
## to the screen even though the body underneath it turns.
func _build_health_bar() -> void:
	_hp_bar = Node3D.new()
	_hp_bar.name = "HealthBar"
	_hp_bar.visible = false
	add_child(_hp_bar)

	_hp_bg_mat = _bar_material(Color(0.02, 0.03, 0.05, 0.8), 0)
	_hp_bg = _bar_mesh(_hp_bg_mat, Vector2(HP_BAR_WIDTH + 0.028, HP_BAR_HEIGHT * 1.7))
	_hp_bg.position = Vector3(0, 0, -0.002)
	_hp_bar.add_child(_hp_bg)

	_hp_fill_mat = _bar_material(Color(0.35, 0.8, 0.65, 0.95), 1)
	_hp_fill = _bar_mesh(_hp_fill_mat, Vector2(HP_BAR_WIDTH, HP_BAR_HEIGHT))
	_hp_bar.add_child(_hp_fill)


func _bar_material(color: Color, priority: int) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Depth-tested like the tag: a teammate behind a wall keeps their bar behind it.
	mat.no_depth_test = false
	mat.albedo_color = color
	mat.render_priority = priority
	return mat


func _bar_mesh(mat: StandardMaterial3D, quad: Vector2) -> MeshInstance3D:
	var mesh := QuadMesh.new()
	mesh.size = quad
	mesh.material = mat
	var node := MeshInstance3D.new()
	node.mesh = mesh
	return node


func _update_health_bar(alpha: float, point: Vector3, dist: float) -> void:
	if _hp_bar == null:
		return
	var body := get_parent() as Pawn
	var local := Game.local_pawn
	# Only the local player's own squad, and never over their own head.
	if body == null or body.health == null or not body.is_alive or local == null \
			or body == local or body.team != local.team or alpha <= 0.02:
		_hp_bar.visible = false
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		_hp_bar.visible = false
		return
	var frac := clampf(body.health.hp / maxf(1.0, body.health.max_hp), 0.0, 1.0)
	# Shrinks toward its left edge instead of from the middle.
	_hp_fill.scale = Vector3(frac, 1.0, 1.0)
	_hp_fill.position = Vector3(-HP_BAR_WIDTH * (1.0 - frac) * 0.5, 0.0, 0.001)
	var col := Color(0.35, 0.8, 0.65)
	if frac < 0.3:
		col = UIStyle.WARN
	elif frac < 0.6:
		col = UIStyle.ACCENT_WARM
	_hp_fill_mat.albedo_color = Color(col.r, col.g, col.b, 0.95 * alpha)
	_hp_bg_mat.albedo_color = Color(0.02, 0.03, 0.05, 0.8 * alpha)
	# 96 px wide at any distance, so a teammate across the yard is still readable.
	var vp_h := maxf(64.0, get_viewport().get_visible_rect().size.y)
	var world_per_px := 2.0 * dist * tan(deg_to_rad(cam.fov) * 0.5) / vp_h
	var s := world_per_px * HP_BAR_PIXELS / HP_BAR_WIDTH
	var basis := cam.global_transform.basis.scaled(Vector3.ONE * s)
	# Clear of the name tag's 28 px text, which is centred on `point`.
	_hp_bar.global_transform = Transform3D(basis, point - cam.global_transform.basis.y * (world_per_px * 22.0))
	_hp_bar.visible = true


## What the bar is actually showing, for the harness: visible, fill fraction and colour.
func teammate_bar_visible() -> bool:
	return _hp_bar != null and _hp_bar.visible


func teammate_bar_fraction() -> float:
	return _hp_fill.scale.x if _hp_fill != null else 0.0


func teammate_bar_color() -> Color:
	return _hp_fill_mat.albedo_color if _hp_fill_mat != null else Color.BLACK


## Nameplates are decluttered per frame: gone under 2.5 m, faded in by 18 m and out by
## 34 m, and never drawn over the reticle the way it is the only pointer in play.
func _update_tag() -> void:
	if _tag == null or not _tag_enabled:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		_tag.visible = false
		return
	var point := _tag.global_position
	var dist := cam.global_position.distance_to(point)
	var alpha := clampf(inverse_lerp(34.0, 18.0, dist), 0.0, 1.0)
	if Game.ui_blocks_gameplay:
		alpha = 0.0
	if dist < 2.5:
		alpha = 0.0
	if not cam.is_position_behind(point):
		var screen := cam.unproject_position(point)
		var centre := get_viewport().get_visible_rect().size * 0.5
		if screen.distance_to(centre) < 70.0:
			alpha = 0.0
	_tag.visible = alpha > 0.02
	_tag.modulate = Color(_tag_color.r, _tag_color.g, _tag_color.b, alpha)
	_update_health_bar(alpha, point, dist)


func set_aim_pitch(pitch: float) -> void:
	_aim_pitch = clampf(pitch, -1.1, 1.1)


func set_crouch(frac: float) -> void:
	_crouch = clampf(frac, 0.0, 1.0)


## The stance above the hips. Standing, this is the model as built; crouched, the torso folds
## over the hips and every part above the waist is a rigid point on that torso, so the chest
## plate, pack, pads and visor travel with the lean. The head alone stays upright, so a
## crouched pawn still looks where it aims.
func _pose_stance() -> void:
	var lean := CROUCH_LEAN * _crouch
	var torso := _torso_base.lerp(CROUCH_TORSO, _crouch)
	_torso.position = torso
	_torso.rotation.x = lean
	_chest.position = torso + _chest_off.rotated(Vector3.RIGHT, lean)
	_chest.rotation.x = lean
	_pack.position = torso + _pack_off.rotated(Vector3.RIGHT, lean)
	_pack.rotation.x = lean
	_head.position = torso + _head_off.rotated(Vector3.RIGHT, lean)
	_visor.position = _head.position + _visor_off
	_visor_plate.position = _head.position + _visor_plate_off
	_shoulder_l.position = torso + Vector3(-_pad_off.x, _pad_off.y, _pad_off.z).rotated(Vector3.RIGHT, lean)
	_shoulder_r.position = torso + _pad_off.rotated(Vector3.RIGHT, lean)
	# The weapon rides at chest height, clear of the chest plate as that leans forward.
	if _gun != null:
		_gun.position = Vector3(GUN_HOLD.x, torso.y + GUN_HOLD.y - _torso_base.y, GUN_HOLD.z - CROUCH_GUN_GAP * _crouch)
	_tag.position.y = _head.position.y + TAG_ABOVE_HEAD


## Both legs, solved from the hip to an ankle planted on the floor, with the walk stride
## riding on top of the fold: a deeper crouch shortens the leg instead of pushing the boot
## through the floor, and the boot is levelled once the leg folds so the sole stays flat.
func _pose_legs(hip: float, hip_z: float) -> void:
	var fold := leg_fold(hip, hip_z)
	for side in 2:
		var leg: Node3D = _leg_l if side == 0 else _leg_r
		var shin: Node3D = _shin_l if side == 0 else _shin_r
		var foot: Node3D = _foot_l if side == 0 else _foot_r
		var step: float = _step_l if side == 0 else _step_r
		leg.position = Vector3(-HIP_X if side == 0 else HIP_X, hip, hip_z)
		# The solve is for a body standing still; a stride leads the thigh further, damped
		# once the leg is folded so a crouch-walk is a shuffle instead of a march.
		leg.rotation.x = lerpf(step, fold.x + step * 0.35, _crouch)
		shin.rotation.x = -fold.y * _crouch
		# Standing, the boot swings with the shin; folded, it is levelled onto the floor.
		foot.rotation.x = -(leg.rotation.x + shin.rotation.x) * _crouch


## Two-bone fold from a hip at `hip` height, riding `hip_z` metres back, to an ankle at
## ANKLE_Y under the body. Returns the thigh's angle from straight down and the knee's bend,
## both positive the way the model turns, so the knee leads forward.
static func leg_fold(hip: float, hip_z: float) -> Vector2:
	var dy := maxf(0.001, hip - ANKLE_Y)
	var dz := -hip_z
	var d := clampf(sqrt(dy * dy + dz * dz), absf(THIGH_LEN - SHIN_LEN) + 0.001, THIGH_LEN + SHIN_LEN - 0.001)
	var hip_off := acos(clampf((THIGH_LEN * THIGH_LEN + d * d - SHIN_LEN * SHIN_LEN) / (2.0 * THIGH_LEN * d), -1.0, 1.0))
	var knee := PI - acos(clampf((THIGH_LEN * THIGH_LEN + SHIN_LEN * SHIN_LEN - d * d) / (2.0 * THIGH_LEN * SHIN_LEN), -1.0, 1.0))
	# The line from the hip to the ankle, then the knee swings forward off it.
	return Vector2(atan2(-dz, dy) + hip_off, knee)


func set_dead() -> void:
	if _dead:
		return
	_dead = true
	_dead_t = 0.0
	if _visor != null:
		_visor.visible = false
	if _visor_plate != null:
		_visor_plate.visible = false
	if _tag != null:
		_tag.visible = false
	if _hp_bar != null:
		_hp_bar.visible = false
	_set_glow(false)


func is_dead() -> bool:
	return _dead


func _process(delta: float) -> void:
	if _dead:
		_dead_t = minf(1.0, _dead_t + delta * 3.0)
		rotation.x = -lerpf(0.0, PI * 0.48, ease(_dead_t, 0.4))
		position.y = -lerpf(0.0, 0.55, _dead_t)
		return

	var speed := 0.0
	var on_floor := true
	var parent_pawn := get_parent()
	if parent_pawn != null and parent_pawn is CharacterBody3D:
		var body := parent_pawn as CharacterBody3D
		speed = Vector2(body.velocity.x, body.velocity.z).length()
		on_floor = body.is_on_floor()

	_walk_cycle += delta * clampf(speed, 0.0, 12.0) * 1.5
	var swing := sin(_walk_cycle) * clampf(speed / 7.0, 0.0, 1.0) * 0.7
	# A stride is a lead on each thigh: the legs themselves are solved as one chain below.
	if on_floor and speed > 0.4:
		_step_l = swing
		_step_r = -swing
	else:
		_step_l = lerpf(_step_l, 0.0, delta * 8.0)
		_step_r = lerpf(_step_r, 0.0, delta * 8.0)

	# The walk cycle does not swing the arms: both hands are on the weapon, so the hold
	# moves with the gun. Swinging a sleeve on its own is what walked the hand off it.
	_head.rotation.x = _aim_pitch * 0.6

	if _gun != null:
		_gun.rotation.x = _aim_pitch * 0.85

	# Stance: a crouch is a fold, not a body that shrank where it stood. The hips drop into
	# a squat, the legs fold onto boots that stay planted, and the torso leans over them.
	var hip := lerpf(HIP, CROUCH_HIP, _crouch)
	var hip_z := lerpf(0.0, CROUCH_HIP_Z, _crouch)
	_pose_stance()
	_pose_legs(hip, hip_z)
	_pose_arms()
	_update_tag()
	_update_reveal_glow(delta)


## The rim: thin bars along the edges of the body volumes, in flat additive ink with
## depth testing off, so a tracked contact is outlined through walls while the body
## inside the outline stays the body. The bars hang off the torso and head, so they take
## the crouch without a second pose path.
func _build_reveal_glow() -> void:
	_glow_mat = StandardMaterial3D.new()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# The whole point of a reveal: a tracked body stays legible behind a wall.
	_glow_mat.no_depth_test = true
	_glow_mat.render_priority = 3
	_glow_mat.albedo_color = _glow_tint()
	_cage(_torso, Vector3(0.5 * bulk, 0.62, 0.28 * bulk))
	_cage(_head, Vector3(0.22, 0.24, 0.22))
	_set_glow(false)


## Twelve bars along the edges of one box volume. Each bar runs the full length of its
## edge, so the cage is hollow: nothing is drawn across a face.
func _cage(volume: Node3D, size: Vector3) -> void:
	var half := size * 0.5
	for axis in 3:
		for sa in [-1.0, 1.0]:
			for sb in [-1.0, 1.0]:
				var bar_size := Vector3.ONE * REVEAL_BAR
				var at := Vector3.ZERO
				match axis:
					0:
						bar_size.x = size.x + REVEAL_BAR
						at = Vector3(0.0, sa * half.y, sb * half.z)
					1:
						bar_size.y = size.y + REVEAL_BAR
						at = Vector3(sa * half.x, 0.0, sb * half.z)
					_:
						bar_size.z = size.z + REVEAL_BAR
						at = Vector3(sa * half.x, sb * half.y, 0.0)
				var bar := Kit.make_box(bar_size, _glow_mat)
				bar.position = at
				volume.add_child(bar)
				_glow_bars.append(bar)
				_bar_axis.append(axis)
				_bar_len.append(size[axis])


## Additive ink at the current breathe of the track.
func _glow_tint() -> Color:
	var k := REVEAL_GLOW_MIN + REVEAL_GLOW_SWING * (0.5 + 0.5 * sin(_glow_t * REVEAL_GLOW_RATE))
	return Color(UIStyle.WARN.r * k, UIStyle.WARN.g * k, UIStyle.WARN.b * k, REVEAL_ALPHA)


## Whether `body` should wear the tracking outline for `viewer`: a living enemy that the
## viewer's squad has revealed or marked. A teammate never glows, and neither does an
## enemy nobody has painted.
static func is_tracked_by(body: Pawn, viewer: Pawn) -> bool:
	if body == null or viewer == null or not is_instance_valid(body) or not is_instance_valid(viewer):
		return false
	if body == viewer or body.team == viewer.team or not body.is_alive:
		return false
	return body.is_revealed_to(viewer.team) or body.is_marked()


func _update_reveal_glow(delta: float) -> void:
	if _glow_bars.is_empty():
		return
	var body := get_parent() as Pawn
	var on := is_tracked_by(body, Game.local_pawn)
	if on != _tracked:
		_set_glow(on)
	if not on:
		return
	# Breathe: a steady cage reads as part of the body, a pulsing one reads as a track.
	_glow_t += delta
	_glow_mat.albedo_color = _glow_tint()
	# A rim is a few centimetres of bar: thicken the bars for distance instead of growing
	# the cage, so the band keeps tracing the body however far the contact stands.
	var cam := get_viewport().get_camera_3d()
	if cam == null or body == null:
		return
	var vp_h := maxf(64.0, get_viewport().get_visible_rect().size.y)
	var away := maxf(0.5, cam.global_position.distance_to(body.get_head_position()))
	var px_per_m := vp_h / (2.0 * away * tan(deg_to_rad(cam.fov) * 0.5))
	_set_rim_thickness(rim_thickness(px_per_m))


## Bar cross-section that keeps the rim about REVEAL_BAR_PIXELS wide without letting it
## stand further off the body than REVEAL_BAR_MAX.
static func rim_thickness(px_per_meter: float) -> float:
	return clampf(REVEAL_BAR_PIXELS / maxf(0.0001, px_per_meter), REVEAL_BAR, REVEAL_BAR_MAX)


## Re-cuts every bar's cross-section. The bar stays on its body edge: only the two axes
## across the edge change, and the axis along it grows by the same amount so corners meet.
func _set_rim_thickness(thick: float) -> void:
	if absf(thick - _bar_thick) < 0.002:
		return
	_bar_thick = thick
	for i in _glow_bars.size():
		var mesh := _glow_bars[i].mesh as BoxMesh
		if mesh == null:
			continue
		var sz := Vector3.ONE * thick
		match _bar_axis[i]:
			0: sz.x = _bar_len[i] + thick
			1: sz.y = _bar_len[i] + thick
			_: sz.z = _bar_len[i] + thick
		mesh.size = sz


func _set_glow(on: bool) -> void:
	_tracked = on
	for bar in _glow_bars:
		bar.visible = on


## What the cage is doing, for the harness.
func reveal_glow_visible() -> bool:
	return not _glow_bars.is_empty() and _glow_bars[0].visible


func reveal_glow_through_walls() -> bool:
	return _glow_mat != null and _glow_mat.no_depth_test


func reveal_glow_bar_count() -> int:
	return _glow_bars.size()


func flash_team_color() -> void:
	if _visor == null:
		return
	var tw := create_tween()
	tw.tween_property(_visor, "scale", Vector3(1.8, 1.8, 1.8), 0.08)
	tw.tween_property(_visor, "scale", Vector3.ONE, 0.12)
