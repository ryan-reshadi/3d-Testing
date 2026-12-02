extends Node
## Headless verification harness. Runs as a scene (not --script) so autoloads and
## global classes resolve before this script compiles.
##
##   godot --headless --path . res://tests/tests.tscn
##   godot --headless --path . res://tests/tests.tscn -- --quick   (skip the bot match)
##
## Exit code 1 if any check fails.

var failures: Array = []
var checks: int = 0


class StubIntent:
	extends IntentSource

	func update(_delta: float) -> void:
		pass


func _ready() -> void:
	await get_tree().process_frame
	print("=== NULL SECTOR test run ===")
	_test_content()
	_test_stats()
	_test_loadouts()
	_test_audio_assets()
	_test_ui()
	_test_reload_anim()
	await _test_reload_pose()
	await _test_movement()
	await _test_secondary_weapons()
	await _test_ultimates()
	await _test_bot_match()
	await _test_match_flow()

	print("--- %d checks, %d failures ---" % [checks, failures.size()])
	for f in failures:
		print("FAILED: ", f)
	if failures.is_empty():
		print("TESTS_OK")
	get_tree().quit(1 if not failures.is_empty() else 0)


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures.append(msg)
		print("  FAIL: ", msg)


func approx(got: float, want: float, tol: float, msg: String) -> void:
	check(absf(got - want) <= tol, "%s (got %.3f, want %.3f ±%.3f)" % [msg, got, want, tol])


# --- content ----------------------------------------------------------------

func _test_content() -> void:
	print("[content]")
	for err in Db.load_errors:
		check(false, "content load error: %s" % err)
	check(Db.weapons.size() == 8, "expected 8 weapons, got %d" % Db.weapons.size())
	check(Db.classes.size() == 4, "expected 4 classes, got %d" % Db.classes.size())
	check(Db.attachments.size() >= 15, "expected >=15 attachments, got %d" % Db.attachments.size())
	check(Db.gadgets.size() >= 9, "expected >=9 gadgets, got %d" % Db.gadgets.size())
	check(Db.ultimates.size() >= 8, "expected >=8 ultimates, got %d" % Db.ultimates.size())
	check(Db.mode_order.size() >= 1, "no game mode loaded")

	for cid in Db.class_order:
		var cls: ClassDef = Db.classes[cid]
		check(cls.abilities.size() == 3, "class %s should offer 3 abilities" % cid)
		check(cls.weapons.size() >= 3, "class %s should offer 3 weapons" % cid)
		for wid in cls.weapons:
			check(Db.weapons.has(wid), "class %s weapon %s missing" % [cid, wid])
		check(cls.secondaries.size() >= 1, "class %s needs a secondary pool" % cid)
		for sid in cls.secondaries:
			check(Db.weapons.has(sid), "class %s secondary %s missing" % [cid, sid])
		check(cls.ultimates.size() >= 2, "class %s needs 2 ultimate options" % cid)
		for uid in cls.ultimates:
			check(Db.ultimates.has(uid), "class %s ultimate %s missing" % [cid, uid])

	for slot in Loadout.SLOTS:
		var any := false
		for aid in Db.attachment_order:
			if (Db.attachments[aid] as AttachmentDef).slot == slot:
				any = true
		check(any, "no attachments defined for slot %s" % slot)

	var mode: GameModeDef = Db.mode("elimination")
	check(mode.rounds_to_win == 4, "rounds_to_win should be 4")
	check(mode.max_rounds == 7, "max_rounds should be 7")
	check(mode.team_size == 4, "team_size should be 4")
	check(mode.freeze_time > 0.0, "freeze time must exist")

	check(MapCatalog.shipped().size() >= 1, "no shipped map in the catalogue")
	check(MapCatalog.get_map("foundry").get("status", "") == "shipped", "Foundry must be shipped")
	check(MapCatalog.ENTRIES.size() == 3, "catalogue should list Foundry + 2 planned maps")


# --- stat math --------------------------------------------------------------

func _test_stats() -> void:
	print("[stats]")
	var ar: WeaponDef = Db.weapons["ar"]
	var base := ComputedStats.build(ar, [], "")
	approx(base.time_to_kill(100.0, 30.0), 0.55, 0.03, "AR body TTK at 30m")
	approx(base.damage_at(30.0), 24.0, 0.6, "AR damage after falloff at 30m")
	check(base.shots_to_kill(100.0, 30.0) == 5, "AR needs 5 body shots at 30m for 100 hp")
	check(base.time_to_kill(100.0, 30.0, true) < base.time_to_kill(100.0, 30.0), "headshots must be faster")

	var sniper: WeaponDef = Db.weapons["sniper"]
	var sniper_stats := ComputedStats.build(sniper, [], "")
	check(sniper_stats.shots_to_kill(100.0, 40.0, true) == 1, "sniper headshot must one-shot 100 hp")

	var suppressor: AttachmentDef = Db.attachments["muzzle_suppressor"]
	var with_supp := ComputedStats.build(ar, [suppressor], "")
	approx(with_supp.damage, ar.damage * 0.95, 0.01, "suppressor damage penalty")
	check(with_supp.falloff_min > base.falloff_min, "suppressor should raise minimum falloff")

	var drum: AttachmentDef = Db.attachments["mag_drum"]
	var extended: AttachmentDef = Db.attachments["mag_extended"]
	var stacked := ComputedStats.build(ar, [drum, extended], "")
	check(stacked.mag_size == int(round(ar.mag_size * 2.0 * 1.5)), "mag modifiers must stack multiplicatively")
	check(stacked.reload_time > ar.reload_time, "stacked mags must slow the reload")

	var optic: AttachmentDef = Db.attachments["optic_scope"]
	var scoped := ComputedStats.build(ar, [optic], "")
	approx(scoped.zoom, 3.0, 0.01, "3x scope zoom")
	check(scoped.hip_spread > base.hip_spread, "scoped weapon should hip-fire worse")

	var quick := ComputedStats.build(ar, [], "quickdraw")
	approx(quick.ads_time, ar.ads_time * 0.8, 0.005, "quickdraw ADS bonus")
	var reloader := ComputedStats.build(ar, [], "reloader")
	approx(reloader.reload_time, ar.reload_time * 0.85, 0.01, "reloader reload bonus")

	for wid in Db.weapon_order:
		var def: WeaponDef = Db.weapons[wid]
		var s := ComputedStats.build(def, [], "")
		check(s.damage > 0.0 and s.rpm > 0.0, "weapon %s has invalid stats" % wid)
		check(s.shots_to_kill(100.0, 10.0) < 40, "weapon %s cannot realistically kill" % wid)
		check(s.mag_size >= 1 and s.reload_time >= 0.4, "weapon %s mag/reload clamp" % wid)
		var all_atts: Array = []
		for slot in Loadout.SLOTS:
			var list := Db.attachments_for(wid, slot)
			if not list.is_empty():
				all_atts.append(list[0])
		var heavy := ComputedStats.build(def, all_atts, "reloader")
		check(heavy.damage >= 1.0, "weapon %s damage collapsed under attachments" % wid)
		check(heavy.rpm >= 30.0, "weapon %s rpm collapsed under attachments" % wid)

	var sidearm: WeaponDef = Db.weapons["pistol"]
	var side_mag: AttachmentDef = Db.attachments["mag_extended"]
	var side_stats := ComputedStats.build(sidearm, [side_mag], "")
	check(side_stats.mag_size == int(round(sidearm.mag_size * 1.5)), "secondary attachments resolve on the sidearm (%d)" % side_stats.mag_size)


# --- loadouts ---------------------------------------------------------------

func _test_loadouts() -> void:
	print("[loadouts]")
	for cid in Db.class_order:
		var lo := Db.default_loadout(cid)
		lo.sanitize()
		check(lo.is_valid(), "default loadout for %s is invalid" % cid)
		check(lo.ability_ids.size() == 2, "%s should equip exactly 2 abilities" % cid)
		check(lo.secondary_id != "", "%s should default a secondary" % cid)
		check(lo.secondary_id != lo.weapon_id, "%s default secondary must differ from the primary" % cid)
		check(lo.ultimate_id != "", "%s should default an ultimate" % cid)
		var stats := lo.computed()
		check(stats != null, "%s computed no stats" % cid)
		var secondary_stats := lo.computed(true)
		check(secondary_stats != null, "%s computed no secondary stats" % cid)
		var round_trip := Loadout.from_dict(lo.to_dict())
		round_trip.sanitize()
		check(round_trip.is_valid(), "round-tripped loadout for %s is invalid" % cid)
		check(round_trip.secondary_id == lo.secondary_id, "round-trip kept %s's secondary" % cid)
		check(round_trip.ultimate_id == lo.ultimate_id, "round-trip kept %s's ultimate" % cid)

	var broken := Loadout.new()
	broken.class_id = "does_not_exist"
	broken.weapon_id = "does_not_exist"
	broken.passive = "does_not_exist"
	broken.attachments = { "optic": "nope" }
	broken.secondary_id = "does_not_exist"
	broken.secondary_attachments = { "mag": "nope" }
	broken.ultimate_id = "does_not_exist"
	broken.ability_ids = ["nope", "nope", "nope"]
	broken.sanitize()
	check(broken.is_valid(), "sanitize() failed to repair a broken loadout")
	check(broken.ability_ids.size() == 2, "sanitize() must leave exactly 2 abilities")
	check(broken.secondary_id != broken.weapon_id, "sanitize() must leave a distinct secondary")
	check(Db.ultimates.has(broken.ultimate_id), "sanitize() must leave a valid ultimate")


# --- generated assets -------------------------------------------------------

func _test_audio_assets() -> void:
	print("[audio]")
	var sounds := [
		"shot_ar", "shot_smg", "shot_shotgun", "shot_dmr", "shot_sniper", "shot_lmg",
		"shot_pistol", "shot_energy", "impact", "hitmark", "footstep", "land", "slide",
		"knife_throw", "knife_hit", "ability_barrier", "ability_slam", "ability_buff",
		"ability_dash", "ability_pulse", "ability_pod", "round_start", "round_end",
		"ui_click", "ambient_loop",
		"ult_ready", "ult_bastion", "ult_quake", "ult_rush", "ult_deadeye",
		"ult_resupply", "ult_swarm", "ult_oracle", "ult_rail",
	]
	check(load("res://assets/textures/keyart.jpg") != null, "menu key art is missing")
	for s in sounds:
		var stream := Audio.stream(str(s))
		check(stream != null, "missing generated audio: %s.wav" % s)
		if stream is AudioStreamWAV:
			check((stream as AudioStreamWAV).get_length() > 0.02, "audio %s is silent/empty" % s)


# --- UI construction --------------------------------------------------------

func _instantiate_ui(path: String, parent: Node) -> Node:
	var script: Script = load(path)
	check(script != null and script.can_instantiate(), "%s failed to compile" % path)
	if script == null or not script.can_instantiate():
		return null
	var inst: Node = script.new()
	check(inst != null, "%s failed to instantiate" % path)
	if inst != null:
		parent.add_child(inst)
	return inst


func _test_ui() -> void:
	print("[ui]")
	var layer := CanvasLayer.new()
	add_child(layer)

	var menu_ui := _instantiate_ui("res://ui/menu.gd", layer)
	if menu_ui != null:
		menu_ui.set_status("test")

	var previous_phase := Game.phase
	var previous_loadout := Game.local_loadout
	Game.phase = Game.Phase.LOADOUT
	Game.mode = Db.mode("elimination")
	Game.local_loadout = Db.default_loadout("sentinel")

	var loadout_ui := _instantiate_ui("res://ui/loadout.gd", layer)
	if loadout_ui != null:
		loadout_ui.refresh()
		check(loadout_ui.loadout != null, "loadout panel did not build a loadout")
		if loadout_ui.loadout != null:
			check(loadout_ui.loadout.class_id == "sentinel", "loadout panel ignored the current class")
			check(loadout_ui.loadout.secondary_id != "", "loadout panel kept a secondary")
			check(loadout_ui.loadout.ultimate_id != "", "loadout panel kept an ultimate")

	var hud_ui := _instantiate_ui("res://ui/hud.gd", layer)
	if hud_ui != null:
		hud_ui.show_scoreboard = true
		hud_ui.queue_redraw()

	var overlay_ui := _instantiate_ui("res://ui/overlays.gd", layer)
	if overlay_ui != null:
		overlay_ui.fill_result()

	_instantiate_ui("res://ui/debug_overlay.gd", layer)

	await get_tree().process_frame
	await get_tree().process_frame
	check(is_instance_valid(hud_ui), "HUD survived a draw pass")

	Game.phase = previous_phase
	Game.local_loadout = previous_loadout
	layer.queue_free()
	await get_tree().process_frame


# --- movement ---------------------------------------------------------------

func _test_movement() -> void:
	print("[movement]")
	var floor_node := _make_floor()
	await get_tree().physics_frame

	var pawn := _make_pawn("ranger")
	await get_tree().physics_frame
	var cls: ClassDef = Db.classes["ranger"]
	var walk_expected := Pawn.WALK_SPEED * cls.speed_mult

	pawn.intent.move_dir = Vector2(0, -1)
	for i in 40:
		await get_tree().physics_frame
	approx(Vector2(pawn.velocity.x, pawn.velocity.z).length(), walk_expected, 0.5, "walk speed")
	check(pawn.global_position.z < -0.5, "pawn should have moved forward (z=%.2f)" % pawn.global_position.z)

	pawn.intent.wish_sprint = true
	for i in 40:
		await get_tree().physics_frame
	var sprint_speed := Vector2(pawn.velocity.x, pawn.velocity.z).length()
	check(sprint_speed > walk_expected + 0.8, "sprint must be faster than a walk (got %.2f)" % sprint_speed)
	check(pawn.is_sprinting(), "pawn should report sprinting")

	pawn.intent.wish_slide = true
	await get_tree().physics_frame
	check(pawn.is_sliding(), "slide should start from a sprint")
	var slide_speed := Vector2(pawn.velocity.x, pawn.velocity.z).length()
	check(slide_speed > sprint_speed, "slide must be faster than sprint (got %.2f vs %.2f)" % [slide_speed, sprint_speed])
	pawn.intent.wish_slide = false
	for i in 45:
		await get_tree().physics_frame
	check(not pawn.is_sliding(), "slide must end on its own")
	check(pawn.ads_frac() < 0.01, "cannot aim down sights mid-slide")

	pawn.intent.wish_crouch = true
	pawn.intent.wish_sprint = false
	for i in 25:
		await get_tree().physics_frame
	check(pawn.crouch_frac > 0.7, "crouch should lower the stance (%.2f)" % pawn.crouch_frac)
	check(Vector2(pawn.velocity.x, pawn.velocity.z).length() < walk_expected, "crouch must be slower")
	pawn.intent.wish_crouch = false
	for i in 20:
		await get_tree().physics_frame

	var ground_y := pawn.global_position.y
	pawn.intent.wish_jump = true
	await get_tree().physics_frame
	check(pawn.velocity.y > 1.0, "jump must produce upward velocity")
	pawn.intent.wish_jump = false
	for i in 8:
		await get_tree().physics_frame
	check(pawn.global_position.y > ground_y + 0.05, "pawn should leave the floor")
	for i in 60:
		await get_tree().physics_frame

	pawn.intent.wish_ads = true
	for i in 30:
		await get_tree().physics_frame
	check(pawn.ads_frac() > 0.85, "ADS should complete (%.2f)" % pawn.ads_frac())
	check(pawn.camera.fov < 60.0, "ADS must narrow the FOV (%.1f)" % pawn.camera.fov)
	var aimed_spread := pawn.weapon.current_spread_deg()
	pawn.intent.wish_ads = false
	for i in 20:
		await get_tree().physics_frame
	var hip_spread := pawn.weapon.current_spread_deg()
	check(aimed_spread < hip_spread, "ADS spread must be tighter than hip fire")

	var health_before := pawn.health.total()
	pawn.take_damage(20.0, null, false)
	check(pawn.health.total() < health_before, "damage must reduce health")
	pawn.take_damage(500.0, null, false)
	await get_tree().process_frame
	check(not pawn.is_alive, "lethal damage must kill the pawn")

	# HUD draw path with a real pawn: radar, vitals, ammo, crosshair, abilities.
	var previous_local := Game.local_pawn
	var previous_phase := Game.phase
	Game.local_pawn = pawn
	Game.phase = Game.Phase.LIVE
	Game.mode = Db.mode("elimination")
	var hud_layer := CanvasLayer.new()
	add_child(hud_layer)
	var hud = _instantiate_ui("res://ui/hud.gd", hud_layer)
	await get_tree().process_frame
	await get_tree().process_frame
	check(hud != null, "HUD built next to a live pawn")
	Game.local_pawn = previous_local
	Game.phase = previous_phase
	hud_layer.queue_free()
	await get_tree().process_frame

	pawn.queue_free()
	floor_node.queue_free()
	await get_tree().process_frame


func _make_floor() -> Node3D:
	var holder := Node3D.new()
	var body := StaticBody3D.new()
	body.collision_layer = Kit.WORLD_LAYER
	body.collision_mask = 0
	body.position = Vector3(0, -0.5, 0)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(60, 1, 60)
	cs.shape = shape
	body.add_child(cs)
	holder.add_child(body)
	add_child(holder)
	return holder


func _make_pawn(class_id: String) -> Pawn:
	var p := Pawn.new()
	var lo := Db.default_loadout(class_id)
	p.configure({
		"slot": 900,
		"team": 0,
		"peer_id": 1,
		"is_bot": false,
		"display_name": "Test",
		"loadout": lo,
	})
	add_child(p)
	var stub := StubIntent.new()
	p.intent = stub
	p.global_position = Vector3(0, 1.2, 0)
	p.yaw = 0.0
	return p


# --- secondary weapons -------------------------------------------------------

func _test_secondary_weapons() -> void:
	print("[secondary weapons]")
	var floor_node := _make_floor()
	var previous_phase := Game.phase
	Game.phase = Game.Phase.LIVE
	var pawn := _make_pawn("ranger")
	await get_tree().physics_frame

	check(pawn.weapons.size() == 2, "a pawn carries two weapons (got %d)" % pawn.weapons.size())
	if pawn.weapons.size() == 2:
		var primary: Weapon = pawn.weapons[0]
		var secondary: Weapon = pawn.weapons[1]
		check(primary != secondary, "the two weapons are distinct nodes")
		check(primary.stats == pawn.stats_primary, "primary resolves from the loadout")
		check(secondary.stats == pawn.stats_secondary, "secondary resolves from its own attachments")
		check(pawn.weapon == primary and pawn.stats == pawn.stats_primary, "the primary starts active")
		check(pawn.viewmodels.size() == 2 and pawn.viewmodel == pawn.viewmodels[0], "the local pawn builds both viewmodels")

		primary.ammo = 5
		secondary.ammo = 3
		primary.ads_frac = 0.9
		check(pawn.equip(1), "swapping to the secondary succeeds")
		approx(secondary.ads_frac, 0.0, 0.001, "the incoming weapon starts un-aimed")
		check(pawn.weapon == secondary and pawn.stats == pawn.stats_secondary, "the swap changes the active weapon and stats")
		check(not (pawn.viewmodels[0] as Node3D).visible and (pawn.viewmodels[1] as Node3D).visible, "only the active viewmodel is visible")
		check(pawn.swap_lock > 0.0, "a swap locks firing for a moment")
		check(not pawn.equip(1), "selecting the active slot again is refused")
		check(pawn.equip(0), "swapping back succeeds")
		check(primary.ammo == 5 and secondary.ammo == 3, "each weapon keeps its own ammo across swaps")

		Game.phase = Game.Phase.FREEZE
		check(not pawn.equip(1), "a swap is refused during the deploy freeze")
		Game.phase = Game.Phase.LIVE
		pawn.is_alive = false
		check(not pawn.equip(1), "a dead pawn cannot swap")
		pawn.is_alive = true

	Game.phase = previous_phase
	pawn.queue_free()
	floor_node.queue_free()
	await get_tree().process_frame


# --- ultimates ---------------------------------------------------------------

func _test_ultimates() -> void:
	print("[ultimates]")
	var previous_phase := Game.phase
	var pawn := _make_pawn("ranger")
	await get_tree().process_frame
	check(pawn.ultimate != null, "a pawn carries an ultimate")
	var ult := pawn.ultimate
	check(ult.def != null, "the ultimate resolves from the loadout")
	if ult.def == null:
		pawn.queue_free()
		return
	check(is_equal_approx(ult.charge_ratio(), 0.0), "the meter starts empty each round")
	check(not ult.is_ready(), "an empty meter is not ready")

	ult.add_time(ult.def.charge_time * 0.5)
	approx(ult.charge_ratio(), 0.5, 0.01, "time charge follows charge_time")
	ult.add_time(ult.def.charge_time)
	check(ult.is_ready(), "the meter reaches ready")
	approx(ult.charge_ratio(), 1.0, 0.001, "the meter clamps at full")
	ult.add_damage(1000.0)
	approx(ult.charge_ratio(), 1.0, 0.001, "damage charge cannot exceed full")

	# Deadeye is the one ultimate whose buff can be observed without a world.
	pawn.loadout.ultimate_id = "ult_deadeye"
	ult.setup(pawn)
	check(ult.def.id == "ult_deadeye", "re-selecting an ultimate rebuilds the runtime")
	Game.phase = Game.Phase.LIVE
	check(not ult.request(), "an empty meter refuses to cast")
	ult.add_damage(10000.0)
	check(ult.is_ready(), "damage alone can charge the ultimate")
	check(ult.request(), "a full meter casts in a live round")
	check(is_equal_approx(ult.charge_ratio(), 0.0), "casting spends the whole meter")
	check(ult.deadeye_active(), "deadeye applies its timed buff")
	approx(ult.damage_multiplier(), 1.3, 0.001, "deadeye raises weapon damage")
	approx(ult.headshot_bonus(), 0.4, 0.001, "deadeye raises the headshot multiplier")

	# Damage dealt feeds the attacker's meter through the single damage path.
	var victim := _make_pawn("vanguard")
	await get_tree().process_frame
	ult.reset_round()
	victim.take_damage(40.0, pawn, false)
	approx(ult.charge_ratio(), 40.0 * ult.def.charge_per_damage, 0.001, "damage dealt charges the attacker")

	ult.reset_round()
	check(is_equal_approx(ult.charge_ratio(), 0.0) and not ult.deadeye_active(), "a new round resets the meter and buffs")
	Game.phase = previous_phase
	victim.queue_free()
	pawn.queue_free()
	await get_tree().process_frame


# --- integration: a real 4v4 bot round --------------------------------------

## Best-of-seven actually reaching four wins: each round is won by eliminating team 1.
## Phase timers are shortened for the test (the constants themselves are checked above).
func _test_match_flow() -> void:
	print("[match flow]")
	if "--quick" in OS.get_cmdline_user_args():
		print("  skipped (--quick)")
		return

	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	Game.attach_world(host, pawns_root, fx, map)

	var mode: GameModeDef = Db.mode("elimination")
	var saved_freeze := mode.freeze_time
	var saved_end := mode.round_end_time
	mode.freeze_time = 0.2
	mode.round_end_time = 0.2

	Game.start_offline("Tester")
	check(Game.phase == Game.Phase.LOADOUT, "offline start opens the loadout phase")
	Game.request_deploy(Game.local_loadout)

	for i in 4:
		var live := await _wait_phase(Game.Phase.LIVE, 8.0, [Game.Phase.MATCH_END])
		check(live, "round %d reached the live phase" % (i + 1))
		if not live:
			break
		for p in Game.pawns_of(1):
			p.take_damage(999.0, null, false)
		var ended := await _wait_phase(Game.Phase.ROUND_END, 4.0, [Game.Phase.MATCH_END])
		check(ended, "round %d ended after elimination" % (i + 1))
		if not ended:
			break
		check(Game.scores[0] == i + 1, "round %d should raise the score to %d (got %s)" % [i + 1, i + 1, str(Game.scores)])
		var next := await _wait_phase(Game.Phase.LOADOUT, 5.0, [Game.Phase.MATCH_END])
		if not next:
			break
		Game.request_deploy(Game.local_loadout)

	check(Game.scores[0] == 4, "four round wins end the match (scores=%s)" % str(Game.scores))
	check(Game.match_winner == 0, "the team that reached four wins the match (winner=%d)" % Game.match_winner)
	check(Game.phase == Game.Phase.MATCH_END, "match must end in MATCH_END (phase=%s)" % Game.phase_name())
	check(Game.round_index == 4, "a sweep should take four rounds (got %d)" % Game.round_index)

	mode.freeze_time = saved_freeze
	mode.round_end_time = saved_end
	Game.leave_to_menu("")
	host.queue_free()
	await get_tree().process_frame


## Waits for `target`, returning false on timeout or when one of `also` is reached first.
func _wait_phase(target: int, timeout: float, also: Array = []) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
		if Game.phase in also:
			return false
	return false


# --- reload choreography ----------------------------------------------------

## Every weapon must have its own staged reload: the magazine leaves the well, a fresh
## one is seated before the timer ends, and the pose returns exactly to rest so the ammo
## grant cannot pop the viewmodel. Pure maths, so this runs headlessly.
func _test_reload_anim() -> void:
	print("[reload]")
	var pose := ReloadAnim.rest_pose()
	var peak_roll: Array[float] = []
	for id in Db.weapon_order:
		var def: WeaponDef = Db.weapons[id]
		var arch: String = def.archetype

		ReloadAnim.sample(arch, 0.0, def.mag_size, pose)
		check(pose["gun_pos"] == Vector3.ZERO and pose["gun_rot"] == Vector3.ZERO, "%s: reload starts at rest" % id)
		check(pose["mag_pos"] == Vector3.ZERO and is_equal_approx(float(pose["mag_scale"]), 1.0), "%s: magazine starts seated" % id)

		ReloadAnim.sample(arch, 1.0, def.mag_size, pose)
		check(pose["gun_pos"] == Vector3.ZERO and pose["gun_rot"] == Vector3.ZERO, "%s: reload ends at rest" % id)
		check(pose["mag_visible"] and pose["mag_pos"] == Vector3.ZERO, "%s: magazine is seated and visible at the end" % id)
		check(not pose["shell_visible"], "%s: no shell is left in the port" % id)

		var travel := 0.0
		var roll := 0.0
		var glow_peak := 0.0
		var beats := 0
		for i in 201:
			var t := float(i) / 200.0
			ReloadAnim.sample(arch, t, def.mag_size, pose)
			travel = maxf(travel, (pose["mag_pos"] as Vector3).length())
			roll = maxf(roll, absf((pose["gun_rot"] as Vector3).z))
			glow_peak = maxf(glow_peak, float(pose["glow"]))
			beats = maxi(beats, int(pose["shell_beat"]) + 1)
		peak_roll.append(roll)

		check(roll > 0.2, "%s: the gun rolls far enough to show the well (%.2f rad)" % [id, roll])
		if arch == "shotgun":
			check(travel < 0.001, "shotgun has no detachable magazine to drop")
			check(beats == mini(def.mag_size, ReloadAnim.MAX_SHELLS),
				"shotgun feeds %d shells (saw %d)" % [mini(def.mag_size, ReloadAnim.MAX_SHELLS), beats])
		else:
			check(travel > 0.3, "%s: the magazine leaves the well (%.2f m)" % [id, travel])
			check(beats == 0, "%s: only the shotgun feeds shells" % id)
		if arch == "arc":
			check(glow_peak > 2.0, "arc reload pulses its magazine glow (%.2f)" % glow_peak)
		else:
			check(is_equal_approx(glow_peak, 1.0), "%s: reload leaves the accent glow alone" % id)

	# No two weapons may share one animation played at a different length.
	for i in peak_roll.size():
		for j in range(i + 1, peak_roll.size()):
			check(absf(peak_roll[i] - peak_roll[j]) > 0.02,
				"reload style %s and %s differ" % [Db.weapon_order[i], Db.weapon_order[j]])

	# Sampling outside the timer clamps to the authored rest pose, never extrapolates.
	ReloadAnim.sample("ar", -0.5, 30, pose)
	check(pose["gun_pos"] == Vector3.ZERO and pose["mag_pos"] == Vector3.ZERO, "a sample before the reload clamps to rest")
	ReloadAnim.sample("ar", 2.0, 30, pose)
	check(pose["gun_pos"] == Vector3.ZERO and pose["mag_visible"], "a sample after the reload clamps to rest")


# --- reload pose composition -------------------------------------------------

## The reload overlay must be added to a smoothed base, never into it. Feeding the
## overlay back through the lerp multiplies it (target + overlay/k, about 3x the
## authored dip) and snaps the gun when the reload ends. A live pawn pins the mid-reload
## dip to its authored depth and the return to the hold.
func _test_reload_pose() -> void:
	print("[reload pose]")
	var floor_node := _make_floor()
	var pawn := _make_pawn("ranger")
	await get_tree().physics_frame
	for i in 45:
		await get_tree().process_frame

	var vm: Viewmodel = pawn.viewmodel
	check(vm != null, "local pawn has a viewmodel to pose")
	var gun := vm.get_node_or_null("Gun") as GunModel if vm != null else null
	check(gun != null, "viewmodel has a gun model")
	if gun == null:
		pawn.queue_free()
		floor_node.queue_free()
		await get_tree().process_frame
		return

	var hold_y := gun.position.y
	pawn.weapon.ammo = maxi(0, pawn.stats.mag_size - 3)
	pawn.weapon.start_reload()
	check(pawn.weapon.reloading, "the reload starts for the pose check")

	# The deepest authored dip is around a third of the reload; by then the base has
	# settled, so the only vertical offset should be the overlay's -0.09.
	for i in int(pawn.stats.reload_time * 0.32 * 60.0):
		await get_tree().process_frame
	var dip := gun.position.y - hold_y
	check(dip < -0.02, "the gun dips while reloading (%.3f)" % dip)
	check(dip > -0.16, "the reload dip stays at its authored depth (%.3f)" % dip)

	var guard := 0
	while pawn.weapon.reloading and guard < 400:
		await get_tree().process_frame
		guard += 1
	for i in 30:
		await get_tree().process_frame
	check(absf(gun.position.y - hold_y) < 0.02, "the gun returns to its hold after the reload (%.3f)" % (gun.position.y - hold_y))

	pawn.queue_free()
	floor_node.queue_free()
	await get_tree().process_frame


func _test_bot_match() -> void:
	print("[bot match]")
	var args := OS.get_cmdline_user_args()
	if "--quick" in args:
		print("  skipped (--quick)")
		return

	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var effects := Node3D.new()
	host.add_child(effects)

	Game.attach_world(host, pawns_root, effects, map)
	Game.start_offline("Test")
	check(Game.roster.size() == 8, "roster should hold 8 slots")
	check(Game.phase == Game.Phase.LOADOUT, "match should start in LOADOUT")

	Game.mode.round_time = 45.0
	Game.mode.freeze_time = 0.3
	Game.mode.round_end_time = 0.3

	var loadout := Db.default_loadout("vanguard")
	Game.request_deploy(loadout)
	await get_tree().physics_frame
	check(Game.all_pawns().size() == 8, "8 pawns should spawn, got %d" % Game.all_pawns().size())
	check(Game.is_frozen(), "round must open with the deploy freeze")

	var waited := 0
	while Game.phase == Game.Phase.FREEZE and waited < 180:
		await get_tree().process_frame
		waited += 1
	check(Game.phase == Game.Phase.LIVE, "freeze should hand over to LIVE")

	var frames := 0

	while frames < 3600:
		await get_tree().physics_frame
		frames += 1
		if Game.last_round_reason != "":
			break

	check(Game.last_round_reason != "", "round should resolve (elimination or clock)")
	var total_kills := 0
	var total_damage := 0.0
	for p in Game.all_pawns():
		total_kills += p.kills
		total_damage += p.damage_dealt
	print("  round resolved: %s (frames=%d, scores=%s, kills=%d, damage=%.0f)" % [Game.last_round_reason, frames, str(Game.scores), total_kills, total_damage])
	check(total_damage > 150.0, "bots must actually engage and trade damage (got %.0f)" % total_damage)

	var alive_now := Game.alive_count(0) + Game.alive_count(1)
	check(alive_now <= 8, "alive count cannot exceed the roster")

	var region := map.nav_region
	check(region != null and region.navigation_mesh != null, "navigation mesh should be baked")
	if region != null and region.navigation_mesh != null:
		check(region.navigation_mesh.get_polygon_count() > 20, "nav mesh looks empty (%d polys)" % region.navigation_mesh.get_polygon_count())
		var nav_map := region.get_navigation_map()
		var path := NavigationServer3D.map_get_path(nav_map, map.spawn_center(0), map.spawn_center(1), true)
		check(path.size() >= 2, "nav mesh must connect both spawns (%d path points)" % path.size())

	Game.leave_to_menu("")
	host.queue_free()
	await get_tree().process_frame
