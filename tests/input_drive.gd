extends Node
## Scene-level proof of the human control path.
##
## Loads the shipping main scene, spawns the local pawn, then drives it with
## synthetic InputEvents (InputEventKey / InputEventMouseMotion / InputEventMouseButton)
## and asserts what a player would see: translation, sprint/crouch/slide speeds,
## slide-but-not-ADS, jump, ammo consumption, ADS FOV/zoom/speed/reticle, Esc.
##
##   godot --headless --path . res://tests/input_drive.tscn
##
## Exits 1 on any failure.

const MAIN_SCENE := "res://scenes/main.tscn"

# Ranger: 5.5 walk, 7.2 sprint, 2.6 crouch, speed multiplier 1.1.
const WALK := 5.5 * 1.1
const SPRINT := 7.2 * 1.1
const CROUCH := 2.6 * 1.1

var checks: int = 0
var failures: Array[String] = []

var main: Node
var pawn: Pawn
var hud: Control


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Scripted motion events must be delivered once, not re-flushed every render
	# frame of an uncapped headless loop.
	Input.use_accumulated_input = false
	if "--no-capture" in OS.get_cmdline_user_args():
		# Keep the OS pointer free when the harness runs with a real window.
		Settings.allow_capture = false
	await get_tree().process_frame
	print("=== NULL SECTOR input drive ===")

	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	await _frames(4)

	check(main.menu.visible, "main scene boots to the menu")
	check(Game.phase == Game.Phase.MENU, "phase starts at MENU")

	Game.start_offline("Tester")
	Game.local_loadout = Db.default_loadout("ranger")
	await _frames(3)
	check(Game.phase == Game.Phase.LOADOUT, "offline start enters LOADOUT")
	check(main.loadout.visible, "loadout panel is visible during LOADOUT")

	Game.request_deploy(Game.local_loadout)
	await _wait_phase(Game.Phase.LIVE, 12.0)
	check(Game.phase == Game.Phase.LIVE, "round reaches LIVE after deploy")
	pawn = Game.local_pawn
	if pawn == null:
		check(false, "the local player has a pawn")
		return _finish()
	hud = main.hud
	check(pawn != null, "the local player has a pawn")
	check(hud != null, "the HUD exists on the live pawn")

	# Bots get their physics switched off and the pawn a large armour buffer, so a
	# stray enemy shot cannot end the round halfway through the assertions.
	for enemy in Game.enemies_of(pawn.team):
		enemy.set_physics_process(false)
		enemy.visible = false
	pawn.health.bonus_cap = 100000.0
	pawn.health.bonus = 100000.0

	await _frames(3)
	check(Settings.is_mouse_captured(), "mouse is captured once the round is live")
	check(pawn.camera.current, "the pawn camera is the active view")
	check(hud.visible, "HUD is visible during the round")

	# --- look ---------------------------------------------------------------
	var yaw0 := pawn.yaw
	var mouse_dx := 240.0
	_mouse_motion(Vector2(mouse_dx, 0))
	await _physics(3)
	var dyaw := pawn.yaw - yaw0
	# Sensitivity is radians per screen pixel, independent of window size.
	var expected := -mouse_dx * Settings.sensitivity * (pawn.camera.fov / maxf(1.0, Settings.fov_base))
	check(absf(dyaw - expected) < 0.06, "mouse motion turns the view by the configured sensitivity (%.3f rad, expected %.3f)" % [dyaw, expected])

	# --- walk in the look direction -----------------------------------------
	_place(Vector3(-20.0, 0.4, 12.0), 0.0)
	var start := pawn.global_position
	_key(KEY_W, true)
	await _physics(40)
	var moved := pawn.global_position - start
	moved.y = 0.0
	var forward := -pawn.camera.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	check(moved.dot(forward) > 0.8, "W translates the pawn along the look direction (%.2f m)" % moved.dot(forward))
	var walk_speed := _flat_speed()
	check(absf(walk_speed - WALK) < 0.7, "walk speed ~%.2f m/s (got %.2f)" % [WALK, walk_speed])

	# --- sprint ---------------------------------------------------------------
	_key(KEY_SHIFT, true)
	await _physics(40)
	var sprint_speed := _flat_speed()
	check(absf(sprint_speed - SPRINT) < 0.8, "sprint speed ~%.2f m/s (got %.2f)" % [SPRINT, sprint_speed])
	check(pawn.is_sprinting(), "pawn reports sprinting")

	# --- crouch ---------------------------------------------------------------
	_key(KEY_SHIFT, false)
	_key(KEY_CTRL, true)
	await _physics(40)
	var crouch_speed := _flat_speed()
	check(absf(crouch_speed - CROUCH) < 0.6, "crouch speed ~%.2f m/s (got %.2f)" % [CROUCH, crouch_speed])
	check(pawn.crouch_frac > 0.7, "crouch lowers the stance (%.2f)" % pawn.crouch_frac)
	_key(KEY_CTRL, false)
	await _physics(20)

	# --- slide: momentum burst, camera roll, no ADS ---------------------------
	_place(Vector3(-20.0, 0.4, 18.0), 0.0)
	_key(KEY_W, true)
	await _wait_live()
	_key(KEY_SHIFT, true)
	await _physics(35)
	var pre_slide := _flat_speed()
	_key(KEY_C, true)
	await _physics(3)
	check(pawn.is_sliding(), "C starts a slide out of a sprint")
	var slide_speed := _flat_speed()
	check(slide_speed > pre_slide + 0.8, "slide bursts past sprint speed (%.2f vs %.2f)" % [slide_speed, pre_slide])
	await _physics(6)
	check(pawn.camera.rotation.z < deg_to_rad(-1.0), "slide rolls the camera (%.1f deg)" % rad_to_deg(pawn.camera.rotation.z))
	_mouse_button(MOUSE_BUTTON_RIGHT, true)
	await _physics(8)
	check(pawn.ads_frac() < 0.05, "ADS is blocked mid-slide (ads=%.2f)" % pawn.ads_frac())
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	_key(KEY_C, false)
	await _physics(50)
	check(not pawn.is_sliding(), "the slide ends on its own")
	check(absf(pawn.camera.rotation.z) < deg_to_rad(1.0), "camera roll settles after the slide")

	# --- jump -----------------------------------------------------------------
	await _wait_live()
	_key(KEY_SHIFT, false)
	await _physics(15)
	var ground_y := pawn.global_position.y
	check(pawn.is_on_floor(), "pawn is on the floor before jumping")
	_key(KEY_SPACE, true)
	await _physics(3)
	check(pawn.velocity.y > 1.0, "space produces upward velocity (%.2f)" % pawn.velocity.y)
	_key(KEY_SPACE, false)
	await _physics(8)
	check(pawn.global_position.y > ground_y + 0.05, "pawn leaves the floor (%.2f m up)" % (pawn.global_position.y - ground_y))
	await _physics(70)
	check(pawn.is_on_floor(), "pawn lands again")

	# --- fire -----------------------------------------------------------------
	_key(KEY_W, false)
	await _physics(15)
	var ammo0: int = pawn.weapon.ammo
	_mouse_button(MOUSE_BUTTON_LEFT, true)
	await _physics(12)
	_mouse_button(MOUSE_BUTTON_LEFT, false)
	await _physics(2)
	check(pawn.weapon.ammo < ammo0, "LMB consumes ammo (%d -> %d)" % [ammo0, pawn.weapon.ammo])

	# --- reload ---------------------------------------------------------------
	_key(KEY_R, true)
	await _physics(2)
	_key(KEY_R, false)
	# The press is latched and acted on by the weapon's next unfrozen frame; a round can
	# flip into its freeze right between the press and the read, so poll a few frames
	# instead of sampling one instant.
	for i in 30:
		if pawn.weapon.reloading:
			break
		await get_tree().physics_frame
	if not pawn.weapon.reloading:
		print("RELOAD_DEBUG ammo=%d reserve=%d alive=%s frozen=%s phase=%d ui_block=%s intent=%s wish=%s cooldown=%.2f" % [
			pawn.weapon.ammo, pawn.weapon.reserve, str(pawn.is_alive), str(Game.is_frozen()), Game.phase,
			str(Game.ui_blocks_gameplay), pawn.intent.get_class(), str(pawn.intent.wish_reload), pawn.weapon.cooldown])
	check(pawn.weapon.reloading, "R starts a reload")
	await _physics(150)
	check(not pawn.weapon.reloading, "the reload finishes")
	check(pawn.weapon.ammo == pawn.weapon.stats.mag_size, "reload refills the magazine (%d/%d)" % [pawn.weapon.ammo, pawn.weapon.stats.mag_size])

	# --- weapon swap -----------------------------------------------------------
	# 2 draws the secondary and X cycles back, through HumanIntent's weapon wishes
	# into Pawn.equip: the swap locks fire and ADS for 0.35 s and each gun keeps its
	# own magazine while it is holstered.
	await _wait_live()
	var primary_ammo: int = pawn.weapons[0].ammo
	_key(KEY_2, true)
	await _physics(3)
	_key(KEY_2, false)
	await _physics(2)
	check(pawn.active_weapon_index == 1, "2 draws the secondary (index=%d)" % pawn.active_weapon_index)
	check(pawn.stats == pawn.stats_secondary, "the secondary becomes the active stats")
	check(pawn.weapon == pawn.weapons[1], "the secondary becomes the active weapon")
	check(pawn.swap_lock > 0.0, "drawing a weapon locks it briefly")
	var secondary_ammo: int = pawn.weapon.ammo
	_mouse_button(MOUSE_BUTTON_LEFT, true)
	await _physics(2)
	_mouse_button(MOUSE_BUTTON_LEFT, false)
	check(pawn.weapon.ammo == secondary_ammo, "the swap lockout blocks fire")
	_mouse_button(MOUSE_BUTTON_RIGHT, true)
	await _physics(2)
	check(pawn.ads_frac() < 0.05, "the swap lockout blocks ADS (ads=%.2f)" % pawn.ads_frac())
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	await _physics(30)
	_key(KEY_X, true)
	await _physics(2)
	_key(KEY_X, false)
	await _physics(3)
	check(pawn.active_weapon_index == 0, "X cycles back to the primary")
	check(pawn.stats == pawn.stats_primary, "the primary becomes the active stats again")
	check(pawn.weapons[0].ammo == primary_ammo, "the holstered primary kept its magazine (%d -> %d)" % [primary_ammo, pawn.weapons[0].ammo])
	await _physics(25)

	# --- ADS: FOV, optic zoom, speed, reticle ----------------------------------
	var hip_fov := pawn.camera.fov
	check(hud.crosshair_visible(), "crosshair is drawn while hip-firing")
	_mouse_button(MOUSE_BUTTON_RIGHT, true)
	await _physics(40)
	check(pawn.ads_frac() > 0.85, "ADS completes (%.2f)" % pawn.ads_frac())
	check(absf(pawn.camera.fov - hip_fov) > 8.0, "ADS narrows the FOV (%.1f -> %.1f)" % [hip_fov, pawn.camera.fov])
	check(pawn.camera.fov < 55.0, "ADS FOV is below the 55 degree floor (%.1f)" % pawn.camera.fov)
	check(pawn.camera.fov < Settings.fov_base / 1.3, "optic zoom is applied (%.1f deg at %.1fx)" % [pawn.camera.fov, Settings.fov_base / maxf(1.0, pawn.camera.fov)])
	check(not hud.crosshair_visible(), "crosshair hides behind the optic while aiming")

	# Rounds can end under this harness (bots wipe a team), and the deploy freeze would
	# read as "no movement". Wait for a live round before measuring anything timed.
	await _wait_live()
	_key(KEY_W, true)
	await _physics(45)
	var ads_speed := _flat_speed()
	if absf(ads_speed - WALK * 0.55) >= 0.6:
		print("ADS_SPEED_DEBUG alive=%s frozen=%s phase=%d hp=%.0f ads=%.2f vel=%s pos=%s" % [
			str(pawn.is_alive), str(Game.is_frozen()), Game.phase, pawn.health.hp, pawn.ads_frac(),
			str(pawn.velocity), str(pawn.global_position)])
	check(absf(ads_speed - WALK * 0.55) < 0.6, "ADS move speed is 0.55x walk (%.2f, expected %.2f)" % [ads_speed, WALK * 0.55])
	_key(KEY_W, false)
	_mouse_button(MOUSE_BUTTON_RIGHT, false)
	await _physics(30)
	check(hud.crosshair_visible(), "crosshair returns after leaving ADS")
	check(absf(pawn.camera.fov - hip_fov) < 3.0, "FOV returns to hip fire (%.1f)" % pawn.camera.fov)

	# --- Esc: pause, release the cursor, stop input, resume -------------------
	_key(KEY_ESCAPE, true)
	await _frames(4)
	_key(KEY_ESCAPE, false)
	await _frames(3)
	check(get_tree().paused, "Esc pauses the match")
	check(not Settings.is_mouse_captured(), "Esc releases the mouse")
	check(Game.ui_blocks_gameplay, "pause blocks gameplay input")
	check(main.overlays.visible, "pause overlay is shown")

	var paused_at := pawn.global_position
	_key(KEY_W, true)
	await _frames(25)
	_key(KEY_W, false)
	check(pawn.global_position.distance_to(paused_at) < 0.05, "a paused pawn does not move (%.3f m)" % pawn.global_position.distance_to(paused_at))

	_key(KEY_ESCAPE, true)
	await _frames(5)
	_key(KEY_ESCAPE, false)
	await _frames(4)
	check(not get_tree().paused, "Esc resumes the match")
	check(Settings.is_mouse_captured(), "mouse is recaptured on resume")
	check(not Game.ui_blocks_gameplay, "gameplay input is unblocked on resume")

	await _wait_live()
	_place(Vector3(-20.0, 0.4, 18.0), 0.0)
	var resumed_at := pawn.global_position
	_key(KEY_W, true)
	await _physics(25)
	_key(KEY_W, false)
	check(pawn.global_position.distance_to(resumed_at) > 0.3, "pawn moves again after resume (%.2f m)" % pawn.global_position.distance_to(resumed_at))

	_finish()


# --- input events -------------------------------------------------------------

func _key(code: Key, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _mouse_button(button: MouseButton, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.position = Vector2(640, 360)
	Input.parse_input_event(ev)


func _mouse_motion(relative: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.relative = relative
	# OS events carry screen_relative; the pawn reads that for size-independent look.
	ev.screen_relative = relative
	ev.position = Vector2(640, 360)
	Input.parse_input_event(ev)


# --- helpers ------------------------------------------------------------------

func _place(pos: Vector3, yaw: float) -> void:
	pawn.global_position = pos
	pawn.velocity = Vector3.ZERO
	pawn.yaw = yaw
	pawn.pitch = 0.0


func _flat_speed() -> float:
	return Vector2(pawn.velocity.x, pawn.velocity.z).length()


## Every measured frame is a live, unfrozen frame: bots can wipe a team mid-check, and
## a deploy freeze would otherwise be read as the input or the weapon being broken.
func _physics(n: int) -> void:
	for i in n:
		while not (Game.is_live() and not Game.is_frozen()):
			await get_tree().physics_frame
		await get_tree().physics_frame


## Waits for a live, unfrozen round, so a phase change cannot be read as broken input.
func _wait_live(timeout: float = 25.0) -> void:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		if Game.is_live() and not Game.is_frozen():
			return
		await get_tree().physics_frame


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false


func check(cond: bool, msg: String) -> void:
	checks += 1
	if cond:
		print("  ok   %s" % msg)
	else:
		failures.append(msg)
		print("  FAIL %s" % msg)


func _finish() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "crouch", "slide", "jump", "fire", "ads", "reload"]:
		if InputMap.has_action(action):
			Input.action_release(action)
	print("--- %d checks, %d failures ---" % [checks, failures.size()])
	if failures.is_empty():
		print("INPUT_DRIVE_OK")
	else:
		print("INPUT_DRIVE_FAIL")
	get_tree().quit(1 if not failures.is_empty() else 0)
