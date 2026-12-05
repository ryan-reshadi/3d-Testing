extends Node
## Entry point. Builds the world and the UI in code (the whole project is
## generated), then owns the top-level screen state: menu, loadout, match,
## pause, results.

var world: Node3D
var map: Arena
var pawns_root: Node3D
var effects_root: Node3D

var ui_layer: CanvasLayer
var hud: Control
var menu: Control
var loadout: Control
var overlays: Control
var debug_view: Control

var menu_cam: Camera3D
var _menu_angle: float = 0.0
var _paused: bool = false
var _last_ui_block: bool = true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	InputSetup.ensure()
	Settings.apply_audio()
	_build_world()
	_build_ui()
	Game.attach_world(world, pawns_root, effects_root, map)
	Game.leave_to_menu("")
	menu.visible = true
	loadout.visible = false
	overlays.visible = false
	hud.visible = false


func _build_world() -> void:
	world = Node3D.new()
	world.name = "World"
	add_child(world)

	_build_map(Settings.map_id)

	pawns_root = Node3D.new()
	pawns_root.name = "Pawns"
	world.add_child(pawns_root)

	effects_root = Node3D.new()
	effects_root.name = "Effects"
	world.add_child(effects_root)

	menu_cam = Camera3D.new()
	menu_cam.name = "MenuCamera"
	menu_cam.fov = 62.0
	menu_cam.far = 300.0
	world.add_child(menu_cam)
	menu_cam.current = true


## Builds (or rebuilds) the arena. Only legal while no round is live: the menu picker and a
## host's saved id land here before the first deploy, and a joining client rebuilds during
## LOADOUT when the host's match state names a different arena.
func _build_map(id: String) -> void:
	if map != null and is_instance_valid(map):
		world.remove_child(map)
		map.queue_free()
	map = MapCatalog.create(id)
	if map == null:
		map = Foundry.new()
		map.name = "Foundry"
	world.add_child(map)
	map.build()
	Game.map_id = str(map.map_spec().get("id", id))
	if pawns_root != null and effects_root != null:
		Game.attach_world(world, pawns_root, effects_root, map)


func _on_arena_changed(id: String) -> void:
	if Game.phase != Game.Phase.MENU:
		return
	_build_map(id)


func _on_map_requested(id: String) -> void:
	_build_map(id)


func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UI"
	ui_layer.layer = 10
	add_child(ui_layer)

	hud = load("res://ui/hud.gd").new()
	hud.name = "HUD"
	ui_layer.add_child(hud)

	loadout = load("res://ui/loadout.gd").new()
	loadout.name = "Loadout"
	ui_layer.add_child(loadout)

	menu = load("res://ui/menu.gd").new()
	menu.name = "Menu"
	ui_layer.add_child(menu)
	menu.play_requested.connect(_on_play_requested)
	menu.arena_changed.connect(_on_arena_changed)
	Events.map_requested.connect(_on_map_requested)
	Events.hud_toast.connect(func(t: String) -> void: menu.set_status(t))

	overlays = load("res://ui/overlays.gd").new()
	overlays.name = "Overlays"
	ui_layer.add_child(overlays)
	overlays.resume_pressed.connect(_set_paused.bind(false))
	overlays.menu_pressed.connect(_on_menu_pressed)
	overlays.restart_pressed.connect(_on_restart_pressed)

	debug_view = load("res://ui/debug_overlay.gd").new()
	debug_view.name = "Debug"
	ui_layer.add_child(debug_view)


func _on_play_requested(mode: String, address: String) -> void:
	Audio.play_ui("ui_click")
	Game.set_map_id(Settings.map_id)
	match mode:
		"offline":
			Game.start_offline("Operator")
		"host":
			var err := Game.host_match(Net.DEFAULT_PORT)
			if err != OK:
				menu.set_status("Host failed (%s). Port %d may be in use." % [error_string(err), Net.DEFAULT_PORT])
		"join":
			if address == "":
				menu.set_status("Enter the host's address first.")
				return
			var err := Game.join_match(address, Net.DEFAULT_PORT)
			if err != OK:
				menu.set_status("Could not reach %s (%s)." % [address, error_string(err)])
			else:
				menu.set_status("Connecting to %s…" % address)


func _on_menu_pressed() -> void:
	_set_paused(false)
	Game.leave_to_menu("")
	overlays.show_result(false)
	menu.visible = true


func _on_restart_pressed() -> void:
	overlays.show_result(false)
	_set_paused(false)
	if Net.online:
		Game.leave_to_menu("Left match")
		menu.visible = true
	else:
		Game.start_offline("Operator")


func _set_paused(paused: bool) -> void:
	_paused = paused
	overlays.show_pause(paused)
	get_tree().paused = paused
	if not paused:
		Game.set_ui_open(false)


func _process(delta: float) -> void:
	if menu_cam != null and menu_cam.current:
		_menu_angle += delta * 0.06
		var radius := 30.0
		menu_cam.global_position = Vector3(cos(_menu_angle) * radius, 17.0, sin(_menu_angle) * radius)
		menu_cam.look_at(Vector3(0, 2.0, 0), Vector3.UP)

	var in_menu := Game.phase == Game.Phase.MENU
	menu.visible = in_menu
	loadout.visible = Game.phase == Game.Phase.LOADOUT and not _paused
	# The HUD steps out for the result screen: its radar, vitals and toast strip would
	# otherwise sit under the result panel and compete with it.
	hud.visible = Game.has_match() and not in_menu and Game.phase != Game.Phase.MATCH_END
	overlays.show_result(Game.phase == Game.Phase.MATCH_END and not _paused)
	if not in_menu and Game.phase != Game.Phase.MATCH_END:
		overlays.show_result(false)

	if Game.phase == Game.Phase.LOADOUT and not loadout.visible and not _paused:
		loadout.visible = true
	if loadout.visible and Game.phase == Game.Phase.LOADOUT:
		if loadout.loadout == null:
			loadout.refresh()

	var block := in_menu or loadout.visible or _paused or Game.phase == Game.Phase.MATCH_END
	if block != _last_ui_block:
		_last_ui_block = block
		Game.set_ui_open(block)

	if Game.phase == Game.Phase.MATCH_END and overlays.visible:
		overlays.fill_result()

	if in_menu and menu_cam != null and not menu_cam.current:
		menu_cam.current = true


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if Game.has_match() and Game.phase != Game.Phase.MENU:
			_set_paused(not _paused)
			get_viewport().set_input_as_handled()
		return
	if not Game.has_match():
		return
	if event.is_action_pressed("scoreboard"):
		hud.show_scoreboard = true
		get_viewport().set_input_as_handled()
	elif event.is_action_released("scoreboard"):
		hud.show_scoreboard = false
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_debug"):
		debug_view.visible = not debug_view.visible
		Game.debug_enabled = debug_view.visible
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Game.local_pawn != null and not Game.local_pawn.is_alive and Game.spectator != null:
			Game.cycle_spectate()
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ping"):
		# A dead player is still on comms: the call comes off the spectate camera, since
		# the crosshair it used to come off died with the body.
		if Game.local_pawn != null and not Game.local_pawn.is_alive and Pings.request_ping(Game.local_pawn):
			get_viewport().set_input_as_handled()
