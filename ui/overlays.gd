extends Control
## Pause panel and match-result panel. Both must keep working while the tree is
## paused, which is why this node runs in PROCESS_MODE_ALWAYS.

signal resume_pressed()
signal menu_pressed()
signal restart_pressed()

# The full-rect containers that centre each panel, and the panels themselves. The
# containers must be hidden with their panel: a visible one with a hidden panel still
# covers the whole screen, and as a Control it swallows every click on whatever lies
# underneath it.
var _pause_root: CenterContainer
var _result_root: CenterContainer
var _pause_panel: PanelContainer
var _result_panel: PanelContainer
var _result_title: Label
var _result_score: Label
var _result_stats: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	# Dim scrim behind both panels: the game world keeps moving under a pause or a
	# result, and white body text needs a backdrop it can be read against.
	var scrim := ColorRect.new()
	scrim.name = "Scrim"
	scrim.color = Color(0.015, 0.02, 0.03, 0.72)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	_build_pause()
	_build_result()


func _build_pause() -> void:
	_pause_root = _make_center()
	add_child(_pause_root)
	_pause_panel = UIStyle.make_panel(0.98, true)
	_pause_panel.custom_minimum_size = Vector2(400, 0)
	_pause_root.add_child(_pause_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_pause_panel.add_child(v)
	v.add_child(UIStyle.make_label("PAUSED", 26, UIStyle.ACCENT))
	v.add_child(UIStyle.make_wrapped_label("The round clock keeps running online.\nOffline, the match is frozen.", 12, UIStyle.DIM))
	var resume := UIStyle.make_button("RESUME", true)
	resume.pressed.connect(func() -> void: resume_pressed.emit())
	v.add_child(resume)
	var menu := UIStyle.make_button("ABANDON MATCH")
	menu.pressed.connect(func() -> void: menu_pressed.emit())
	v.add_child(menu)
	_pause_root.visible = false


func _build_result() -> void:
	_result_panel = UIStyle.make_panel(0.98, true)
	_result_panel.custom_minimum_size = Vector2(520, 0)
	_result_root = _make_center()
	add_child(_result_root)
	_result_root.add_child(_result_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_result_panel.add_child(v)
	_result_title = UIStyle.make_label("VICTORY", 40, UIStyle.TEXT)
	v.add_child(_result_title)
	_result_score = UIStyle.make_wrapped_label("", 18, UIStyle.ACCENT)
	v.add_child(_result_score)
	_result_stats = UIStyle.make_wrapped_label("", 13, UIStyle.DIM)
	v.add_child(_result_stats)
	v.add_child(UIStyle.separator())
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	v.add_child(row)
	var again := UIStyle.make_button("PLAY AGAIN", true)
	again.pressed.connect(func() -> void: restart_pressed.emit())
	row.add_child(again)
	var menu := UIStyle.make_button("MAIN MENU")
	menu.pressed.connect(func() -> void: menu_pressed.emit())
	row.add_child(menu)
	_result_root.visible = false


## Full-rect centring helper that never takes the mouse itself: IGNORE leaves its
## children (the panel and its buttons) hit-testable while nothing behind it is blocked.
func _make_center() -> CenterContainer:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return center


func show_pause(on: bool) -> void:
	visible = on or _result_root.visible
	_pause_root.visible = on
	if on:
		Settings.release_mouse()


func show_result(on: bool) -> void:
	visible = on or _pause_root.visible
	_result_root.visible = on
	if on:
		Settings.release_mouse()


func fill_result() -> void:
	var pawn := Game.local_pawn
	var won := pawn != null and pawn.team == Game.match_winner
	if Game.match_winner < 0:
		_result_title.text = "DRAW"
		_result_title.add_theme_color_override("font_color", UIStyle.DIM)
	else:
		_result_title.text = "VICTORY" if won else "DEFEAT"
		_result_title.add_theme_color_override("font_color", UIStyle.TEAM[Game.match_winner])
	_result_score.text = "%s  %d  —  %d  %s" % [Game.team_name(0), int(Game.scores[0]), int(Game.scores[1]), Game.team_name(1)]
	if pawn != null:
		var kills: int = pawn.kills
		var deaths: int = pawn.deaths
		_result_stats.text = "%d %s · %d %s · %d damage dealt\nLevel %d · %d XP" % [
			kills, "kill" if kills == 1 else "kills",
			deaths, "death" if deaths == 1 else "deaths",
			int(pawn.damage_dealt), Profile.level, Profile.xp,
		]
	else:
		_result_stats.text = "No local operator this match."
