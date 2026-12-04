extends Control
## Main menu: offline vs bots, host, join, settings. The only place a mouse
## cursor should be visible outside matches.

signal play_requested(mode: String, address: String)
## The player cycled the arena picker. The main scene rebuilds the world behind the menu.
signal arena_changed(map_id: String)

var _arena_ids: Array = []
var _arena_index: int = 0
var _arena_label: Label
var _join_field: LineEdit
var _status: Label
var _settings_center: CenterContainer
var _settings_box: PanelContainer
var _sensitivity: HSlider
var _volume: HSlider
var _difficulty: HSlider
var _sens_value: Label
var _vol_value: Label
var _diff_value: Label
var _fov: HSlider
var _fov_value: Label
var _invert: CheckButton
var _headbob: CheckButton
var _fps: CheckButton


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	Settings.release_mouse()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UIStyle.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	if ResourceLoader.exists("res://assets/textures/keyart.jpg"):
		var art := TextureRect.new()
		art.texture = load("res://assets/textures/keyart.jpg")
		art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		art.modulate = Color(0.55, 0.62, 0.75, 0.45)
		add_child(art)
		var fade := ColorRect.new()
		fade.color = Color(0.02, 0.03, 0.04, 0.55)
		fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(fade)

	var left := MarginContainer.new()
	left.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	left.offset_right = 560
	left.offset_left = 0
	left.offset_top = 0
	left.offset_bottom = 0
	left.add_theme_constant_override("margin_left", 72)
	left.add_theme_constant_override("margin_top", 64)
	left.add_theme_constant_override("margin_bottom", 48)
	add_child(left)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	left.add_child(col)

	col.add_child(UIStyle.make_title("NULL SECTOR", 54))
	var tag := UIStyle.make_label("4v4 ONE-LIFE TACTICAL SHOOTER / RPG", 15, UIStyle.ACCENT)
	col.add_child(tag)
	col.add_child(UIStyle.make_wrapped_label("Best of seven. One life a round. No respawns.", 13, UIStyle.DIM))
	col.add_child(UIStyle.separator())

	# Arena picker: the id is persisted in Settings, and a hosted match broadcasts it to the
	# clients through the match state so both peers play the same map.
	var arena_row := HBoxContainer.new()
	arena_row.add_theme_constant_override("separation", 8)
	var prev := UIStyle.make_button("‹")
	prev.custom_minimum_size = Vector2(44, 34)
	prev.pressed.connect(func() -> void: _cycle_arena(-1))
	arena_row.add_child(prev)
	_arena_label = UIStyle.make_wrapped_label("", 12, UIStyle.ACCENT)
	_arena_label.custom_minimum_size = Vector2(330, 0)
	_arena_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arena_row.add_child(_arena_label)
	var next := UIStyle.make_button("›")
	next.custom_minimum_size = Vector2(44, 34)
	next.pressed.connect(func() -> void: _cycle_arena(1))
	arena_row.add_child(next)
	col.add_child(arena_row)
	_refresh_arena()

	var offline := UIStyle.make_button("OFFLINE  —  4v4 vs BOTS", true)
	offline.pressed.connect(func() -> void: _emit("offline", ""))
	col.add_child(offline)

	var host := UIStyle.make_button("HOST MATCH  (LAN)")
	host.pressed.connect(func() -> void: _emit("host", ""))
	col.add_child(host)

	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 8)
	_join_field = LineEdit.new()
	_join_field.placeholder_text = "host address, e.g. 192.168.1.20"
	_join_field.text = "127.0.0.1"
	_join_field.custom_minimum_size = Vector2(260, 38)
	_join_field.add_theme_font_size_override("font_size", 14)
	join_row.add_child(_join_field)
	var join := UIStyle.make_button("JOIN")
	join.pressed.connect(func() -> void: _emit("join", _join_field.text.strip_edges()))
	join_row.add_child(join)
	col.add_child(join_row)

	var gaps := HBoxContainer.new()
	gaps.add_theme_constant_override("separation", 8)
	var settings_btn := UIStyle.make_button("SETTINGS")
	settings_btn.pressed.connect(_toggle_settings)
	gaps.add_child(settings_btn)
	var quit := UIStyle.make_button("QUIT")
	quit.pressed.connect(func() -> void: get_tree().quit())
	gaps.add_child(quit)
	col.add_child(gaps)

	_status = UIStyle.make_label("", 12, UIStyle.DIM)
	col.add_child(_status)

	col.add_child(UIStyle.separator())
	col.add_child(UIStyle.make_wrapped_label("WASD move · SHIFT sprint · CTRL crouch · C slide · SPACE jump", 12, UIStyle.DIM))
	col.add_child(UIStyle.make_wrapped_label("RMB aim · LMB fire · R reload · Q/E abilities · G ultimate", 12, UIStyle.DIM))
	col.add_child(UIStyle.make_wrapped_label("1/2 or X swap weapon · TAB scoreboard · ESC pause", 12, UIStyle.DIM))
	col.add_child(UIStyle.make_wrapped_label("Generated in-repo: geometry, textures, audio, VFX. No third-party assets.", 11, Color(0.4, 0.5, 0.58)))

	_build_settings()


func _build_settings() -> void:
	# A centred dialog owns its size from content, so a longer row label can never push
	# the panel off-centre or run past its border.
	_settings_center = CenterContainer.new()
	_settings_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_center.visible = false
	add_child(_settings_center)
	_settings_box = UIStyle.make_panel(0.98, true)
	_settings_box.custom_minimum_size = Vector2(470, 0)
	_settings_center.add_child(_settings_box)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_settings_box.add_child(v)
	v.add_child(UIStyle.make_label("SETTINGS", 20, UIStyle.ACCENT))

	var sens_row := _slider_row(v, "Mouse sensitivity", 0.0006, 0.006, 0.0002, Settings.sensitivity)
	_sensitivity = sens_row[0] as HSlider
	_sens_value = sens_row[1] as Label
	_sens_value.text = "%.4f" % Settings.sensitivity
	_sensitivity.value_changed.connect(func(val: float) -> void:
		Settings.sensitivity = val
		_sens_value.text = "%.4f" % val
	)

	var vol_row := _slider_row(v, "Volume", 0.0, 1.0, 0.05, Settings.master_volume)
	_volume = vol_row[0] as HSlider
	_vol_value = vol_row[1] as Label
	_vol_value.text = "%d%%" % int(Settings.master_volume * 100.0)
	_volume.value_changed.connect(func(val: float) -> void:
		Settings.master_volume = val
		_vol_value.text = "%d%%" % int(val * 100.0)
		Settings.apply_audio()
	)

	var diff_row := _slider_row(v, "Bot skill", 0.0, 1.0, 0.05, Settings.bot_difficulty)
	_difficulty = diff_row[0] as HSlider
	_diff_value = diff_row[1] as Label
	_diff_value.text = "%d%%" % int(Settings.bot_difficulty * 100.0)
	_difficulty.value_changed.connect(func(val: float) -> void:
		Settings.bot_difficulty = val
		_diff_value.text = "%d%%" % int(val * 100.0)
	)

	# The game already reads all four of these while it runs, so a screen that does not
	# show them leaves them reachable only by editing settings.cfg by hand. The FPS flag
	# was read by the HUD and never written anywhere at all.
	var fov_row := _slider_row(v, "Field of view", 50.0, 110.0, 1.0, Settings.fov_base)
	_fov = fov_row[0] as HSlider
	_fov_value = fov_row[1] as Label
	_fov_value.text = "%d°" % int(Settings.fov_base)
	_fov.value_changed.connect(func(val: float) -> void:
		Settings.fov_base = val
		_fov_value.text = "%d°" % int(val)
	)

	_invert = _check_row(v, "Invert look Y", Settings.invert_y, func(on: bool) -> void:
		Settings.invert_y = on
	)
	_headbob = _check_row(v, "Head bob", Settings.headbob_enabled, func(on: bool) -> void:
		Settings.headbob_enabled = on
	)
	_fps = _check_row(v, "FPS counter", Settings.show_fps, func(on: bool) -> void:
		Settings.show_fps = on
	)

	var close := UIStyle.make_button("BACK")
	close.pressed.connect(_toggle_settings)
	v.add_child(close)


func _slider_row(parent: VBoxContainer, text: String, min_v: float, max_v: float, step: float, value: float) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var label := UIStyle.make_label(text, 13, UIStyle.DIM)
	label.custom_minimum_size = Vector2(160, 0)
	label.clip_text = true
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(150, 20)
	row.add_child(slider)
	var readout := UIStyle.make_label("", 12, UIStyle.TEXT)
	readout.custom_minimum_size = Vector2(58, 0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	readout.clip_text = true
	row.add_child(readout)
	# A slider is written when the drag ends rather than every frame, so a session picks
	# the value up even if the dialog is never closed with BACK.
	slider.drag_ended.connect(func(_changed: bool) -> void: Settings.save_settings())
	return [slider, readout]


func _check_row(parent: VBoxContainer, text: String, value: bool, on_changed: Callable) -> CheckButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var label := UIStyle.make_label(text, 13, UIStyle.DIM)
	label.custom_minimum_size = Vector2(160, 0)
	label.clip_text = true
	row.add_child(label)
	# The switch sits at the right edge, on the same line as the slider readouts above it.
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	var box := CheckButton.new()
	box.button_pressed = value
	box.focus_mode = Control.FOCUS_NONE
	box.toggled.connect(func(pressed: bool) -> void:
		on_changed.call(pressed)
		Settings.save_settings()
	)
	row.add_child(box)
	return box


func _toggle_settings() -> void:
	_settings_center.visible = not _settings_center.visible
	if not _settings_center.visible:
		Settings.save_settings()
		Audio.play_ui("ui_click")


func _refresh_arena() -> void:
	_arena_ids = MapCatalog.ids()
	if _arena_ids.is_empty():
		_arena_ids = [MapCatalog.default_id()]
	_arena_index = maxi(0, _arena_ids.find(Settings.map_id))
	var entry := MapCatalog.get_map(str(_arena_ids[_arena_index]))
	_arena_label.text = "ARENA  %s\n%s" % [str(entry.get("name", "Foundry")), str(entry.get("brief", ""))]


func _cycle_arena(step: int) -> void:
	_arena_ids = MapCatalog.ids()
	if _arena_ids.is_empty():
		return
	_arena_index = posmod(_arena_index + step, _arena_ids.size())
	Settings.map_id = str(_arena_ids[_arena_index])
	Settings.save_settings()
	_refresh_arena()
	Audio.play_ui("ui_click")
	arena_changed.emit(Settings.map_id)


func _emit(mode: String, address: String) -> void:
	Audio.play_ui("ui_click")
	play_requested.emit(mode, address)


func set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func show_menu() -> void:
	visible = true
	Settings.release_mouse()
