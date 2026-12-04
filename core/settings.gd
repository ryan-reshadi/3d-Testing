extends Node
## Player-facing settings, persisted to user://settings.cfg.

const PATH := "user://settings.cfg"

var sensitivity: float = 0.0022          ## radians per pixel at base FOV
var master_volume: float = 0.8
var fov_base: float = 70.0
var invert_y: bool = false
var show_fps: bool = false
var bot_difficulty: float = 0.55         ## 0 = rookie, 1 = ruthless
var headbob_enabled: bool = true
## The arena the menu is set to. Offline matches and hosted matches use it; clients take
## the host's id from the match state.
var map_id: String = "foundry"
## Harnesses (headless tests, offscreen frame capture) set this false so the OS
## cursor is never grabbed, while gameplay still sees a captured pointer.
var allow_capture: bool = true
## Where the settings are written. The test scenes point this at a scratch file, so a suite
## run never reads or writes the player's own settings.
var path: String = PATH

var _capture_requested: bool = false


func _ready() -> void:
	InputSetup.ensure()
	load_settings()


func apply_audio() -> void:
	var idx := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_volume_db(idx, linear_to_db(clampf(master_volume, 0.0001, 1.0)))


func capture_mouse() -> void:
	_capture_requested = true
	if allow_capture:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func release_mouse() -> void:
	_capture_requested = false
	if allow_capture:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func is_mouse_captured() -> bool:
	if allow_capture and DisplayServer.get_name() != "headless":
		# Real display: the actual mode, so Alt-Tab releasing the cursor still stops
		# movement as the plan requires.
		return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	# Headless/dummy display cannot hold a mouse mode at all, and offscreen capture
	# runs deliberately leave the OS cursor free; both trust the request.
	return _capture_requested


## Points the settings at a scratch file and restores the defaults in memory. Test scenes
## call this before anything touches the settings screen.
func use_scratch(scratch_path: String) -> void:
	path = scratch_path
	sensitivity = 0.0022
	master_volume = 0.8
	fov_base = 70.0
	invert_y = false
	show_fps = false
	bot_difficulty = 0.55
	headbob_enabled = true
	map_id = MapCatalog.default_id()


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("input", "sensitivity", sensitivity)
	cfg.set_value("input", "invert_y", invert_y)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("video", "fov_base", fov_base)
	cfg.set_value("video", "show_fps", show_fps)
	cfg.set_value("game", "bot_difficulty", bot_difficulty)
	cfg.set_value("game", "headbob", headbob_enabled)
	cfg.set_value("game", "map_id", map_id)
	cfg.save(path)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		apply_audio()
		return
	sensitivity = float(cfg.get_value("input", "sensitivity", sensitivity))
	invert_y = bool(cfg.get_value("input", "invert_y", invert_y))
	master_volume = float(cfg.get_value("audio", "master_volume", master_volume))
	fov_base = float(cfg.get_value("video", "fov_base", fov_base))
	show_fps = bool(cfg.get_value("video", "show_fps", show_fps))
	bot_difficulty = float(cfg.get_value("game", "bot_difficulty", bot_difficulty))
	headbob_enabled = bool(cfg.get_value("game", "headbob", headbob_enabled))
	map_id = str(cfg.get_value("game", "map_id", map_id))
	if MapCatalog.get_map(map_id).is_empty() or str(MapCatalog.get_map(map_id).get("status", "")) != "shipped":
		map_id = MapCatalog.default_id()
	apply_audio()
