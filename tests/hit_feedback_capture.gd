extends Node
## Hit feedback capture: fires real shots through `Game.request_shot` at a real pawn and
## photographs the frame, so the hitmarker and the floating damage number are seen rather
## than assumed. Body hit, headshot, kill — white, yellow, red.
##
##   godot --path . res://tests/hit_feedback_capture.tscn --resolution 1280x720
##
## Needs a display (do not pass --headless). Never captures the OS cursor.
## Writes artifacts/render/hit_body.png, hit_headshot.png, hit_kill.png.
## Exit code 1 if a frame is missing, a marker is the wrong colour, or no number appears.

const OUT_DIR := "res://artifacts/render"
const HOLD := 4.0
## How far off the aim line the body shot is aimed, so the impact point (and its number)
## sits beside the crosshair instead of under the marker being measured.
const OFF_AXIS := 0.26

var main: Node
var shots: int = 0
var problems: Array = []


## Every other pawn stands still and stops shooting: this capture is about feedback, not
## about a bot deciding to walk into the frame.
class HoldIntent:
	extends IntentSource

	func update(_delta: float) -> void:
		move_dir = Vector2.ZERO
		wish_sprint = false
		wish_crouch = false
		wish_jump = false
		wish_slide = false
		wish_fire = false
		wish_fire_pressed = false
		wish_ads = false
		wish_reload = false
		wish_ability = -1
		wish_weapon = -1
		wish_ultimate = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.allow_capture = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle(50)
	print("HIT_FEEDBACK driver %s" % RenderingServer.get_video_adapter_name())

	Game.start_offline("Feedback")
	Game.local_loadout = Db.default_loadout("ranger")
	Game.request_deploy(Game.local_loadout)
	await get_tree().physics_frame
	var pawn := Game.local_pawn
	if pawn == null or pawn.camera == null:
		problems.append("no local pawn with a camera after deploy")
		_finish()
		return
	for raw in Game.all_pawns():
		var p := raw as Pawn
		if p != pawn:
			p.intent = HoldIntent.new()
			p.set_physics_process(false)
	await _wait_phase(Game.Phase.LIVE, 20.0)
	Game.set_ui_open(false)
	pawn.intent = HoldIntent.new()
	await _settle(10)

	var victim := _victim_of(pawn)
	if victim == null:
		problems.append("no enemy pawn to shoot")
		_finish()
		return
	_place_in_front(pawn, victim)
	await _settle(20)

	# A body hit: white marker and white number.
	await _try_shot(pawn, victim, false, "hit_body")
	await _settle(60)
	# A headshot: yellow.
	await _try_shot(pawn, victim, true, "hit_headshot")
	await _settle(60)
	# The finishing hit: red.
	victim.health.hp = 4.0
	await _try_shot(pawn, victim, false, "hit_kill")
	if victim.is_alive:
		problems.append("the finishing shot did not kill: no red marker was shown")
	_finish()


## The nearest enemy, which this capture lines up in front of the player.
func _victim_of(pawn: Pawn) -> Pawn:
	for raw in Game.enemies_of(pawn.team):
		var p := raw as Pawn
		if p != null and p.is_alive:
			return p
	return null


## Stands the victim on the floor in front of the player, facing them, inside the bay so
## the blast wall makes a legible backdrop for the numbers.
func _place_in_front(pawn: Pawn, victim: Pawn) -> void:
	var fwd := -pawn.camera.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	victim.global_position = pawn.global_position + fwd * HOLD
	victim.yaw = pawn.yaw + PI
	victim.rotation.y = victim.yaw
	victim.health.hp = victim.health.max_hp


func _try_shot(pawn: Pawn, victim: Pawn, head: bool, shot_name: String) -> void:
	var aim: Vector3 = victim.get_head_position() if head else victim.get_chest_position()
	if not head:
		# Off the aim line by a shoulder's width: the number then lands beside the
		# crosshair, where a player reads it, instead of under the marker.
		var right := pawn.camera.global_transform.basis.x.normalized()
		aim += right * OFF_AXIS
	Game.request_shot(pawn, pawn.get_eye_position(), (aim - pawn.get_eye_position()).normalized())
	await _settle(3)
	_check_marker(head, shot_name)
	await _shot(shot_name)


func _check_marker(head: bool, shot_name: String) -> void:
	var hud = main.hud
	if hud == null:
		problems.append("%s: no HUD to draw the marker" % shot_name)
		return
	var killed: bool = hud._hitmarker_kill
	var head_flag: bool = hud._hitmarker_head
	print("HIT %s killed=%s head=%s timer=%.2f" % [shot_name, str(killed), str(head_flag), float(hud._hitmarker)])
	if float(hud._hitmarker) <= 0.0:
		problems.append("%s: no hitmarker on the firing frame" % shot_name)
	if killed != (shot_name == "hit_kill"):
		problems.append("%s: kill flag is %s" % [shot_name, str(killed)])
	if head and not killed and not head_flag:
		problems.append("%s: a headshot must light the head marker" % shot_name)
	if not head and not killed and head_flag:
		problems.append("%s: a body hit must not light the head marker" % shot_name)
	var number := _last_number()
	if number == null:
		problems.append("%s: no damage number appeared" % shot_name)
		return
	var want := DamageNumber.color_for(head, killed)
	print("NUMBER %s text=%s colour=%s" % [shot_name, number.text, str(number.modulate)])
	if not number.modulate.is_equal_approx(want):
		problems.append("%s: number colour %s, expected %s" % [shot_name, str(number.modulate), str(want)])
	if int(number.text) <= 0:
		problems.append("%s: the number does not state damage (%s)" % [shot_name, number.text])


## The most recent number spawned under the effects root, or null.
func _last_number() -> Label3D:
	var found: Label3D = null
	var root: Node = Game.effects_root
	if root == null:
		return null
	for child in root.get_children():
		if child is Label3D:
			found = child
	return found


func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		problems.append("%s: empty frame" % shot_name)
		return
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, shot_name])
	var err := img.save_png(path)
	if err != OK:
		problems.append("%s: save failed %s" % [shot_name, error_string(err)])
		return
	shots += 1
	var centre := Vector2(img.get_width(), img.get_height()) * 0.5
	print("HIT_SHOT %s %dx%d marker_pixel=%s" % [path, img.get_width(), img.get_height(), str(_marker_pixel(img, centre))])
	_marker_hue(img, centre, shot_name)


## Brightest pixel on the marker's diagonals (its arms live at +-6..12 px), which is what
## the eye sees as the marker colour. The crosshair's own arms are horizontal and
## vertical, so the diagonals hold the marker and nothing else.
func _marker_pixel(img: Image, centre: Vector2) -> Color:
	var best := Color(0, 0, 0, 0)
	var best_lum := -1.0
	for d in range(5, 14):
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				var p := centre + Vector2(sx * d, sy * d)
				var x := int(clampf(p.x, 0.0, img.get_width() - 1.0))
				var y := int(clampf(p.y, 0.0, img.get_height() - 1.0))
				var c := img.get_pixel(x, y)
				if c.get_luminance() > best_lum:
					best_lum = c.get_luminance()
					best = c
	return best


## The drawn colour has to match the state, or the marker would be lit in the right
## variable and the wrong colour on screen.
func _marker_hue(img: Image, centre: Vector2, shot_name: String) -> void:
	var c := _marker_pixel(img, centre)
	print("MARKER_PIXEL %s %s" % [shot_name, str(c)])
	if shot_name == "hit_body":
		if minf(c.r, minf(c.g, c.b)) < 0.55:
			problems.append("hit_body: the marker is not white on screen (%s)" % str(c))
		return
	# Yellow and red both keep blue well below red; white does not.
	if c.b > c.r * 0.92:
		problems.append("%s: the marker is not warm-coloured on screen (%s)" % [shot_name, str(c)])
	if shot_name == "hit_kill" and c.g > c.r * 0.9:
		problems.append("hit_kill: the kill marker is not red (%s)" % str(c))


func _settle(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false


func _finish() -> void:
	print("HIT_FEEDBACK shots=%d problems=%d" % [shots, problems.size()])
	for p in problems:
		print("HIT_PROBLEM ", p)
	if problems.is_empty() and shots >= 3:
		print("HIT_FEEDBACK_OK")
	get_tree().quit(1 if not problems.is_empty() or shots < 3 else 0)
