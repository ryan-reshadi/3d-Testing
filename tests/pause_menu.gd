extends Node
## The escape menu is the only way out of a match, so it is driven here the way a player
## drives it: a real Escape key event, then a real mouse motion, press and release at each
## button's on-screen centre through the viewport's GUI hit-testing. Emitting `pressed`
## directly would prove nothing about a button a player cannot click.
##
##   godot --path . res://tests/pause_menu.tscn --resolution 1280x720 --position -4000,-4000
##
## Needs a display (the GUI hit-test is real geometry); never captures the OS cursor.

var main: Node
var checks: int = 0
var failures: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Settings.allow_capture = false

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle(50)

	# A live match, deployed through the game's own request path.
	Game.start_offline("Operator")
	Game.local_loadout = Db.default_loadout("ranger")
	await _settle(10)
	Game.request_deploy(Game.local_loadout)
	var live := await _wait_phase(Game.Phase.LIVE, 20.0)
	check(live, "the match reaches LIVE before pausing")
	await _settle(6)

	# --- Escape opens the panel ------------------------------------------------
	await _key(KEY_ESCAPE)
	await _settle(4)
	check(get_tree().paused, "Escape pauses the tree")
	check(main.overlays.visible, "Escape shows the escape menu")
	check(not Settings.is_mouse_captured(), "the pause releases the pointer")

	# --- RESUME ---------------------------------------------------------------
	var resume := _button(main.overlays, "RESUME")
	if _require(resume, "the escape menu has a RESUME button"):
		# No invisible layer may sit over the panel: with one, the pointer hovers the
		# cover instead of the button and the click below never reaches it.
		await _hover(resume.get_global_rect().get_center())
		check(get_viewport().gui_get_hovered_control() == resume,
			"nothing covers the RESUME button (pointer hovers %s)" % _hovered_name())
		# A click far from every button must change nothing: it proves the click below
		# reaches the button through hit-testing instead of being caught by a stray
		# full-screen control.
		await _click(Vector2(40, 40))
		await _settle(3)
		check(get_tree().paused and main.overlays.visible, "a click on empty screen leaves the menu open")

		await _click(resume.get_global_rect().get_center())
		await _settle(4)
		check(not get_tree().paused, "clicking RESUME unpauses the match")
		check(not main.overlays.visible, "clicking RESUME closes the escape menu")
		check(not Game.ui_blocks_gameplay, "clicking RESUME hands control back to the pawn")
		check(Settings.is_mouse_captured(), "clicking RESUME captures the pointer again")

	# --- ABANDON MATCH --------------------------------------------------------
	await _key(KEY_ESCAPE)
	await _settle(4)
	check(get_tree().paused, "Escape pauses again for the abandon test")
	var abandon := _button(main.overlays, "ABANDON MATCH")
	if _require(abandon, "the escape menu has an ABANDON MATCH button"):
		await _hover(abandon.get_global_rect().get_center())
		check(get_viewport().gui_get_hovered_control() == abandon,
			"nothing covers the ABANDON MATCH button (pointer hovers %s)" % _hovered_name())
		await _click(abandon.get_global_rect().get_center())
		await _settle(6)
		check(not get_tree().paused, "clicking ABANDON MATCH resumes the tree")
		check(Game.phase == Game.Phase.MENU, "clicking ABANDON MATCH returns to the main menu (phase %s)" % Game.phase_name())
		check(main.menu.visible, "clicking ABANDON MATCH shows the main menu")
		check(not main.overlays.visible, "clicking ABANDON MATCH closes the escape menu")
		check(Game.local_pawn == null, "clicking ABANDON MATCH despawns the local pawn")

	# --- result screen: PLAY AGAIN -------------------------------------------
	# A full best-of-seven is minutes long, so the match is closed with the same
	# function that ends a real one, then the panel is clicked for real.
	await _start_and_deploy()
	check(await _end_match(0), "the match ends into the result screen")
	await _settle(8)
	check(main.overlays.visible, "the result screen is shown at match end")
	var again := _button(main.overlays, "PLAY AGAIN")
	if _require(again, "the result screen has a PLAY AGAIN button"):
		await _hover(again.get_global_rect().get_center())
		check(get_viewport().gui_get_hovered_control() == again,
			"nothing covers the PLAY AGAIN button (pointer hovers %s)" % _hovered_name())
		await _click(again.get_global_rect().get_center())
		await _settle(8)
		check(not get_tree().paused, "clicking PLAY AGAIN leaves the game unpaused")
		check(not main.overlays.visible, "clicking PLAY AGAIN hides the result screen")
		check(Game.phase == Game.Phase.LOADOUT, "clicking PLAY AGAIN starts a fresh match (phase %s)" % Game.phase_name())
		check(Game.scores == [0, 0] and Game.round_index == 0, "clicking PLAY AGAIN resets the score and round counter")
		# The fresh match still needs its deploy; the pawn then belongs to the player.
		Game.request_deploy(Game.local_loadout)
		check(await _wait_phase(Game.Phase.LIVE, 20.0), "the match started by PLAY AGAIN reaches LIVE")
		await _settle(8)
		check(Game.local_pawn != null and Game.local_pawn.is_controlled_here(),
			"PLAY AGAIN puts a deployed pawn back under player control")
		check(Settings.is_mouse_captured(), "PLAY AGAIN returns the captured pointer to the pawn")
		check(not main.overlays.visible, "the result screen stays hidden in the new match")

	# --- result screen: MAIN MENU --------------------------------------------
	check(await _end_match(1), "the new match can be ended for its result screen")
	await _settle(8)
	var to_menu := _button(main.overlays, "MAIN MENU")
	if _require(to_menu, "the result screen has a MAIN MENU button"):
		await _hover(to_menu.get_global_rect().get_center())
		check(get_viewport().gui_get_hovered_control() == to_menu,
			"nothing covers the MAIN MENU button (pointer hovers %s)" % _hovered_name())
		await _click(to_menu.get_global_rect().get_center())
		await _settle(8)
		check(not get_tree().paused, "clicking MAIN MENU leaves the game unpaused")
		check(Game.phase == Game.Phase.MENU, "clicking MAIN MENU returns to the main menu (phase %s)" % Game.phase_name())
		check(main.menu.visible, "clicking MAIN MENU shows the main menu")
		check(Game.local_pawn == null, "clicking MAIN MENU despawns the local pawn")
		check(not main.overlays.visible, "clicking MAIN MENU hides the result screen")

	print("--- %d checks, %d failures ---" % [checks, failures.size()])
	for f in failures:
		print("FAILED: %s" % f)
	print("PAUSE_MENU %s" % ("OK" if failures.is_empty() else "FAILED"))
	get_tree().quit(0 if failures.is_empty() else 1)


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures.append(what)
	print("%s %s" % ["ok  " if ok else "FAIL", what])


func _require(thing: Variant, what: String) -> bool:
	check(thing != null, what)
	return thing != null


## First visible Button under `root` whose label is `text`.
func _button(root: Node, text: String) -> Button:
	for b in root.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.text == text and btn.is_visible_in_tree():
			return btn
	return null


## Sends a full press/release of a physical key through the viewport, so it travels the
## same input path as the player's keyboard.
func _key(code: int) -> void:
	var down := InputEventKey.new()
	down.keycode = code
	down.physical_keycode = code
	down.pressed = true
	get_viewport().push_input(down)
	await get_tree().process_frame
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	get_viewport().push_input(up)
	await get_tree().process_frame


func _hovered_name() -> String:
	var c := get_viewport().gui_get_hovered_control()
	return "nothing" if c == null else str(c.get_class()) + " " + str(c.name)


## Moves the virtual pointer to `pos` without pressing anything.
func _hover(pos: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	# `true`: the position is already in viewport space, the same space as
	# get_global_rect(), so the project's canvas stretch must not be applied again.
	get_viewport().push_input(motion, true)
	await get_tree().process_frame


## Moves the virtual pointer to `pos`, then presses and releases the left button there.
func _click(pos: Vector2) -> void:
	await _hover(pos)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	get_viewport().push_input(down, true)
	await get_tree().process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	get_viewport().push_input(up, true)
	await get_tree().process_frame


## Puts a live match on screen again from whatever state the last test left.
func _start_and_deploy() -> void:
	if Game.phase != Game.Phase.MENU:
		Game.leave_to_menu("")
	Game.start_offline("Operator")
	await _settle(10)
	Game.request_deploy(Game.local_loadout)
	await _wait_phase(Game.Phase.LIVE, 20.0)
	await _settle(6)


## Ends the running match the way a completed best-of-seven does, and waits for the
## result phase to be showing.
func _end_match(winner: int) -> bool:
	Game._end_match(winner)
	for i in 20:
		await get_tree().process_frame
		if Game.phase == Game.Phase.MATCH_END:
			return true
	return false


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
