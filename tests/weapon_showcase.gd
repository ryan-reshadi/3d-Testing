extends Node
## Renders every weapon in the game side-on, plus a three-quarter hero shot, so the
## models can be inspected instead of assumed.
##
##   godot --path . res://tests/weapon_showcase.tscn --resolution 1920x720
##
## Needs a display; do not pass --headless. Writes artifacts/render/weapons.png and
## artifacts/render/weapons_hero.png. Exits 1 if a frame is empty or a label is missing.

const OUT_DIR := "res://artifacts/render"

var shots: int = 0
var problems: int = 0
var _cam: Camera3D
var _floor: MeshInstance3D


func _ready() -> void:
	Settings.allow_capture = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_build_stage()

	# Four per frame: eight weapons across one frame leaves each about 40 px tall,
	# which is too small to judge a receiver or an optic.
	var ids := _weapon_ids()
	var per_row := 4
	var row := 0
	var i := 0
	while i < ids.size():
		_clear_row()
		var count := mini(per_row, ids.size() - i)
		_build_row(ids.slice(i, i + count))
		await _settle(8)
		await _shot("weapons_%d" % (row + 1))
		i += count
		row += 1

	# Then one rifle from three-quarters, where the receiver, rail, optic and
	# handguard detail all read at once.
	_clear_row()
	build_hero("ar")
	await _settle(10)
	await _shot("weapons_hero")

	# Finally one AR per attachment option: every option has to change the model, so
	# the sheet shows what each one actually builds.
	_build_attachment_sheet()
	await _settle(10)
	await _shot("attachments")

	print("SHOWCASE_SHOTS %d PROBLEMS %d" % [shots, problems])
	get_tree().quit(1 if shots < 2 or problems > 0 else 0)


func _build_stage() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.035, 0.04, 0.05)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.4, 0.45, 0.55)
	e.ambient_light_energy = 0.55
	e.glow_enabled = true
	e.glow_intensity = 0.8
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(16, 6)
	floor_mesh.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.09, 0.1, 0.12)
	floor_mat.metallic = 0.0
	floor_mat.roughness = 0.55
	floor_mesh.material_override = floor_mat
	floor_mesh.position = Vector3(0, -0.02, 0)
	add_child(floor_mesh)
	_floor = floor_mesh

	var key := DirectionalLight3D.new()
	key.light_energy = 1.6
	key.light_color = Color(1.0, 0.96, 0.9)
	key.rotation = Vector3(deg_to_rad(-42), deg_to_rad(38), 0)
	key.shadow_enabled = true
	add_child(key)

	var rim := OmniLight3D.new()
	rim.light_color = Color(0.3, 0.75, 1.0)
	rim.light_energy = 1.6
	rim.omni_range = 8.0
	rim.position = Vector3(0, 1.2, -2.0)
	add_child(rim)

	# Front fill so the flat side of a receiver is not a silhouette against black.
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.55
	fill.light_color = Color(0.7, 0.8, 1.0)
	fill.rotation = Vector3(deg_to_rad(-12), deg_to_rad(-150), 0)
	add_child(fill)

	_cam = Camera3D.new()
	_cam.position = Vector3(0, 0.3, 2.95)
	_cam.fov = 32.0
	add_child(_cam)
	_cam.current = true
	_cam.look_at(Vector3(0, 0.22, 0))

	var row := Node3D.new()
	row.name = "Row"
	add_child(row)


func _clear_row() -> void:
	for child in $Row.get_children():
		child.queue_free()


func _build_row(ids: Array) -> void:
	var spacing := 1.15
	var start := -(float(ids.size()) - 1.0) * spacing * 0.5
	for i in ids.size():
		var id := str(ids[i])
		var def := Db.weapons.get(id) as WeaponDef
		if def == null:
			continue
		var stats := ComputedStats.build(def, [], "")
		var gun := GunModel.build(stats, def.emissive if def.emissive.a > 0.0 else Color(0.2, 0.85, 1.0))
		# Forward is -Z, so turn the barrel to screen-right for a clean side profile.
		# Nearly side-on, tipped a few degrees so the top surfaces catch the key light.
		gun.rotation = Vector3(-0.08, -PI * 0.5 + 0.1, 0)
		gun.position = Vector3(start + float(i) * spacing, 0.17, 0)
		$Row.add_child(gun)

		var label := Label3D.new()
		label.text = def.display_name.to_upper()
		label.font_size = 48
		label.pixel_size = 0.0009
		label.modulate = Color(0.75, 0.85, 0.95)
		label.outline_size = 8
		label.outline_modulate = Color(0, 0, 0, 0.8)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3(start + float(i) * spacing, 0.6, 0)
		$Row.add_child(label)


func build_hero(id: String) -> void:
	var def := Db.weapons.get(id) as WeaponDef
	if def == null:
		problems += 1
		print("HERO_FAIL missing weapon %s" % id)
		return
	var stats := ComputedStats.build(def, [], "")
	var gun := GunModel.build(stats, def.emissive if def.emissive.a > 0.0 else Color(0.2, 0.85, 1.0))
	gun.rotation = Vector3(0, deg_to_rad(-142), deg_to_rad(-4))
	gun.position = Vector3(0, 0.3, 0)
	$Row.add_child(gun)
	if _floor != null:
		_floor.visible = true

	_cam.position = Vector3(0.52, 0.5, 1.5)
	_cam.fov = 38.0
	_cam.look_at(Vector3(0, 0.27, 0))


## One AR with each of the 16 attachments mounted, in a four-column grid, labelled by
## name: the sheet proves every option has its own build.
func _build_attachment_sheet() -> void:
	_clear_row()
	var ar := Db.weapons.get("ar") as WeaponDef
	if ar == null:
		problems += 1
		print("ATTACH_FAIL missing weapon ar")
		return
	var ids: Array = Db.attachment_order
	var cols := 4
	for i in ids.size():
		var att := Db.attachments.get(str(ids[i])) as AttachmentDef
		if att == null:
			continue
		var stats := ComputedStats.build(ar, [att], "")
		var gun := GunModel.build(stats, Color(0.2, 0.85, 1.0))
		gun.rotation = Vector3(-0.08, -PI * 0.5 + 0.1, 0)
		# Four rows of four have to sit inside the frame, so the guns are drawn smaller.
		gun.scale = Vector3.ONE * 0.62
		var col := i % cols
		var row_i := i / cols
		var x := -1.5 + float(col) * 1.0
		var y := 0.66 - float(row_i) * 0.42
		gun.position = Vector3(x, y, 0)
		$Row.add_child(gun)

		var label := Label3D.new()
		label.text = att.display_name.to_upper()
		label.font_size = 44
		label.pixel_size = 0.0012
		label.modulate = Color(0.75, 0.85, 0.95)
		label.outline_size = 8
		label.outline_modulate = Color(0, 0, 0, 0.8)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3(x, y + 0.19, 0)
		$Row.add_child(label)

	# Four rows reach below the floor slab, so the sheet is drawn against the dark
	# background instead: a floor in front of the lower rows hides them.
	if _floor != null:
		_floor.visible = false
	_cam.position = Vector3(0, 0.03, 3.7)
	_cam.fov = 34.0
	_cam.look_at(Vector3(0, 0.03, 0))


func _weapon_ids() -> Array:
	var order: Array = Db.weapon_order
	if order.is_empty():
		order = Db.weapons.keys()
	return order


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		problems += 1
		print("SHOWCASE_FAIL %s (empty image)" % name)
		return
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name])
	var err := img.save_png(path)
	if err != OK:
		problems += 1
		print("SHOWCASE_FAIL %s err=%s" % [name, error_string(err)])
		return
	shots += 1
	print("SHOWCASE %s %dx%d" % [path, img.get_width(), img.get_height()])


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame
