extends Node
## Renders the top bar's score pips for the scorelines a match reaches and reads the pixels
## back, so the score display is proven from a real frame and not only from the layout maths:
## every filled slot has to be its own team's colour on its own side of the row, the filled
## count has to be the round wins, unfilled slots have to stay track grey, and nothing may be
## painted in the gap between the two rows. Writes one shot per size for the 3-2 line.
##
##   godot --path . res://tests/hud_scores.tscn --resolution 480x270
##
## The frames come from a SubViewport, so the window size does not matter, but this needs a
## display: the dummy driver behind --headless cannot rasterize a viewport (get_texture() is
## null). Exit code 1 on any wrong, missing or crossed pip.

const HUD_SCRIPT := preload("res://ui/hud.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1600, 900)]
## Every scoreline a match reaches at rounds_to_win 4, plus 4-4: more wins than a team has
## slots, which has to clamp instead of spilling into the other team's side.
const SCORELINES := [[0, 0], [1, 0], [0, 1], [3, 2], [2, 3], [3, 3], [4, 4]]
const SHOT_LINE := [3, 2]
const OUT_DIR := "res://tests/logs/hud_scores"
const BG := Color(0.02, 0.02, 0.03, 1.0)
const TOL := 0.06
const PIP_Y := 80.0

var checks: int = 0
var problems: Array[String] = []
var shots: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.allow_capture = false
	if Game.mode == null:
		Game.mode = Db.mode("elimination")
	# The HUD draws nothing until there is a match (Game.has_match()), and a bare HUD is all
	# this harness wants: no world, no pawns, just the top bar over a flat background.
	Game.phase = Game.Phase.LIVE
	Game.phase_time = 150.0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	print("HUD_SCORES driver=%s rounds_to_win=%d" % [RenderingServer.get_video_adapter_name(), Game.mode.rounds_to_win if Game.mode != null else 4])
	for px in SIZES:
		await _render_size(px)
	_finish()


## One bare HUD over a flat background per canvas size: the pips are opaque (the track is 80%
## over this background), so a sampled slot centre is exactly the colour the player sees.
func _render_size(px: Vector2i) -> void:
	var need: int = Game.mode.rounds_to_win if Game.mode != null else 4
	var vp := SubViewport.new()
	vp.size = px
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var bg := ColorRect.new()
	bg.color = BG
	bg.size = Vector2(px)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vp.add_child(bg)
	var hud: Control = HUD_SCRIPT.new()
	vp.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.size = Vector2(px)
	await get_tree().process_frame
	print("HUD_SCORES frame %dx%d" % [px.x, px.y])
	for line in SCORELINES:
		Game.scores = [int(line[0]), int(line[1])]
		hud.queue_redraw()
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := vp.get_texture().get_image()
		if img == null or img.is_empty():
			problems.append("%s: empty frame (no rasterizer?)" % _tag(px, line))
			continue
		_check_line(px, need, line, img)
		if line == SHOT_LINE:
			var path := ProjectSettings.globalize_path("%s/%s_%s.png" % [OUT_DIR, _size_tag(px), _line_tag(line)])
			var err := img.save_png(path)
			if err == OK:
				shots += 1
				print("HUD_SCORE_SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])
			else:
				problems.append("%s: shot save failed (%s)" % [_tag(px, line), error_string(err)])
	vp.queue_free()
	await get_tree().process_frame


func _check_line(px: Vector2i, need: int, line: Array, img: Image) -> void:
	var tag := _tag(px, line)
	var pips: Array = HUD_SCRIPT.pip_rects(need, float(px.x), PIP_Y)
	var colors: Array = HUD_SCRIPT.pip_colors(need, line)
	if pips.size() != need * 2 or colors.size() != need * 2:
		problems.append("%s: %d slots and %d colours, want %d each" % [tag, pips.size(), colors.size(), need * 2])
		return
	var team_col := [_expected(UIStyle.TEAM[0]), _expected(UIStyle.TEAM[1])]
	var track := _expected(HUD_SCRIPT.PIP_TRACK)
	var want_a: int = clampi(int(line[0]), 0, need)
	var want_b: int = clampi(int(line[1]), 0, need)
	if OS.get_cmdline_user_args().has("--debug-pixels"):
		var dump := []
		for i in pips.size():
			var at := _slot_centre(pips[i])
			dump.append(_rgb(img.get_pixel(at.x, at.y)))
		print("HUD_SCORE_PIXELS %s got=%s team0=%s team1=%s track=%s" % [tag, " ".join(dump), _rgb(team_col[0]), _rgb(team_col[1]), _rgb(track)])
	# Every slot: the colour on screen has to be the colour the scoreline says, which covers
	# filled-count, own-side and empty-slot in one pass.
	var filled := [0, 0]
	var wrong := 0
	var detail := ""
	for i in pips.size():
		var team := 0 if i < need else 1
		var slot := i if i < need else i - need
		var at := _slot_centre(pips[i])
		var got := img.get_pixel(at.x, at.y)
		# The pixel has to be what the HUD said it would paint for this slot; the counters
		# below then check that decision against the scoreline.
		var want: Color = _expected(colors[i])
		if not _close(got, want):
			wrong += 1
			if detail == "":
				detail = "slot %d of team %d at %s is %s, want %s" % [slot, team, str(at), _rgb(got), _rgb(want)]
		if _close(got, team_col[team]):
			filled[team] += 1
		elif not _close(got, track):
			wrong += 1
			if detail == "":
				detail = "slot %d of team %d at %s is neither a team colour nor the track (%s)" % [slot, team, str(at), _rgb(got)]
	_check(wrong == 0, "%s: %d pip(s) drawn wrong — %s" % [tag, wrong, detail])
	_check(filled[0] == want_a, "%s: team 0 shows %d filled pips, want %d" % [tag, filled[0], want_a])
	_check(filled[1] == want_b, "%s: team 1 shows %d filled pips, want %d" % [tag, filled[1], want_b])
	# A win by one team may never paint anything on the other team's side of the row.
	var crossed := 0
	for i in pips.size():
		var team := 0 if i < need else 1
		var at := _slot_centre(pips[i])
		var got := img.get_pixel(at.x, at.y)
		if team == 0 and _close(got, team_col[1]):
			crossed += 1
		elif team == 1 and _close(got, team_col[0]):
			crossed += 1
	_check(crossed == 0, "%s: %d pip(s) painted on the other team's side" % [tag, crossed])
	# The gap between the groups has to stay background.
	var right_of_a := 0.0
	for i in need:
		right_of_a = maxf(right_of_a, (pips[i] as Rect2).end.x)
	var left_of_b := INF
	for i in range(need, need * 2):
		left_of_b = minf(left_of_b, (pips[i] as Rect2).position.x)
	var gap_hit := 0
	for x in range(int(right_of_a) + 1, int(left_of_b)):
		for y in range(int(PIP_Y) - 1, int(PIP_Y) + 7):
			if not _close(img.get_pixel(x, y), BG):
				gap_hit += 1
	_check(gap_hit == 0, "%s: %d pixel(s) painted in the gap between the rows" % [tag, gap_hit])


func _slot_centre(r: Rect2) -> Vector2i:
	return Vector2i(int(round(r.position.x + r.size.x * 0.5)), int(round(r.position.y + r.size.y * 0.5)))


## What a slot drawn in `col` looks like over the flat background, straight alpha.
func _expected(col: Color) -> Color:
	var a := col.a
	return Color(
		col.r * a + BG.r * (1.0 - a),
		col.g * a + BG.g * (1.0 - a),
		col.b * a + BG.b * (1.0 - a),
		1.0)


func _close(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) <= TOL and absf(a.g - b.g) <= TOL and absf(a.b - b.b) <= TOL


func _rgb(c: Color) -> String:
	return "(%.2f, %.2f, %.2f)" % [c.r, c.g, c.b]


func _size_tag(px: Vector2i) -> String:
	return "%dx%d" % [px.x, px.y]


func _line_tag(line: Array) -> String:
	return "%d-%d" % [int(line[0]), int(line[1])]


func _tag(px: Vector2i, line: Array) -> String:
	return "%s %s" % [_size_tag(px), _line_tag(line)]


func _check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		problems.append(msg)
		print("HUD_SCORE_FAIL ", msg)


func _finish() -> void:
	print("HUD_SCORES checks=%d shots=%d problems=%d" % [checks, shots, problems.size()])
	if problems.is_empty() and shots >= 2:
		print("HUD_SCORES_OK")
	get_tree().quit(0 if problems.is_empty() and shots >= 2 else 1)
