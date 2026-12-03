class_name PawnModel
extends Node3D
## A modular primitive humanoid, posed in code. No skeleton, no imported meshes.
## Reads as the class at gameplay distance: armour bulk, visor colour, weapon silhouette.

var team_color: Color = Color(0.4, 0.6, 1.0)
var accent: Color = Color(0.2, 1.0, 1.0)
var bulk: float = 1.0

var _torso: MeshInstance3D
var _head: MeshInstance3D
var _visor: MeshInstance3D
var _visor_plate: MeshInstance3D
var _pack: MeshInstance3D
var _leg_l: Node3D
var _leg_r: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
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

var _walk_cycle: float = 0.0
var _crouch: float = 0.0
var _aim_pitch: float = 0.0
var _dead: bool = false
var _dead_t: float = 0.0
var display_name: String = ""
var is_visible_enemy: bool = true

const HIP := 0.95

## The teammate health bar is drawn screen-constant, like the name tag above it.
const HP_BAR_WIDTH := 0.9
const HP_BAR_HEIGHT := 0.058
const HP_BAR_PIXELS := 96.0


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
	add_child(_torso)

	var chest := Kit.make_rounded_box(Vector3(0.34 * bulk, 0.2, 0.06), Kit.solid_material(team_color, 0.6), 0.022, 4)
	chest.position = Vector3(0, 1.36, -0.16 * bulk)
	add_child(chest)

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

	# Shoulders scale with armour: Vanguards visibly wider than Sentinels.
	_shoulder_l = _limb(Vector3(0.16 * bulk, 0.16 * bulk, 0.2), suit, Vector3(-0.33 * bulk, 1.42, 0), 0.07 * bulk)
	_shoulder_r = _limb(Vector3(0.16 * bulk, 0.16 * bulk, 0.2), suit, Vector3(0.33 * bulk, 1.42, 0), 0.07 * bulk)

	_arm_l = _limb_capsule(0.055, 0.46, suit, Vector3(-0.3 * bulk, 1.2, 0))
	_arm_l.position = Vector3(-0.3 * bulk, 1.2, 0)
	_arm_r = _limb_capsule(0.055, 0.46, suit, Vector3(0.3 * bulk, 1.2, 0))

	_leg_l = _limb_capsule(0.075, 0.55, suit, Vector3(-0.13, 0.9, 0))
	_leg_r = _limb_capsule(0.075, 0.55, suit, Vector3(0.13, 0.9, 0))

	# Same builder the first-person viewmodel uses, so a bot's silhouette matches the
	# weapon it actually shoots: a Sentinel carries a long scoped rifle, a Vanguard an LMG.
	var gun_stats: ComputedStats = loadout.computed() if loadout != null else null
	var gun_model := GunModel.build(gun_stats, accent)
	gun_model.scale = Vector3.ONE * 0.8
	_gun = gun_model
	_gun.position = Vector3(0.14, 1.26, -0.26)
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


## Swaps the third-person silhouette when the pawn changes weapons, so what other
## players see always matches what is actually being fired.
func set_weapon(stats: ComputedStats) -> void:
	if _gun != null:
		_gun.queue_free()
	var gun_model := GunModel.build(stats, accent)
	gun_model.scale = Vector3.ONE * 0.8
	gun_model.position = Vector3(0.14, 1.26, -0.26)
	_gun = gun_model
	add_child(_gun)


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
	if on_floor and speed > 0.4:
		_leg_l.rotation.x = swing
		_leg_r.rotation.x = -swing
		_arm_l.rotation.x = -swing * 0.5
	else:
		_leg_l.rotation.x = lerpf(_leg_l.rotation.x, 0.0, delta * 8.0)
		_leg_r.rotation.x = lerpf(_leg_r.rotation.x, 0.0, delta * 8.0)

	_arm_r.rotation.x = -1.15 + _aim_pitch * 0.8
	_arm_l.rotation.x = -0.95 + _aim_pitch * 0.8
	_arm_l.rotation.z = 0.35
	_arm_r.rotation.z = -0.2
	_head.rotation.x = _aim_pitch * 0.6

	if _gun != null:
		_gun.rotation.x = _aim_pitch * 0.85

	# Crouch: lower the whole silhouette and fold the legs.
	var target_hip := lerpf(HIP, 0.62, _crouch)
	position.y = lerpf(position.y, target_hip - HIP, delta * 10.0)
	_torso.position.y = lerpf(1.22, 0.9, _crouch)
	_head.position.y = lerpf(1.66, 1.32, _crouch)
	_visor.position.y = lerpf(1.67, 1.33, _crouch)
	_visor_plate.position.y = lerpf(1.67, 1.33, _crouch)
	_pack.position.y = lerpf(1.28, 0.96, _crouch)
	_gun.position.y = lerpf(1.26, 0.95, _crouch)
	_leg_l.rotation.x += _crouch * 0.9
	_leg_r.rotation.x -= _crouch * 0.9
	_update_tag()


func flash_team_color() -> void:
	if _visor == null:
		return
	var tw := create_tween()
	tw.tween_property(_visor, "scale", Vector3(1.8, 1.8, 1.8), 0.08)
	tw.tween_property(_visor, "scale", Vector3.ONE, 0.12)
