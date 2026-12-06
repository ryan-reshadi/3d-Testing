extends Control
## Heads-up display. Most of it is drawn in one pass; the weapon slots and ultimate
## meter are nodes so their exact text, highlight and fill can be audited.
## The crosshair is the only pointer during play: it widens with real weapon spread,
## shrinks when aiming, and disappears behind the optic once ADS finishes.

const ULT_CHARGE := Color(0.32, 0.55, 0.72)
## Blighted Rounds are ammunition, so they get an ammunition colour; the med beam's bar
## uses the same green family as a heal.
const BLIGHT := Color(0.4, 1.0, 0.5)
const CHARGE_FILL := Color(0.35, 1.0, 0.7)
## Red arc beside the crosshair that points at whoever just hit you: how long one lives,
## how far out it sits, and how wide it is. The radius clears the crosshair gap so the
## marker never covers the aim point, and the width is a quadrant a player can read at a
## glance without it looking like a second reticle.
const DAMAGE_MARKER_TIME := 1.15
const DAMAGE_MARKER_RADIUS := 66.0
const DAMAGE_MARKER_ARC := 17.0
## Top-bar round pips: one group of `rounds_to_win` slots per team, mirrored about the
## centre with a gap between the groups, and a win fills from the outside inwards.
const PIP_W := 26.0
const PIP_GAP := 6.0
const PIP_MIDDLE := 26.0
const PIP_TRACK := Color(0.2, 0.25, 0.3, 0.8)

var show_scoreboard: bool = false
var _hitmarker: float = 0.0
var _hitmarker_kill: bool = false
var _hitmarker_head: bool = false
var _toast: String = ""
var _toast_t: float = 0.0
var _damage_flash: float = 0.0
var _fps: float = 0.0
var _weapon_slots: Control
var _ult_root: Control
var _ult_label: Label
var _ult_fill: ColorRect
var _slot_bars: Array = []
var _slot_labels: Array = []
## Live damage markers, newest last: { "dir": world unit direction, "t": seconds left,
## "head": whether the hit was a headshot }.
var _damage_marks: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	Events.local_hit_confirmed.connect(_on_hit)
	Events.hud_toast.connect(_on_toast)
	Events.pawn_damaged.connect(_on_damaged)
	Events.damage_direction.connect(_on_damage_direction)
	Events.ultimate_ready.connect(_on_ultimate_ready)
	Events.round_started.connect(_on_round_started)
	Events.ping_placed.connect(_on_ping_placed)
	_build_readouts()


func _on_hit(headshot: bool, killed: bool) -> void:
	# Kill wins over headshot: a headshot kill still reads as a kill, and the damage number
	# beside it already says how it landed.
	_hitmarker_kill = killed
	_hitmarker_head = headshot and not killed
	_hitmarker = 0.5 if killed else 0.32
	if headshot:
		Audio.play_local("hitmark", -10.0, 1.3)


func _on_toast(text: String) -> void:
	_toast = text
	_toast_t = 3.2


func _on_damaged(victim: Node, _amount: float, _headshot: bool) -> void:
	if Game.local_pawn != null and victim == Game.local_pawn:
		_damage_flash = 0.55


## A hit on the local pawn: hold its direction so the marker can follow the attacker as
## the camera turns. A pawn reports the direction, so a zero here means "unknown" (a
## fall, a scripted kill) and draws nothing rather than a marker pointing forward.
func _on_damage_direction(direction: Vector3, headshot: bool) -> void:
	if direction.length() < 0.01:
		return
	_damage_marks.append({ "dir": direction.normalized(), "t": DAMAGE_MARKER_TIME, "head": headshot })
	# A burst can land four hits in half a second; keep the newest six so the ring of
	# markers cannot fill the screen.
	if _damage_marks.size() > 6:
		_damage_marks.pop_front()


func _on_round_started(_round_index: int) -> void:
	_damage_marks.clear()


func _process(delta: float) -> void:
	_hitmarker = maxf(0.0, _hitmarker - delta)
	_toast_t = maxf(0.0, _toast_t - delta)
	_damage_flash = maxf(0.0, _damage_flash - delta)
	for i in range(_damage_marks.size() - 1, -1, -1):
		_damage_marks[i]["t"] -= delta
		if _damage_marks[i]["t"] <= 0.0:
			_damage_marks.remove_at(i)
	_fps = lerpf(_fps, Engine.get_frames_per_second(), delta * 4.0)
	_update_readouts(Game.local_pawn)
	queue_redraw()


func _draw() -> void:
	if not Game.has_match():
		return
	var pawn := Game.local_pawn
	_draw_top_bar()
	_draw_vitals(pawn)
	_draw_weapon(pawn)
	if crosshair_visible():
		_draw_crosshair(pawn)
	_draw_blight(pawn)
	_draw_hitmarker()
	_draw_damage_directions(pawn)
	_draw_pings(pawn)
	_draw_kill_feed()
	_draw_radar(pawn)
	_draw_abilities(pawn)
	_draw_center_banners(pawn)
	_draw_damage_vignette()
	if show_scoreboard:
		_draw_scoreboard()
	if Settings.show_fps:
		_text(Vector2(16, 22), "%.0f fps" % _fps, 13, UIStyle.DIM)


func _ads_obscured(pawn: Pawn) -> bool:
	return pawn.ads_frac() > 0.55


## The crosshair is the only pointer during play, and it is hidden behind the optic.
func crosshair_visible() -> bool:
	var pawn := Game.local_pawn
	return pawn != null and pawn.is_alive and not _ads_obscured(pawn)


## Pip slots for the top bar, team 0's group left and team 1's group right, the second one
## mirrored so its slot 0 is the outermost. Pure geometry: the draw call reads it and the
## headless suite asserts the slots never share a pixel (they used to be laid on top of each
## other, which bit a grey notch out of every coloured pip).
static func pip_rects(need: int, view_w: float, y: float) -> Array[Rect2]:
	var out: Array[Rect2] = []
	var slot := PIP_W + PIP_GAP
	var row_w := float(need) * PIP_W + float(maxi(0, need - 1)) * PIP_GAP
	var left_x := view_w * 0.5 - (row_w + PIP_MIDDLE * 0.5)
	for team in 2:
		for i in need:
			var slot_index := i if team == 0 else need - 1 - i
			var group_x := left_x if team == 0 else left_x + row_w + PIP_MIDDLE
			out.append(Rect2(Vector2(group_x + float(slot_index) * slot, y), Vector2(PIP_W, 5.0)))
	return out


## Colour for every slot pip_rects() returns, in the same order: a team's colour once that
## team has won the slot's round, the empty track until then. Slot 0 of each group is the
## outermost, so wins fill from the outside in. Beside the geometry rather than inside the
## draw call so a whole scoreline can be asserted without a display.
static func pip_colors(need: int, scores: Array) -> Array[Color]:
	var out: Array[Color] = []
	for team in 2:
		var wins: int = int(scores[team]) if scores.size() > team else 0
		var team_col: Color = UIStyle.TEAM[team]
		for i in need:
			out.append(team_col if i < wins else PIP_TRACK)
	return out


func _draw_top_bar() -> void:
	var w := size.x
	var center := Vector2(w * 0.5, 0)
	# Round clock.
	var t := int(ceil(Game.time_left()))
	var clock := "%d:%02d" % [t / 60, t % 60]
	var clock_color := UIStyle.TEXT
	if Game.is_live() and t <= 20:
		clock_color = UIStyle.WARN
	_text_centered(center + Vector2(0, 44), clock, 40, clock_color)

	# Round pips and score.
	var scores: Array = Game.scores
	var wins_a := int(scores[0])
	var wins_b := int(scores[1])
	_text_centered(center + Vector2(0, 70), "%s  %d  —  %d  %s" % [Game.team_name(0), wins_a, wins_b, Game.team_name(1)], 15, UIStyle.DIM)

	var need: int = Game.mode.rounds_to_win if Game.mode != null else 4
	var pips := pip_rects(need, w, 80.0)
	var pip_cols := pip_colors(need, scores)
	for i in pips.size():
		draw_rect(pips[i], pip_cols[i], true)

	if Game.phase == Game.Phase.ROUND_END:
		_text_centered(center + Vector2(0, 118), "ROUND OVER — %s" % Game.last_round_reason.to_upper(), 18, UIStyle.ACCENT)
	elif Game.is_frozen():
		_text_centered(center + Vector2(0, 118), "DEPLOYING IN %.0f" % maxf(0.0, floor(Game.phase_time) + 1.0), 18, UIStyle.ACCENT)


func _draw_vitals(pawn: Pawn) -> void:
	var origin := Vector2(28, size.y - 74)
	if pawn == null:
		return
	var hp := pawn.health.hp
	var max_hp := pawn.health.max_hp
	var bonus := pawn.health.bonus
	var frac := clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	var bar := Rect2(origin, Vector2(240, 12))
	draw_rect(bar, Color(0.1, 0.12, 0.15, 0.85), true)
	var fill := Color(0.35, 0.8, 0.65)
	if frac < 0.3:
		fill = UIStyle.WARN
	elif frac < 0.6:
		fill = UIStyle.ACCENT_WARM
	draw_rect(Rect2(origin, Vector2(240 * frac, 12)), fill, true)
	if bonus > 0.0:
		var bonus_w := 240.0 * clampf(bonus / maxf(1.0, max_hp), 0.0, 0.3)
		draw_rect(Rect2(origin + Vector2(240 * frac + 2, 0), Vector2(bonus_w, 12)), UIStyle.ACCENT, true)
	draw_rect(bar, Color(0.25, 0.5, 0.62, 0.7), false, 1)
	_text(origin + Vector2(0, -8), "%d / %d" % [int(ceil(hp)), int(max_hp)], 13, UIStyle.DIM)
	_text(origin + Vector2(0, 34), "%s  ·  %s" % [pawn.class_def.display_name.to_upper(), pawn.loadout.passive.to_upper()], 12, UIStyle.DIM)


func _draw_weapon(pawn: Pawn) -> void:
	if pawn == null or pawn.weapon == null or pawn.weapon.stats == null:
		return
	var weapon := pawn.weapon
	var right := Vector2(size.x - 28, size.y - 44)
	var ammo_text := "%d" % weapon.ammo
	var ammo_color := UIStyle.TEXT if weapon.ammo > 0 else UIStyle.WARN
	_text_right(right, ammo_text, 40, ammo_color)
	_text_right(right + Vector2(-72, 0), "/ %d" % weapon.reserve, 16, UIStyle.DIM)
	var name_text := weapon.stats.display_name.to_upper()
	if weapon.stats.is_healing():
		name_text += "  ·  HEAL"
	_text_right(right + Vector2(0, 26), name_text, 13, UIStyle.DIM)
	if weapon.reloading:
		var total := maxf(0.01, weapon.stats.reload_time)
		var frac := 1.0 - weapon.reload_left / total
		var r := Rect2(Vector2(right.x - 200, size.y - 16), Vector2(200, 4))
		draw_rect(r, Color(0.15, 0.18, 0.22, 0.9), true)
		draw_rect(Rect2(r.position, Vector2(200 * frac, 4)), UIStyle.ACCENT, true)
	elif weapon.ammo == 0:
		_text_right(Vector2(right.x, size.y - 84), "RELOAD [R]", 14, UIStyle.WARN)


func _on_ultimate_ready(pawn: Node) -> void:
	if Game.local_pawn != null and pawn == Game.local_pawn:
		_on_toast("ULTIMATE READY — G")
		Audio.play_local("ult_ready", -7.0)


## The weapon slots and the ultimate meter are real nodes, not draw calls: their
## text, highlight and fill are read by the layout harness, so the values the
## player is shown are checked directly instead of being sampled from a frame.
func _build_readouts() -> void:
	_weapon_slots = Control.new()
	_weapon_slots.name = "WeaponSlots"
	_weapon_slots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_slots.size = Vector2(300.0, 30.0)
	_weapon_slots.visible = false
	add_child(_weapon_slots)
	for i in 2:
		var text := Label.new()
		text.name = "Slot%d" % [i + 1]
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.position = Vector2(0.0, 15.0 * float(i))
		text.size = Vector2(294.0, 15.0)
		text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		text.add_theme_font_override("font", UIStyle.font())
		text.add_theme_font_size_override("font_size", 12)
		_weapon_slots.add_child(text)
		var bar := ColorRect.new()
		bar.name = "Slot%dActive" % [i + 1]
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.position = Vector2(298.0, 15.0 * float(i) + 2.0)
		bar.size = Vector2(2.0, 11.0)
		bar.color = UIStyle.ACCENT
		bar.visible = false
		_weapon_slots.add_child(bar)
		_slot_bars.append(bar)
		_slot_labels.append(text)

	_ult_root = Control.new()
	_ult_root.name = "UltimateMeter"
	_ult_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ult_root.size = Vector2(280.0, 26.0)
	_ult_root.visible = false
	add_child(_ult_root)
	_ult_label = Label.new()
	_ult_label.name = "Label"
	_ult_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ult_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ult_label.offset_bottom = -12.0
	_ult_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ult_label.add_theme_font_override("font", UIStyle.font())
	_ult_label.add_theme_font_size_override("font_size", 11)
	_ult_root.add_child(_ult_label)
	var track := ColorRect.new()
	track.name = "Track"
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.position = Vector2(0.0, 17.0)
	track.size = Vector2(280.0, 7.0)
	track.color = Color(0.08, 0.1, 0.13, 0.9)
	_ult_root.add_child(track)
	_ult_fill = ColorRect.new()
	_ult_fill.name = "Fill"
	_ult_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ult_fill.position = Vector2(0.0, 17.0)
	_ult_fill.size = Vector2(0.0, 7.0)
	_ult_fill.color = ULT_CHARGE
	_ult_root.add_child(_ult_fill)
	var border := Panel.new()
	border.name = "Border"
	border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	border.position = Vector2(0.0, 17.0)
	border.size = Vector2(280.0, 7.0)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 0)
	box.border_color = Color(0.25, 0.5, 0.65, 0.7)
	box.set_border_width_all(1)
	border.add_theme_stylebox_override("panel", box)
	_ult_root.add_child(border)


func _update_readouts(pawn: Pawn) -> void:
	var running := Game.has_match()
	var show_slots := running and pawn != null and pawn.weapons.size() >= 2
	_weapon_slots.visible = show_slots
	if show_slots:
		# Above the RELOAD [R] hint, which sits at size.y - 84 when the active gun is dry.
		_weapon_slots.position = Vector2(size.x - 328.0, size.y - 132.0)
		for i in 2:
			var w: Weapon = pawn.weapons[i]
			var label: Label = _slot_labels[i]
			label.visible = w != null and w.stats != null
			if not label.visible:
				_slot_bars[i].visible = false
				continue
			var active: bool = i == pawn.active_weapon_index
			label.text = "%d  %s   %d/%d" % [i + 1, w.stats.display_name.to_upper(), w.ammo, w.reserve]
			label.modulate = UIStyle.ACCENT if active else UIStyle.DIM
			_slot_bars[i].visible = active

	var show_ult: bool = running and pawn != null and pawn.is_alive \
		and pawn.ultimate != null and pawn.ultimate.def != null
	_ult_root.visible = show_ult
	if show_ult:
		_ult_root.position = Vector2(size.x * 0.5 - 140.0, size.y - 125.0)
		var ratio: float = clampf(pawn.ultimate.charge_ratio(), 0.0, 1.0)
		var ready: bool = pawn.ultimate.is_ready()
		_ult_fill.size = Vector2(280.0 * ratio, 7.0)
		_ult_fill.color = UIStyle.ACCENT if ready else ULT_CHARGE
		var suffix: String = "   READY [G]" if ready else "   %d%%" % int(ratio * 100.0)
		_ult_label.text = pawn.ultimate.def.display_name.to_upper() + suffix
		_ult_label.modulate = UIStyle.ACCENT if ready else UIStyle.DIM


func _draw_crosshair(pawn: Pawn) -> void:
	var center := size * 0.5
	var gap := 6.0
	if pawn.weapon != null:
		gap = pawn.weapon.crosshair_pixels()
	var color := Color(0.95, 0.98, 1.0, 0.9)
	# A support weapon mends whoever it lands on, so the reticle says so up front.
	if pawn.stats != null and pawn.stats.is_healing():
		color = Color(0.45, 1.0, 0.75, 0.95)
	# Armed Blighted Rounds change what the next five shots are: the reticle says so.
	if pawn.abilities != null and pawn.abilities.blight_armed():
		color = Color(0.4, 1.0, 0.5, 0.95)
	if pawn.is_sliding():
		color.a = 0.35
	var length := 7.0
	var thickness := 2.0
	draw_line(center + Vector2(-gap - length, 0), center + Vector2(-gap, 0), color, thickness)
	draw_line(center + Vector2(gap, 0), center + Vector2(gap + length, 0), color, thickness)
	draw_line(center + Vector2(0, -gap - length), center + Vector2(0, -gap), color, thickness)
	draw_line(center + Vector2(0, gap), center + Vector2(0, gap + length), color, thickness)
	draw_circle(center, 1.4, color)


func _draw_hitmarker() -> void:
	if _hitmarker <= 0.0:
		return
	var center := size * 0.5
	var color := DamageNumber.color_for(_hitmarker_head, _hitmarker_kill)
	color.a = clampf(_hitmarker * 4.0, 0.0, 1.0)
	var s := 12.0 + (0.3 - minf(_hitmarker, 0.3)) * 18.0
	draw_line(center + Vector2(-s, -s), center + Vector2(-s * 0.45, -s * 0.45), color, 2.5)
	draw_line(center + Vector2(s, -s), center + Vector2(s * 0.45, -s * 0.45), color, 2.5)
	draw_line(center + Vector2(-s, s), center + Vector2(-s * 0.45, s * 0.45), color, 2.5)
	draw_line(center + Vector2(s, s), center + Vector2(s * 0.45, s * 0.45), color, 2.5)


## Where the last hits came from, drawn as a red arc around the crosshair. The arc is
## computed from a world direction every frame, so it stays on the attacker while the
## camera turns instead of freezing to the screen where the hit landed.
func _draw_damage_directions(pawn: Pawn) -> void:
	if pawn == null or pawn.camera == null or _damage_marks.is_empty():
		return
	var basis := pawn.camera.global_transform.basis
	var forward := -basis.z
	var right := basis.x
	var center := size * 0.5
	for mark in _damage_marks:
		var life: float = clampf(float(mark["t"]) / DAMAGE_MARKER_TIME, 0.0, 1.0)
		var color := Color(1.0, 0.2, 0.16, life * 0.9)
		var radius := DAMAGE_MARKER_RADIUS + (1.0 - life) * 10.0
		# Screen angles run clockwise from +x; the crosshair's "ahead" is up, so tie the
		# arc's middle to -90 deg and let the world direction place it around the ring.
		var middle := damage_screen_angle(forward, right, mark["dir"]) - PI * 0.5
		var half := deg_to_rad(DAMAGE_MARKER_ARC)
		draw_arc(center, radius, middle - half, middle + half, 16, color, 3.5, true)
		if bool(mark["head"]):
			# A headshot gets an outward tick: same arc, heavier hit.
			var out := Vector2(cos(middle), sin(middle))
			draw_line(center + out * (radius + 2.0), center + out * (radius + 9.0), color, 3.0)


## Screen angle of a world direction around the player: 0 straight ahead, +PI/2 to the
## right, +/-PI behind. Flattened to the horizon, because a marker for a shot from the
## catwalk should still read as coming from that side of the crosshair.
func damage_screen_angle(forward: Vector3, right: Vector3, direction: Vector3) -> float:
	var flat := Vector3(direction.x, 0.0, direction.z)
	var ahead := Vector3(forward.x, 0.0, forward.z)
	if flat.length() < 0.001 or ahead.length() < 0.001:
		return 0.0
	flat = flat.normalized()
	ahead = ahead.normalized()
	var side := Vector3(right.x, 0.0, right.z).normalized()
	return atan2(flat.dot(side), flat.dot(ahead))


## A teammate's callout is announced once, by name: the marker says where it is, this says
## who placed it and what it is about. The local player's own ping is not announced back
## at them — they just made it.
func _on_ping_placed(team: int, _pos: Vector3, placer_slot: int, placer_name: String, enemy_slot: int) -> void:
	if not announces_ping(team, placer_slot, Game.local_pawn):
		return
	_on_toast("%s  ·  %s" % [placer_name.to_upper(), "ENEMY SPOTTED" if enemy_slot >= 0 else "RALLY HERE"])
	Audio.play_local("ability_pulse", -18.0, 1.5)


## Whether a callout should be announced to `me`: only a teammate's, and only while `me` can
## see the squad's callouts at all. The enemy squad's callouts are never announced and the
## player's own is not echoed back at them; a dead player hears them, because they watch the
## same markers from the spectate camera.
static func announces_ping(team: int, placer_slot: int, me: Pawn) -> bool:
	var own := Pings.viewer_team(me)
	return own >= 0 and team == own and placer_slot != me.slot


## The callouts this HUD may draw: the same viewer-team rule the world markers obey. The
## frame feed and the radar both read it, so a callout the world shows is always on the
## overlay too, and a player who is down keeps their squad's callouts.
static func visible_pings(pawn: Pawn) -> Array:
	return Pings.visible_for(Pings.viewer_team(pawn))


## The eye those callouts are projected through: the pawn's own camera while alive, the
## squad's spectate camera while dead. One view for the frame feed and the radar, so a
## downed player's markers land where they are actually looking instead of on top of the
## body they left behind.
static func viewer_camera(pawn: Pawn) -> Camera3D:
	if not is_instance_valid(pawn):
		return null
	if pawn.is_alive:
		return pawn.camera
	var cam: Camera3D = Game.spectator
	return cam if is_instance_valid(cam) else null


## Squad callouts, drawn over the world and through walls: a diamond on the point, the name
## of the pawn who placed it and how far away it is, all in that squad's team colour. A
## callout behind the player or off the edge is pinned to the frame in the direction it lies,
## so a call across the map still says which way to turn.
func _draw_pings(pawn: Pawn) -> void:
	var cam := viewer_camera(pawn)
	if cam == null:
		return
	var frame := Rect2(Vector2(26.0, 126.0), size - Vector2(52.0, 152.0))
	for ping in visible_pings(pawn):
		var point: Vector3 = ping.position_of() + Vector3.UP * 1.9
		var behind := cam.is_position_behind(point)
		var screen := cam.unproject_position(point)
		var in_view: bool = not behind and frame.has_point(screen)
		if not in_view:
			screen = ping_screen_pos(screen, size, behind)
		var alpha: float = clampf((Pings.LIFE - ping.age()) / 1.2, 0.0, 1.0)
		var col: Color = UIStyle.TEAM[ping.team]
		col.a = alpha * (0.95 if in_view else 0.65)
		_draw_ping_mark(screen, col, in_view)
		var dist := int(cam.global_position.distance_to(ping.position_of()))
		var kind := "ENEMY" if ping.is_enemy() else "RALLY"
		_text_centered(screen + Vector2(0.0, 24.0), "%s  ·  %s  ·  %dm" % [ping.placer.to_upper(), kind, dist], 10, col)


## Where a callout marker is pinned when its point is behind the camera or off the frame: on
## the edge, along the direction the point lies in screen space. Kept out of the draw call so
## the clamp can be asserted without a display.
static func ping_screen_pos(screen: Vector2, view: Vector2, behind: bool) -> Vector2:
	var centre := view * 0.5
	var dir := screen - centre
	if behind:
		dir = -dir
	if dir.length() < 1.0:
		dir = Vector2(0.0, 1.0)
	dir = dir.normalized()
	# The margin carries the name and distance line under the diamond, which is why it is
	# deeper than it is wide: a callout pinned to the bottom edge used to have that line sat
	# behind the ability pills.
	var half := centre - Vector2(52.0, 96.0)
	# Scale the direction out to the first edge it meets, which keeps the marker inside the
	# frame whatever angle it comes from.
	var k := minf(half.x / maxf(absf(dir.x), 0.001), half.y / maxf(absf(dir.y), 0.001))
	return centre + dir * k


func _draw_ping_mark(at: Vector2, col: Color, full: bool) -> void:
	var r := 6.0 if full else 4.0
	var pts := PackedVector2Array([
		at + Vector2(0.0, -r), at + Vector2(r, 0.0), at + Vector2(0.0, r), at + Vector2(-r, 0.0),
	])
	draw_colored_polygon(pts, Color(col.r, col.g, col.b, col.a * 0.22))
	pts.append(pts[0])
	draw_polyline(pts, col, 1.6)
	draw_circle(at, 1.5, col)


func _draw_kill_feed() -> void:
	var feed: Array = Game.recent_kills()
	var y := 110.0
	var i := 0
	for entry in feed:
		if i > 5:
			break
		var line := "%s  ▸  %s" % [str(entry["killer"]), str(entry["victim"])]
		# Right-aligned to the screen edge: a long pair of names grows to the left
		# instead of running off the right side of the frame.
		_text_right(Vector2(size.x - 24, y), line, 13, UIStyle.TEXT)
		_text_right(Vector2(size.x - 24, y + 14), str(entry["weapon"]), 11, UIStyle.DIM)
		y += 34.0
		i += 1


## Minimap: teammates always, enemies only while revealed or marked.
## Drawn procedurally from world positions, no texture involved.
func _draw_radar(pawn: Pawn) -> void:
	var cam := viewer_camera(pawn)
	if cam == null:
		return
	var center := Vector2(size.x - 116, 196)
	var radius := 74.0
	draw_circle(center, radius, Color(0.03, 0.05, 0.07, 0.72))
	draw_arc(center, radius, 0.0, TAU, 48, Color(0.3, 0.62, 0.78, 0.5), 1.5)
	draw_line(center + Vector2(-radius, 0), center + Vector2(radius, 0), Color(0.3, 0.62, 0.78, 0.16), 1.0)
	draw_line(center + Vector2(0, -radius), center + Vector2(0, radius), Color(0.3, 0.62, 0.78, 0.16), 1.0)

	var scale_px := radius / 34.0
	var my_team := pawn.team
	# A dead player reads the map from the camera they watch through, not from the body
	# they left behind.
	var origin := cam.global_position if not pawn.is_alive else pawn.global_position
	var yaw := cam.global_rotation.y if not pawn.is_alive else pawn.yaw
	draw_circle(center, 3.0, UIStyle.ACCENT)
	for mate in Game.pawns_of(my_team):
		if mate == pawn or not mate.is_alive:
			continue
		_draw_radar_dot(center, radius, scale_px, origin, yaw, mate.global_position, UIStyle.TEAM[my_team], 2.6)
	for enemy in Game.enemies_of(my_team):
		if not enemy.is_alive:
			continue
		if enemy.is_revealed_to(my_team) or enemy.is_marked():
			var col: Color = UIStyle.WARN if enemy.is_marked() else (UIStyle.TEAM[enemy.team] as Color)
			_draw_radar_dot(center, radius, scale_px, origin, yaw, enemy.global_position, col, 3.2)

	# Callouts sit on the radar as a ring around their point: something the squad was told
	# about is worth finding on the map, not only in the view.
	for ping in visible_pings(pawn):
		var col: Color = UIStyle.TEAM[ping.team]
		_draw_radar_ping(center, radius, scale_px, origin, yaw, ping.position_of(), col)

	draw_string(UIStyle.font(), center + Vector2(-radius, radius + 16), "RADAR", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, UIStyle.DIM)


## Where a world point lands on the radar: measured from the viewer's origin, turned by their
## yaw, then pulled inside the ring so an off-map point still shows its bearing. Shared by the
## dots and the callout rings so they cannot drift apart as the radar's frame changes.
static func radar_offset(origin: Vector3, yaw: float, world_pos: Vector3, scale_px: float, radius: float, margin: float) -> Vector2:
	var local := (world_pos - origin).rotated(Vector3.UP, -yaw)
	var offset := Vector2(local.x, local.z) * scale_px
	var limit := radius - margin
	if offset.length() > limit:
		offset = offset.normalized() * limit
	return offset


func _draw_radar_dot(center: Vector2, radius: float, scale_px: float, origin: Vector3, yaw: float, world_pos: Vector3, color: Color, dot: float) -> void:
	draw_circle(center + radar_offset(origin, yaw, world_pos, scale_px, radius, dot), dot, color)


func _draw_radar_ping(center: Vector2, radius: float, scale_px: float, origin: Vector3, yaw: float, world_pos: Vector3, color: Color) -> void:
	draw_arc(center + radar_offset(origin, yaw, world_pos, scale_px, radius, 5.0), 4.0, 0.0, TAU, 12, color, 1.4)


func _draw_abilities(pawn: Pawn) -> void:
	# Abilities are unusable while spectating, and the pills would sit under the banner.
	if pawn == null or pawn.abilities == null or not pawn.is_alive:
		return
	# Each pill is measured from its own label, and the pair is centred as a group, so a
	# long gadget name widens its box instead of running out of a fixed 68 px slot.
	const FS := 11
	const GAP := 8.0
	# Slot 0 and 1 are the picks, slot 2 is the med kit every loadout carries.
	const KEYS := ["Q", "E", "V"]
	var count := maxi(2, pawn.abilities.slots.size())
	var names: Array[String] = []
	var widths: Array[float] = []
	var total := 0.0
	var shown := 0
	for i in count:
		var g: GadgetDef = pawn.abilities.slot(i)
		var nm := "" if g == null else g.display_name
		names.append(nm)
		var w := 0.0 if nm == "" else clampf(UIStyle.text_width(nm, FS) + 18.0, 78.0, 214.0)
		widths.append(w)
		if nm != "":
			shown += 1
			total += w
	if shown > 1:
		total += GAP * float(shown - 1)
	var x := size.x * 0.5 - total * 0.5
	var y := size.y - 46.0
	for i in count:
		if names[i] == "":
			continue
		var box := Rect2(Vector2(x, y), Vector2(widths[i], 34))
		# One readout per slot, so a cooldown, a charge bar, an armed buff and an active
		# window all print the same way without the HUD knowing the ability kinds.
		var info: Dictionary = pawn.abilities.readout(i)
		var mode := str(info.get("mode", "cooldown"))
		var ready := bool(info.get("ready", false))
		var seconds := float(info.get("seconds", 0.0))
		var ratio := float(info.get("ratio", 0.0))
		var extra := str(info.get("extra", ""))
		var col: Color = UIStyle.TEXT if ready else UIStyle.DIM
		var line := UIStyle.ACCENT if ready else UIStyle.DIM
		draw_rect(box, Color(0.08, 0.1, 0.13, 0.85), true)
		draw_rect(box, UIStyle.ACCENT if ready else Color(0.25, 0.3, 0.35), false, 1)
		# Width-limited so an unusually long name is clipped inside its own border.
		draw_string(UIStyle.font(), box.position + Vector2(7, 15), names[i], HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 14.0, FS, col)
		# The key, then whatever state the slot is in: READY, seconds left, rounds armed,
		# a charge percentage or a channelled beam, plus a second timer where one exists.
		var state := "READY" if ready else "%ds" % int(ceil(seconds))
		match mode:
			"active":
				state = "%ds ACTIVE" % int(ceil(seconds))
				line = UIStyle.ACCENT
			"armed":
				state = "%s SHOTS" % extra
				line = BLIGHT
			"charge":
				state = "FIRING" if pawn.abilities.is_channeling(i) else "%d%%" % int(round(ratio * 100.0))
				line = CHARGE_FILL if ready else UIStyle.DIM
			_:
				pass
		if extra != "" and mode != "armed":
			state += " · " + extra
		var key := str(KEYS[i]) if i < KEYS.size() else str(i + 1)
		draw_string(UIStyle.font(), box.position + Vector2(7, 29), "%s · %s" % [key, state], HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 14.0, FS, line)
		if mode == "charge":
			draw_rect(Rect2(box.position + Vector2(2, box.size.y - 4.0), Vector2((box.size.x - 4.0) * clampf(ratio, 0.0, 1.0), 2.0)), CHARGE_FILL if ready else UIStyle.DIM, true)
		x += widths[i] + GAP


## Armed Blighted Rounds count down under the crosshair, because the rounds left are
## ammunition and ammunition belongs where the player is already looking.
func _draw_blight(pawn: Pawn) -> void:
	if pawn == null or pawn.abilities == null or not pawn.abilities.blight_armed():
		return
	var def: GadgetDef = pawn.abilities.blight_def()
	var total := 5 if def == null else maxi(1, int(round(def.power)))
	_text_centered(size * 0.5 + Vector2(0, 86),
		"BLIGHTED ROUNDS  %d / %d" % [pawn.abilities.blight_shots_left, total], 12, BLIGHT)


func _draw_center_banners(pawn: Pawn) -> void:
	var center := size * 0.5
	if pawn == null or not pawn.is_alive:
		if Game.spectator != null and Game.spectator.current:
			var target: Pawn = Game.spectate_target
			var name := target.display_name if target != null else "no one left"
			# Bright trim strips run along the floor, so the banner needs its own backing.
			draw_rect(Rect2(Vector2(center.x - 200, size.y - 132), Vector2(400, 62)), Color(0.02, 0.03, 0.05, 0.72), true)
			_text_centered(Vector2(center.x, size.y - 110), "SPECTATING  %s" % name.to_upper(), 16, UIStyle.ACCENT)
			_text_centered(Vector2(center.x, size.y - 88), "LEFT CLICK TO CYCLE", 11, UIStyle.DIM)
	if _toast_t > 0.0:
		var a := clampf(_toast_t, 0.0, 1.0)
		_text_centered(Vector2(center.x, size.y * 0.32), _toast, 15, Color(UIStyle.ACCENT.r, UIStyle.ACCENT.g, UIStyle.ACCENT.b, a))


func _draw_damage_vignette() -> void:
	if _damage_flash <= 0.0:
		return
	var a := _damage_flash * 0.5
	var w := size.x
	var h := size.y
	draw_rect(Rect2(0, 0, w, 90), Color(1, 0.1, 0.1, a * 0.5), true)
	draw_rect(Rect2(0, h - 90, w, 90), Color(1, 0.1, 0.1, a * 0.5), true)
	draw_rect(Rect2(0, 0, 90, h), Color(1, 0.1, 0.1, a * 0.4), true)
	draw_rect(Rect2(w - 90, 0, 90, h), Color(1, 0.1, 0.1, a * 0.4), true)


func _draw_scoreboard() -> void:
	# Sized to the roster: a four-a-side match gets a tight panel instead of a mostly
	# empty slab, and eight-a-side still fits.
	# Column edges inside one 340 px team column. The name is clipped to its own width so a
	# long operator tag cannot run into the class, and the numbers are right-aligned under
	# right-aligned labels so digits stack instead of drifting with their length.
	const NAME_W := 100.0
	const COL_CLASS := 104.0
	const COL_K := 188.0
	const COL_D := 216.0
	const COL_DMG := 264.0
	const COL_STATE := 280.0
	var per_team := [0, 0]
	for entry in Game.roster:
		var t: int = clampi(int(entry.get("team", 0)), 0, 1)
		per_team[t] += 1
	var rows: int = maxi(4, maxi(int(per_team[0]), int(per_team[1])))
	# One extra line per team names the stat columns in place of a legend.
	var panel_h := 162.0 + float(rows) * 24.0
	var panel := Rect2(size * 0.5 - Vector2(380, panel_h * 0.5), Vector2(760, panel_h))
	# Opaque: world nameplates ghosting through the rows read as smudged text.
	draw_rect(panel, Color(0.04, 0.05, 0.07, 1.0), true)
	draw_rect(panel, Color(0.25, 0.6, 0.8, 0.6), false, 1)
	_text(panel.position + Vector2(20, 32), "MATCH — ROUND %d" % Game.round_index, 16, UIStyle.ACCENT)
	for team in 2:
		var col: Color = UIStyle.TEAM[team]
		var x := panel.position.x + 20 + team * 380
		var y := panel.position.y + 70
		draw_rect(Rect2(x, y - 22, 340, 2), col, true)
		_text(Vector2(x, y - 6), "%s  —  %d ROUNDS" % [Game.team_name(team), int(Game.scores[team])], 15, col)
		var labels_y := y + 16
		_text(Vector2(x, labels_y), "OPERATOR", 10, UIStyle.DIM)
		_text(Vector2(x + COL_CLASS, labels_y), "CLASS", 10, UIStyle.DIM)
		_text_right(Vector2(x + COL_K, labels_y), "K", 10, UIStyle.DIM)
		_text_right(Vector2(x + COL_D, labels_y), "D", 10, UIStyle.DIM)
		_text_right(Vector2(x + COL_DMG, labels_y), "DMG", 10, UIStyle.DIM)
		_text(Vector2(x + COL_STATE, labels_y), "STATE", 10, UIStyle.DIM)
		y += 38
		for entry in Game.roster:
			if int(entry.get("team", 0)) != team:
				continue
			var p := Game.pawn_by_slot(int(entry["slot"]))
			var alive := p != null and p.is_alive
			var name := str(entry.get("name", "?"))
			var state := "ALIVE" if alive else "DOWN"
			var state_color := col if alive else Color(0.45, 0.48, 0.52)
			# Match totals, not the round's: the panel counts a match's damage across the
			# seven rounds a one-life mode rebuilds its pawns for.
			var stats := Game.slot_stats(int(entry["slot"]))
			draw_string(UIStyle.font(), Vector2(x, y), name, HORIZONTAL_ALIGNMENT_LEFT, NAME_W, 13, UIStyle.TEXT)
			_text(Vector2(x + COL_CLASS, y), str(entry.get("class_id", "")).to_upper(), 10, UIStyle.DIM)
			_text_right(Vector2(x + COL_K, y), str(int(stats["kills"])), 12, UIStyle.TEXT)
			_text_right(Vector2(x + COL_D, y), str(int(stats["deaths"])), 12, UIStyle.TEXT)
			_text_right(Vector2(x + COL_DMG, y), str(int(stats["damage"])), 12, UIStyle.TEXT)
			_text(Vector2(x + COL_STATE, y), state, 11, state_color)
			y += 24
	_text(panel.position + Vector2(20, panel.size.y - 16), "ONE LIFE PER ROUND · NO RESPAWNS", 11, UIStyle.DIM)


func _text(pos: Vector2, text: String, size_px: int, color: Color) -> void:
	draw_string(UIStyle.font(), pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


## Right-aligned to `pos`: draw_string's alignment box starts at its position, so a
## RIGHT-aligned call with a width would push the text past the screen edge.
func _text_right(pos: Vector2, text: String, size_px: int, color: Color) -> void:
	var width := UIStyle.text_width(text, size_px)
	draw_string(UIStyle.font(), pos + Vector2(-width, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, color)


func _text_centered(pos: Vector2, text: String, size_px: int, color: Color) -> void:
	draw_string(UIStyle.font(), pos + Vector2(-400, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 800, size_px, color)
