extends Node
## Scratch harness: drives the real game scene into a live round and captures the HUD's ping
## markers — the callout ahead of the player, an enemy callout, the edge-clamped variant for a
## point behind the camera, and the radar ring — then measures that they were actually drawn.

const MAIN_SCENE := "res://scenes/main.tscn"
const OUT_DIR := "res://scratch/shots"

var main: Node
var checks := 0
var fails: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.use_accumulated_input = false
	Settings.allow_capture = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	print("=== PING HUD capture ===")
	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	await _frames(20)

	Game.leave_to_menu("")
	await _frames(4)
	var lo := Db.default_loadout("vanguard")
	Game.local_loadout = lo
	Game.start_offline("PingShot")
	Game.request_deploy(lo)
	if not await _wait_phase(Game.Phase.LIVE, 15.0):
		print("PING_SHOT_FAIL round never reached LIVE")
		get_tree().quit(1)
		return

	var pawn := Game.local_pawn
	if pawn == null:
		print("PING_SHOT_FAIL no local pawn")
		get_tree().quit(1)
		return
	# The capture is of the HUD, so the fight is held still: enemies stop simulating and go
	# home, the player cannot be shot, and the squad keeps its stations.
	for e in Game.enemies_of(pawn.team):
		e.set_physics_process(false)
		e.visible = false
		e.global_position = Game.spawn_position_for(e.team)
	pawn.health.bonus_cap = 100000.0
	pawn.health.bonus = 100000.0
	pawn.intent.move_dir = Vector2.ZERO
	pawn.yaw = deg_to_rad(-30.0)
	pawn.pitch = -0.02
	pawn.rotation.y = pawn.yaw
	await _frames(30)

	var mate := _teammate(pawn)
	if mate == null:
		print("PING_SHOT_FAIL no teammate to place the call")
		get_tree().quit(1)
		return

	var forward := -pawn.global_transform.basis.z
	var flat := Vector3(forward.x, 0.0, forward.z).normalized()

	# 1. A teammate's ground callout ahead of the player, in the open, within view.
	Pings.clear()
	var ahead := pawn.global_position + flat * 24.0
	var placed := Game.place_ping(pawn.team, mate.slot, mate.display_name, ahead, -1, false)
	check(placed, "a ground callout is placed")
	await _frames(4)
	await _shot("ping_ahead")
	_measure_marker(pawn, ahead, "ahead")

	# 2. An enemy callout: names the body, so it reads as ENEMY rather than RALLY.
	Pings.clear()
	var foe := _enemy(pawn)
	if foe != null:
		foe.global_position = pawn.global_position + flat * 20.0 + Vector3(3.0, 0.0, 0.0)
		var enemy_call := Game.place_ping(pawn.team, mate.slot, mate.display_name, foe.global_position, foe.slot, false)
		checks += 1
		check(enemy_call, "an enemy callout is placed")
		await _frames(4)
		await _shot("ping_enemy")
		_measure_marker(pawn, foe.global_position, "enemy")

	# 3. A callout behind the player: the marker has to pin to the frame's edge instead.
	Pings.clear()
	var behind := pawn.global_position - flat * 16.0
	Game.place_ping(pawn.team, mate.slot, mate.display_name, behind, -1, false)
	await _frames(4)
	var cam := pawn.camera as Camera3D
	check(cam != null and cam.is_position_behind(behind + Vector3.UP * 1.9), "the third callout is behind the camera")
	await _shot("ping_behind")
	var edge: Vector2 = main.hud.ping_screen_pos(cam.unproject_position(behind + Vector3.UP * 1.9), main.hud.size, true)
	_measure_marker(pawn, behind, "behind", edge)
	# The HUD lays itself out at the project's design size and the window scales it, so the
	# pin's own bounds are HUD coordinates: the clamp promises to leave the bottom strip alone.
	check(edge.y <= main.hud.size.y - 90.0, "the pinned callout stays clear of the ability bar (y=%.0f of %.0f)" % [edge.y, main.hud.size.y])

	# 4. The radar ring, measured on its own: hidden, then drawn, diffed around the ring.
	Pings.clear()
	await _frames(3)
	await RenderingServer.frame_post_draw
	var clean := get_viewport().get_texture().get_image()
	Game.place_ping(pawn.team, mate.slot, mate.display_name, pawn.global_position + flat * 18.0, -1, false)
	await _frames(3)
	await RenderingServer.frame_post_draw
	var ringed := get_viewport().get_texture().get_image()
	# The radar sits in the top-right corner whatever the HUD's own coordinates are, so the
	# diff is taken from the frame's right-hand strip rather than from a projected point.
	var w := float(ringed.get_width())
	var lit := _diff_pixels(clean, ringed, Rect2(w - 300.0, 80.0, 290.0, 240.0))
	check(lit > 40, "the radar ring is drawn (%d changed pixels around the radar)" % lit)
	print("PING_SHOT RADAR_changed=%d" % lit)
	await _shot("ping_radar")

	print("--- %d checks, %d failures ---" % [checks, fails.size()])
	for f in fails:
		print("PING_SHOT_FAIL ", f)
	print("PING_SHOT_OK" if fails.is_empty() else "PING_SHOT_NOT_OK")
	get_tree().quit(0 if fails.is_empty() else 1)


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		fails.append(msg)
		print("  FAIL: ", msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_phase(want: int, seconds: float) -> bool:
	var waited := 0.0
	while Game.phase != want and waited < seconds:
		await get_tree().process_frame
		waited += get_process_delta_time()
	return Game.phase == want


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		fails.append("%s: empty frame" % name)
		return
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name])
	img.save_png(path)
	print("PING_SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])


## Projects the marker's point the way the HUD does and counts the marker's own pixels there,
## so "the diamond is on screen" is measured rather than assumed.
func _measure_marker(pawn: Pawn, point: Vector3, tag: String, forced: Vector2 = Vector2.ZERO) -> void:
	var cam := pawn.camera as Camera3D
	var at := forced
	if at == Vector2.ZERO:
		at = cam.unproject_position(point + Vector3.UP * 1.9)
	var img := get_viewport().get_texture().get_image()
	var k := Vector2(img.get_width(), img.get_height()) / get_viewport().get_visible_rect().size
	var centre := at * k
	var lit := 0
	var half := 26
	for x in range(int(centre.x) - half, int(centre.x) + half):
		for y in range(int(centre.y) - half, int(centre.y) + half):
			if x < 0 or y < 0 or x >= img.get_width() or y >= img.get_height():
				continue
			var c := img.get_pixel(x, y)
			# The marker is drawn in team cyan or warm red; the arena is grey-green.
			var cyan := c.b > c.g + 0.10 and c.b > c.r + 0.20
			var warm := c.r > c.g + 0.20 and c.r > c.b + 0.20
			if cyan or warm:
				lit += 1
	print("PING_SHOT MARKER %s at=(%.0f,%.0f) lit_pixels=%d" % [tag, centre.x, centre.y, lit])
	check(lit > 30, "the %s callout is drawn on the HUD (%d marker pixels)" % [tag, lit])


func _diff_pixels(a: Image, b: Image, rect: Rect2) -> int:
	var n := 0
	for x in range(int(rect.position.x), int(rect.position.x + rect.size.x)):
		for y in range(int(rect.position.y), int(rect.position.y + rect.size.y)):
			if x < 0 or y < 0 or x >= a.get_width() or y >= a.get_height():
				continue
			var ca := a.get_pixel(x, y)
			var cb := b.get_pixel(x, y)
			if absf(ca.r - cb.r) + absf(ca.g - cb.g) + absf(ca.b - cb.b) > 0.12:
				n += 1
	return n


func _radar_centre(hud: Control) -> Vector2:
	return Vector2(hud.size.x - 116, 196)


func _teammate(pawn: Pawn) -> Pawn:
	for raw in Game.pawns_of(pawn.team):
		var p := raw as Pawn
		if p != null and p != pawn and p.is_alive:
			return p
	return null


func _enemy(pawn: Pawn) -> Pawn:
	for raw in Game.enemies_of(pawn.team):
		var p := raw as Pawn
		if p != null and p.is_alive:
			return p
	return null
