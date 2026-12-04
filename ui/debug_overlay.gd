extends Control
## F3 overlay: the squad brain on one screen, so a bad decision is visible
## instead of guessed at.
##
## `build_lines` is split out of `_draw` so the harness can read exactly what F3 shows and
## prove it comes from the live directors rather than from a string kept in this file.

const HEADER_SIZE := 14
const NET_SIZE := 12
const TEAM_SIZE := 13
const BOT_SIZE := 11


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


func _draw() -> void:
	var font := UIStyle.font()
	var y := 24.0
	var x := 18.0
	for line in build_lines():
		draw_string(font, Vector2(x + float(line["indent"]), y), str(line["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(line["size"]), line["color"])
		y += float(line["step"])


## The overlay's text, rebuilt from the live Game and directors on every frame.
func build_lines() -> Array:
	var lines: Array = []
	lines.append(_line("DEBUG  ·  %s  ·  round %d  ·  %.1fs" % [Game.phase_name(), Game.round_index, Game.time_left()], HEADER_SIZE, UIStyle.ACCENT, 0.0, 20.0))
	lines.append(_line("net: %s  ·  server: %s  ·  pawns: %d" % [
		"online" if Net.online else "offline", str(multiplayer.is_server()), Game.all_pawns().size()
	], NET_SIZE, UIStyle.DIM, 0.0, 24.0))

	for team in 2:
		var director := Game.director_for(team)
		var focus := director.focus_target()
		var focus_name := "none"
		if focus != null and is_instance_valid(focus):
			focus_name = focus.display_name
		lines.append(_line("%s  alive %d  %s  push %s  contacts %d  focus %s" % [
			Game.team_name(team), Game.alive_count(team), director.plan_phase().to_upper(),
			str(director.is_pushing()), director.contacts.size(), focus_name
		], TEAM_SIZE, UIStyle.TEAM[team], 0.0, 16.0))
		for p in Game.pawns_of(team):
			if not p.is_alive:
				continue
			var text := "%s  bot=%s  hp=%d" % [p.display_name, str(p.is_bot), int(p.health.total())]
			if p.intent is BotIntent:
				var brain: BotBrain = (p.intent as BotIntent).brain
				var role := director.role_for(p.slot)
				text += "  ·  %s/%s %s" % [brain.state_name(), role, director.element_for(role)]
				text += "  ·  local %+d" % director.local_advantage(p.global_position)
				if brain.suppressing:
					text += "  ·  SUPPRESS"
				if brain.answers_ping():
					text += "  ·  PING"
				if brain.cover_goal != Vector3.ZERO:
					text += "  ·  cover %.0fm" % p.global_position.distance_to(brain.cover_goal)
				# `aim_debug` lives on the pawn (the brain writes it), not on the brain.
				if p.aim_debug != null and is_instance_valid(p.aim_debug):
					text += "  →%s" % p.aim_debug.display_name
				if brain.agent != null and brain.agent.is_inside_tree():
					text += "  path=%.1f" % brain.agent.get_next_path_position().distance_to(p.global_position)
			if p.is_marked():
				text += "  MARKED"
			lines.append(_line(text, BOT_SIZE, UIStyle.TEXT, 12.0, 15.0))
		lines.append(_line("", BOT_SIZE, UIStyle.DIM, 0.0, 8.0))

	if Game.local_pawn != null:
		var lp := Game.local_pawn
		var role := Game.director_for(lp.team).role_for(lp.slot)
		lines.append(_line("local: %s  role %s  pos %.1f,%.1f  speed %.1f  slide %.2f  crouch %.2f  ads %.2f" % [
			lp.class_def.id, role, lp.global_position.x, lp.global_position.z,
			Vector2(lp.velocity.x, lp.velocity.z).length(), lp.slide_timer, lp.crouch_frac, lp.ads_frac()
		], BOT_SIZE, UIStyle.DIM, 0.0, 27.0))
	return lines


func _line(text: String, size: int, color: Color, indent: float, step: float) -> Dictionary:
	return { "text": text, "size": size, "color": color, "indent": indent, "step": step }
