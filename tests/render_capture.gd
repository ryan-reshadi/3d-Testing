extends Node
## Renders the shipping main scene with a real rendering driver and writes one
## PNG per screen, so the visuals can be inspected instead of assumed.
##
##   godot --path . res://tests/render_capture.tscn --resolution 1280x720
##
## Needs a display; do not pass --headless. Never captures the OS cursor.
## Fails (exit 1) if a frame cannot be captured or the HUD has no layout size.

const OUT_DIR := "res://artifacts/render"

var main: Node
var shots: int = 0
var problems: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.allow_capture = false
	# A blank profile of its own, so the captures never touch the player's saved kits.
	Profile.use_scratch("user://profile_capture_test.json")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle(70)
	print("RENDER_DRIVER %s" % RenderingServer.get_video_adapter_name())
	await _shot("01_menu")

	Game.start_offline("Operator")
	Game.local_loadout = Db.default_loadout("vanguard")
	await _settle(45)
	# The loadout is one screen with four pages: the hub, then the three sections that
	# replace it. Each gets its own root-level shot so the layout can be inspected.
	await _shot("02_loadout")
	for page in [["02a_class", "class"], ["02b_abilities", "abilities"], ["02c_weapons", "weapons"]]:
		main.loadout.call("_show_page", str(page[1]), false)
		await _settle(4)
		await _shot(str(page[0]))
	main.loadout.call("_show_page", "main", false)
	await _settle(4)

	Game.request_deploy(Game.local_loadout)
	await _wait_phase(Game.Phase.LIVE, 15.0)
	await _settle(35)
	var pawn := Game.local_pawn
	if pawn != null:
		pawn.yaw = deg_to_rad(-38.0)
		pawn.pitch = -0.04
	await _settle(50)

	var hud := main.hud as Control
	print("HUD_SIZE %s VIEWPORT %s" % [str(hud.size), str(get_viewport().get_visible_rect().size)])
	if hud.size.x < 100.0:
		problems += 1
		print("RENDER_FAIL HUD has no layout size (%s)" % str(hud.size))
	await _shot("03_live")

	_mouse_button(MOUSE_BUTTON_RIGHT, true)
	await _settle(45)
	await _shot("04_ads")
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	await _settle(20)

	if pawn != null:
		pawn.take_damage(9999.0, null, false)
	await _settle(55)
	await _shot("05_death")

	print("RENDER_SHOTS %d PROBLEMS %d" % [shots, problems])
	get_tree().quit(1 if shots < 8 or problems > 0 else 0)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		print("SHOT_FAIL %s (empty image)" % name)
		problems += 1
		return
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name])
	var err := img.save_png(path)
	if err != OK:
		print("SHOT_FAIL %s err=%s" % [name, error_string(err)])
		problems += 1
		return
	shots += 1
	print("SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])


func _mouse_button(button: MouseButton, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = Vector2(640, 360)
	Input.parse_input_event(ev)


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false
