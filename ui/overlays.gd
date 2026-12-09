extends Control
## Pause panel and match-result panel. Both must keep working while the tree is
## paused, which is why this node runs in PROCESS_MODE_ALWAYS.
##
## The result panel is the match's after-action report: the scoreline, one chip per
## round played, the match MVP and both squads' kills, deaths and damage. Its report
## rows read the banked match totals, not the last round's pawns.

signal resume_pressed()
signal menu_pressed()
signal restart_pressed()

## Round-strip chips: a decided round takes the winning team's colour, a draw sits
## neutral, and a round the match never reached keeps the empty track. Kept here so the
## strip's paint decision can be checked without a display, like the HUD's score pips.
const ROUND_DRAW := Color(0.42, 0.46, 0.52)
const ROUND_TRACK := Color(0.13, 0.16, 0.2)

# One row per roster slot, so a team of four always fills its block. Both sides get the
# same fixed cell widths: the name expands, the numbers stay aligned down the column.
const NAME_W := 96.0
const CLASS_W := 62.0
const NUM_W := 26.0
const DMG_W := 50.0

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

# The report: one chip per round, the MVP line and the two squad tables.
var _round_strip: HBoxContainer
var _round_chips: Array = []
var _round_chip_labels: Array = []
var _mvp_line: Label
var _team_blocks: Array = []
var _team_names: Array = []
var _team_scores: Array = []
## Per team, the labels of each row: { "row", "name", "class", "kills", "deaths", "damage" }.
var _team_rows: Array = [[], []]
## The strip is static after the match ends; this keeps its chips' styleboxes from being
## rebuilt on every frame the panel is open.
var _strip_key: String = ""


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
	# Wider than the old result card: two squad tables have to share it without a row
	# spilling into its neighbour.
	_result_panel.custom_minimum_size = Vector2(720, 0)
	_result_root = _make_center()
	add_child(_result_root)
	_result_root.add_child(_result_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_result_panel.add_child(v)
	v.add_child(UIStyle.make_label("MATCH REPORT", 10, UIStyle.DIM))
	_result_title = UIStyle.make_label("VICTORY", 40, UIStyle.TEXT)
	v.add_child(_result_title)
	_result_score = UIStyle.make_wrapped_label("", 18, UIStyle.ACCENT)
	v.add_child(_result_score)

	# Round strip: the whole story of the match in one row, before any numbers.
	v.add_child(UIStyle.make_label("ROUND BY ROUND", 10, UIStyle.DIM))
	_round_strip = HBoxContainer.new()
	_round_strip.add_theme_constant_override("separation", 4)
	v.add_child(_round_strip)

	v.add_child(UIStyle.separator())
	v.add_child(UIStyle.make_label("MATCH MVP", 10, UIStyle.ACCENT_WARM))
	_mvp_line = UIStyle.make_wrapped_label("", 15, UIStyle.TEXT)
	v.add_child(_mvp_line)

	# Two squad tables. The blocks are built once; fill_result() only writes the values,
	# so the report costs no new nodes every frame.
	v.add_child(UIStyle.separator())
	var teams := HBoxContainer.new()
	teams.add_theme_constant_override("separation", 22)
	v.add_child(teams)
	for team in 2:
		var block := VBoxContainer.new()
		block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		block.add_theme_constant_override("separation", 2)
		teams.add_child(block)
		_team_blocks.append(block)
		var head := HBoxContainer.new()
		block.add_child(head)
		var team_name := UIStyle.make_label("", 13, UIStyle.TEAM[team])
		team_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(team_name)
		var team_score := UIStyle.make_label("", 13, UIStyle.TEAM[team])
		head.add_child(team_score)
		_team_names.append(team_name)
		_team_scores.append(team_score)
		block.add_child(_column_header())
		for i in 4:
			_add_report_row(team)

	v.add_child(UIStyle.separator())
	_result_stats = UIStyle.make_wrapped_label("", 13, UIStyle.DIM)
	v.add_child(_result_stats)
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


## One chip per round in the report's strip. Its colour says who took the round; its
## number is the round's place in the match, including replays of a drawn round.
func _add_round_chip(index: int) -> void:
	var chip := PanelContainer.new()
	chip.name = "Round%d" % [index + 1]
	chip.custom_minimum_size = Vector2(38, 22)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := UIStyle.make_label(str(index + 1), 11, UIStyle.DIM)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(label)
	_round_strip.add_child(chip)
	_round_chips.append(chip)
	_round_chip_labels.append(label)


func _column_header() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.add_child(_cell("OPERATOR", 10, UIStyle.DIM, NAME_W, HORIZONTAL_ALIGNMENT_LEFT, true))
	row.add_child(_cell("CLASS", 10, UIStyle.DIM, CLASS_W, HORIZONTAL_ALIGNMENT_LEFT))
	row.add_child(_cell("K", 10, UIStyle.DIM, NUM_W, HORIZONTAL_ALIGNMENT_RIGHT))
	row.add_child(_cell("D", 10, UIStyle.DIM, NUM_W, HORIZONTAL_ALIGNMENT_RIGHT))
	row.add_child(_cell("DMG", 10, UIStyle.DIM, DMG_W, HORIZONTAL_ALIGNMENT_RIGHT))
	return row


func _cell(text: String, size_px: int, color: Color, width: float, align: HorizontalAlignment, expand: bool = false) -> Label:
	var label := UIStyle.make_label(text, size_px, color)
	label.custom_minimum_size = Vector2(width, 0)
	label.horizontal_alignment = align
	# A long operator tag is cut inside its column instead of pushing the numbers out.
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _add_report_row(team: int) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var name := _cell("", 12, UIStyle.TEXT, NAME_W, HORIZONTAL_ALIGNMENT_LEFT, true)
	var cls := _cell("", 10, UIStyle.DIM, CLASS_W, HORIZONTAL_ALIGNMENT_LEFT)
	var kills := _cell("", 12, UIStyle.TEXT, NUM_W, HORIZONTAL_ALIGNMENT_RIGHT)
	var deaths := _cell("", 12, UIStyle.TEXT, NUM_W, HORIZONTAL_ALIGNMENT_RIGHT)
	var damage := _cell("", 12, UIStyle.TEXT, DMG_W, HORIZONTAL_ALIGNMENT_RIGHT)
	row.add_child(name)
	row.add_child(cls)
	row.add_child(kills)
	row.add_child(deaths)
	row.add_child(damage)
	_team_blocks[team].add_child(row)
	_team_rows[team].append({
		"row": row,
		"name": name,
		"class": cls,
		"kills": kills,
		"deaths": deaths,
		"damage": damage,
	})


## A harmless default for a result panel opened outside a match: the round strip still
## has the shipped mode's seven slots.
func _round_slots() -> int:
	var count: int = Game.mode.max_rounds if Game.mode != null else 7
	return maxi(count, Game.round_history.size())


func _ensure_round_chips(count: int) -> void:
	while _round_chips.size() < count:
		_add_round_chip(_round_chips.size())


## Colour of each chip in the round strip, in order. A decided round takes the winning
## team's colour, a draw is neutral, and a round beyond the history keeps the empty track.
## Static so the strip can be asserted without a display.
static func round_chip_colors(count: int, history: Array) -> Array[Color]:
	var out: Array[Color] = []
	for i in count:
		if i >= history.size():
			out.append(ROUND_TRACK)
			continue
		var entry: Dictionary = history[i]
		var winner := int(entry.get("winner", -1))
		out.append(UIStyle.TEAM[winner] if winner >= 0 and winner < UIStyle.TEAM.size() else ROUND_DRAW)
	return out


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
	if Game.scores.size() >= 2:
		_result_score.text = "%s  %d  —  %d  %s" % [
			Game.team_name(0), int(Game.scores[0]), int(Game.scores[1]), Game.team_name(1),
		]
	_fill_round_strip()
	_fill_mvp()
	_fill_teams()
	if pawn != null:
		# Match totals, not the last pawn's: a round rebuilds every pawn, so the body the
		# player leaves in the final round holds only that round's counters.
		var mine := Game.slot_stats(pawn.slot)
		var kills := int(mine["kills"])
		var deaths := int(mine["deaths"])
		_result_stats.text = "YOUR MATCH — %d %s · %d %s · %d damage\nLevel %d · %d XP" % [
			kills, "kill" if kills == 1 else "kills",
			deaths, "death" if deaths == 1 else "deaths",
			int(mine["damage"]), Profile.level, Profile.xp,
		]
	else:
		_result_stats.text = "No local operator this match."


func _fill_round_strip() -> void:
	var slots := _round_slots()
	var winners := ""
	for entry in Game.round_history:
		winners += "%d," % int((entry as Dictionary).get("winner", -1))
	var key := "%d|%s" % [slots, winners]
	if key == _strip_key:
		return
	_strip_key = key
	_ensure_round_chips(slots)
	var colors: Array[Color] = round_chip_colors(slots, Game.round_history)
	for i in _round_chips.size():
		var chip: PanelContainer = _round_chips[i]
		var label: Label = _round_chip_labels[i]
		var shown := i < slots
		chip.visible = shown
		if not shown:
			continue
		label.text = str(i + 1)
		label.add_theme_color_override("font_color", UIStyle.TEXT if i < Game.round_history.size() else UIStyle.DIM)
		var box := StyleBoxFlat.new()
		box.bg_color = colors[i]
		box.set_corner_radius_all(2)
		chip.add_theme_stylebox_override("panel", box)


func _fill_mvp() -> void:
	var mvp := Game.match_mvp()
	if mvp.is_empty():
		_mvp_line.text = "No recorded damage — there was no fight to judge."
		_mvp_line.add_theme_color_override("font_color", UIStyle.DIM)
		return
	var name := str(mvp["name"])
	if Game.local_pawn != null and int(mvp["slot"]) == Game.local_pawn.slot:
		name += "  (YOU)"
	_mvp_line.add_theme_color_override("font_color", UIStyle.TEXT)
	_mvp_line.text = "%s  ·  %s  —  %d K  ·  %d D  ·  %d DMG" % [
		name, str(mvp["class_id"]).to_upper(), int(mvp["kills"]), int(mvp["deaths"]), int(mvp["damage"]),
	]


func _fill_teams() -> void:
	var mvp := Game.match_mvp()
	var mvp_slot := int(mvp.get("slot", -1))
	for team in 2:
		var entries: Array = []
		for entry in Game.roster:
			if int(entry.get("team", 0)) == team:
				entries.append(entry)
		# Roster slots are fixed for a match, but a mode with a bigger team must not be
		# silently cut off at the four rows the shipped mode builds.
		while _team_rows[team].size() < entries.size():
			_add_report_row(team)
		var team_name: Label = _team_names[team]
		var team_score: Label = _team_scores[team]
		team_name.text = Game.team_name(team)
		var wins := int(Game.scores[team]) if team < Game.scores.size() else 0
		team_score.text = "%d ROUND%s" % [wins, "" if wins == 1 else "S"]
		var rows: Array = _team_rows[team]
		for i in rows.size():
			var cells: Dictionary = rows[i]
			var row: HBoxContainer = cells["row"]
			if i >= entries.size():
				row.visible = false
				continue
			row.visible = true
			var entry: Dictionary = entries[i]
			var slot := int(entry.get("slot", -1))
			var stats := Game.slot_stats(slot)
			var name: Label = cells["name"]
			var cls: Label = cells["class"]
			var kills: Label = cells["kills"]
			var deaths: Label = cells["deaths"]
			var damage: Label = cells["damage"]
			var is_mvp := slot == mvp_slot
			name.text = str(entry.get("name", "?")) + ("  MVP" if is_mvp else "")
			name.add_theme_color_override("font_color", UIStyle.ACCENT_WARM if is_mvp else UIStyle.TEXT)
			cls.text = str(entry.get("class_id", "")).to_upper()
			kills.text = str(int(stats["kills"]))
			deaths.text = str(int(stats["deaths"]))
			damage.text = str(int(stats["damage"]))
