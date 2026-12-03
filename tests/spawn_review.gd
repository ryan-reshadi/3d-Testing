extends Node
## Spawn review: what the player camera sees from every Foundry spawn, and whether a
## pawn can actually walk out of the bay. The sightline seal is proven by rays in
## `tests/run_tests.gd`; this scene checks the other half — the view and the exit.
##
##   godot --path . res://tests/spawn_review.tscn --resolution 1280x720
##
## Needs a display (do not pass --headless). Never captures the OS cursor.
## Exit code 1 if a spawn point has geometry in the camera, a bay door cannot be walked
## out, or a frame cannot be captured.

const OUT_DIR := "res://artifacts/render/spawn"
## Where the camera should first meet the blast wall, measured from the spawn point.
const WALL_GAP := 5.0
const WALK_TIMEOUT := 5.0

var shots: int = 0
var problems: Array = []
var main: Node


## The local pawn's intent, scripted. It fills the same IntentSource a player's devices
## fill, so the pawn walks through the identical controller, collision and camera path.
class ReviewIntent:
	extends IntentSource

	var pawn: Pawn
	var target := Vector3.ZERO
	var walking := false
	var ads := false

	func _init(p: Pawn) -> void:
		pawn = p

	func update(_delta: float) -> void:
		wish_ads = ads
		wish_sprint = false
		wish_crouch = false
		wish_jump = false
		wish_slide = false
		wish_fire = false
		wish_fire_pressed = false
		wish_reload = false
		wish_ability = -1
		wish_weapon = -1
		wish_ultimate = false
		look_delta = Vector2.ZERO
		move_dir = Vector2.ZERO
		if pawn == null or not walking:
			return
		var to := target - pawn.global_position
		to.y = 0.0
		if to.length() < 0.05:
			return
		var local := to.normalized().rotated(Vector3.UP, -pawn.yaw)
		move_dir = Vector2(local.x, local.z).normalized()


## A bot that stays where it spawned, so the bay is populated the way a round starts.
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
	# No OS cursor capture, no disk settings writes: this is a headless-of-cursor review.
	Settings.allow_capture = false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle(60)
	print("SPAWN_REVIEW driver %s" % RenderingServer.get_video_adapter_name())

	var map := Game.map
	if map == null:
		problems.append("the main scene never built Foundry")
		_finish()
		return

	Game.start_offline("Reviewer")
	Game.local_loadout = Db.default_loadout("vanguard")
	Game.request_deploy(Game.local_loadout)
	await get_tree().physics_frame
	var pawn := Game.local_pawn
	if pawn == null or pawn.camera == null:
		problems.append("no local pawn with a camera after deploy")
		_finish()
		return
	var review := ReviewIntent.new(pawn)
	pawn.intent = review
	# Bots hold the spawn they were given, from the first frame: this review puts one body
	# on every spawn point, and only the human pawn walks.
	for raw in Game.all_pawns():
		var p := raw as Pawn
		if p != pawn:
			p.intent = HoldIntent.new()
	await _wait_phase(Game.Phase.LIVE, 20.0)
	Game.set_ui_open(false)
	await _settle(20)

	_check_one_bot_per_spawn(map, pawn)
	_check_camera_clearance(map)
	await _capture_spawns(map, pawn, review)
	await _walk_out_of_every_bay(map, pawn, review)

	_finish()


func _finish() -> void:
	print("SPAWN_REVIEW shots=%d problems=%d" % [shots, problems.size()])
	for p in problems:
		print("SPAWN_PROBLEM ", p)
	if problems.is_empty():
		print("SPAWN_REVIEW_OK")
	get_tree().quit(1 if not problems.is_empty() or shots < 8 else 0)


# --- start-of-round population ----------------------------------------------

## A round opens with one pawn on each of the four spawn points, so the bay the camera
## reviews is the bay a player actually stands in.
func _check_one_bot_per_spawn(map: Foundry, local_pawn: Pawn) -> void:
	print("[spawns] one pawn per spawn point")
	for team in [0, 1]:
		for i in 4:
			var origin: Vector3 = map.spawn_transform(team, i).origin
			var found := false
			for raw in Game.pawns_of(team):
				var p := raw as Pawn
				if p.global_position.distance_to(origin) < 1.2:
					found = true
					break
			if not found:
				problems.append("team %d spawn %d (%s) has no pawn" % [team, i, str(origin)])
	print("  local pawn at %s, team %d" % [str(local_pawn.global_position), local_pawn.team])


# --- the camera itself -------------------------------------------------------

## The camera must not be born inside the new blast wall or the side pillars, and the
## wall has to be what it sees. Both bays are checked: the north one is the same bay
## rotated, and the sightline test treats them as a pair.
func _check_camera_clearance(map: Foundry) -> void:
	print("[spawns] camera clearance and forward view")
	var space := get_viewport().find_world_3d().direct_space_state
	for team in [0, 1]:
		var side := -1.0 if team == 0 else 1.0
		for i in 4:
			var tr := map.spawn_transform(team, i)
			var eye: Vector3 = tr.origin + Vector3.UP * Pawn.EYE_STAND
			var shape := SphereShape3D.new()
			shape.radius = 0.18
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = shape
			q.transform = Transform3D(Basis.IDENTITY, eye)
			q.collision_mask = Kit.WORLD_LAYER
			var hits := space.intersect_shape(q, 1)
			if not hits.is_empty():
				problems.append("team %d spawn %d puts the camera inside geometry" % [team, i])
			var fwd := PhysicsRayQueryParameters3D.create(eye, eye + Vector3(0, 0, side) * 12.0, Kit.WORLD_LAYER)
			var hit := space.intersect_ray(fwd)
			if hit.is_empty():
				problems.append("team %d spawn %d has no blast wall ahead" % [team, i])
			else:
				var wall_gap: float = eye.distance_to(hit.get("position", Vector3.ZERO))
				# Spawns sit at |z| 27 and 28, and the wall face is at |z| 22.
				var expected: float = absf(tr.origin.z) - 22.0
				print("  team %d spawn %d: wall %.2f m ahead (expected %.1f)" % [team, i, wall_gap, expected])
				if absf(wall_gap - expected) > 0.8:
					problems.append("team %d spawn %d faces %.2f m to the wall, expected %.1f" % [team, i, wall_gap, expected])


# --- what the player sees ----------------------------------------------------

func _capture_spawns(map: Foundry, pawn: Pawn, review: ReviewIntent) -> void:
	print("[spawns] player camera from each spawn")
	for i in 4:
		var tr := map.spawn_transform(0, i)
		_place(pawn, tr.origin, tr.basis.get_euler().y)
		await _settle(24)
		await _shot("spawn%d_hip" % i)
		review.ads = true
		var waited := 0
		while pawn.ads_frac() < 0.97 and waited < 90:
			await get_tree().process_frame
			waited += 1
		await _settle(4)
		print("  spawn %d ADS frac=%.2f fov=%.1f camera_current=%s" % [i, pawn.ads_frac(), pawn.camera.fov, str(pawn.camera.current)])
		await _shot("spawn%d_ads" % i)
		if pawn.ads_frac() < 0.97:
			problems.append("spawn %d never reached full ADS" % i)
		if not pawn.camera.current:
			problems.append("spawn %d has no current player camera" % i)
		_describe_view(pawn, i)
		review.ads = false
		await _settle(12)


## Prints what the camera is pointing at and who is nearby, so a capture can be read
## against the scene state instead of guessed from pixels.
func _describe_view(pawn: Pawn, spawn: int) -> void:
	var space := get_viewport().find_world_3d().direct_space_state
	var cam := pawn.camera
	var from := cam.global_position
	var fwd := -cam.global_transform.basis.z
	var q := PhysicsRayQueryParameters3D.create(from, from + fwd * 60.0, Kit.AIM_MASK)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		print("  spawn %d view: nothing within 60 m" % spawn)
	else:
		print("  spawn %d view: %s at %.1f m, eye y=%.2f" % [spawn, str(hit.get("collider")), from.distance_to(hit.get("position", from)), from.y])
	for raw in Game.all_pawns():
		var p := raw as Pawn
		if p == pawn:
			continue
		var flat := p.global_position - pawn.global_position
		flat.y = 0.0
		if flat.length() < 22.0:
			print("    nearby: T%d %-8s %.1f m, %.0f deg off axis" % [p.team, p.display_name, flat.length(), rad_to_deg(atan2(flat.x, -flat.z)) if flat.length() > 0.05 else 0.0])


# --- the exit, with bodies in the bay ---------------------------------------

## Walk the local pawn out of the bay through a corner door, one spawn at a time, with
## the other pawns standing where they spawned. Any stall longer than a waypoint's
## budget is a snag on the bay geometry.
func _walk_out_of_every_bay(map: Foundry, pawn: Pawn, review: ReviewIntent) -> void:
	print("[spawns] walking out of each bay")
	for i in 4:
		var origin: Vector3 = map.spawn_transform(0, i).origin
		var door_x := 11.0 if origin.x >= 0.0 else -11.0
		var turn := 1.0 if door_x > 0.0 else -1.0
		var route: Array = [
			Vector3(origin.x, 0.0, 23.2),                   # forward, up to the wall
			Vector3(door_x, 0.0, 23.2),                     # along the wall to the corner door
			Vector3(door_x, 0.0, 20.0),                     # through the doorway
			Vector3(door_x - turn * 3.0, 0.0, 17.5),        # clear of the bay, on the floor
		]
		_place(pawn, origin, 0.0)
		review.walking = true
		var t0 := Time.get_ticks_msec()
		var route_ok := true
		for point in route:
			review.target = point
			var reached := await _walk_to(pawn, point)
			if not reached:
				route_ok = false
				problems.append("spawn %d could not reach %s (stuck at %s)" % [i, str(point), str(pawn.global_position.snapped(Vector3(0.1, 0.1, 0.1)))])
				break
		review.walking = false
		await _settle(4)
		var elapsed := (Time.get_ticks_msec() - t0) / 1000.0
		var end: Vector3 = pawn.global_position
		var outside: bool = absf(end.z) < 20.0 and absf(end.x) < 13.0
		print("  spawn %d -> %s in %.1f s, inside_bay=%s" % [i, str(end.snapped(Vector3(0.1, 0.1, 0.1))), elapsed, str(not outside)])
		if route_ok and not outside:
			problems.append("spawn %d walked the route but ended at %s, still in the bay" % [i, str(end)])


## Drives the pawn toward a point on the physics clock; false if it did not arrive.
func _walk_to(pawn: Pawn, point: Vector3) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + WALK_TIMEOUT
	while Time.get_ticks_msec() / 1000.0 < until:
		var flat := point - pawn.global_position
		flat.y = 0.0
		pawn.yaw = atan2(-flat.x, -flat.z)
		if flat.length() < 0.7:
			return true
		await get_tree().physics_frame
	var left := point - pawn.global_position
	left.y = 0.0
	return left.length() < 0.9


func _place(pawn: Pawn, origin: Vector3, yaw: float) -> void:
	pawn.global_position = origin + Vector3(0, 0.05, 0)
	pawn.velocity = Vector3.ZERO
	pawn.yaw = yaw
	pawn.pitch = 0.0


# --- plumbing ----------------------------------------------------------------

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		problems.append("empty capture for %s" % name)
		return
	var path := ProjectSettings.globalize_path("%s/%s.png" % [OUT_DIR, name])
	var err := img.save_png(path)
	if err != OK:
		problems.append("capture %s failed: %s" % [name, error_string(err)])
		return
	shots += 1
	print("SPAWN_SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false
