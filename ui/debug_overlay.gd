extends Control
## F3 overlay: the squad brain on one screen, so a bad decision is visible
## instead of guessed at.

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
	draw_string(font, Vector2(x, y), "DEBUG  ·  %s  ·  round %d  ·  %.1fs" % [Game.phase_name(), Game.round_index, Game.time_left()], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UIStyle.ACCENT)
	y += 20.0
	draw_string(font, Vector2(x, y), "net: %s  ·  server: %s  ·  pawns: %d" % ["online" if Net.online else "offline", str(multiplayer.is_server()), Game.all_pawns().size()], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UIStyle.DIM)
	y += 24.0

	for team in 2:
		var d := Game.director_for(team)
		draw_string(font, Vector2(x, y), "%s  alive %d  %s  push %s  contacts %d" % [
			Game.team_name(team), Game.alive_count(team), d.plan_phase().to_upper(), str(d.is_pushing()), d.contacts.size()
		], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UIStyle.TEAM[team])
		y += 16.0
		var focus := d.focus_target()
		for p in Game.pawns_of(team):
			if not p.is_alive:
				continue
			var line := "  %s  bot=%s  hp=%d" % [p.display_name, str(p.is_bot), int(p.health.total())]
			if p.intent is BotIntent:
				var brain: BotBrain = (p.intent as BotIntent).brain
				var role := d.role_for(p.slot)
				line += "  ·  %s/%s %s" % [brain.state_name(), role, d.element_for(role)]
				line += "  ·  local %+d" % d.local_advantage(p.global_position)
				if brain.suppressing:
					line += "  ·  SUPPRESS"
				if brain.cover_goal != Vector3.ZERO:
					line += "  ·  cover %.0fm" % p.global_position.distance_to(brain.cover_goal)
				if focus != null and is_instance_valid(focus):
					line += "  ·  focus %s" % focus.display_name
				if brain.aim_debug != null and is_instance_valid(brain.aim_debug):
					line += "  →%s" % brain.aim_debug.display_name
				if brain.agent != null and brain.agent.is_inside_tree():
					line += "  path=%.1f" % brain.agent.get_next_path_position().distance_to(p.global_position)
			if p.is_marked():
				line += "  MARKED"
			draw_string(font, Vector2(x + 12, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UIStyle.TEXT if p.is_alive else UIStyle.DIM)
			y += 15.0
		y += 8.0

	if Game.local_pawn != null:
		var lp := Game.local_pawn
		y += 6.0
		draw_string(font, Vector2(x, y), "local: %s  pos %.1f,%.1f  speed %.1f  slide %.2f  crouch %.2f  ads %.2f" % [
			lp.class_def.id, lp.global_position.x, lp.global_position.z,
			Vector2(lp.velocity.x, lp.velocity.z).length(), lp.slide_timer, lp.crouch_frac, lp.ads_frac()
		], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UIStyle.DIM)
