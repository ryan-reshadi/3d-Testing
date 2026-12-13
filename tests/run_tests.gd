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


## The real bot brain driving a pawn that is not allowed to walk. Sprinting blocks
## fire, so a test about whether a bot's shot lands has to pin locomotion or it would
## measure pathing instead.
class PlantedBotIntent:
	extends IntentSource

	var brain: BotBrain
	var pawn: Pawn

	func _init(p_pawn: Pawn, p_director: SquadDirector) -> void:
		pawn = p_pawn
		absolute_aim = true
		brain = BotBrain.new(p_pawn, p_director)

	func update(delta: float) -> void:
		if pawn == null or not pawn.is_alive:
			return
		brain.think(delta, self)
		move_dir = Vector2.ZERO
		wish_sprint = false
		wish_crouch = false
		wish_jump = false
		wish_slide = false


func _ready() -> void:
	await get_tree().process_frame
	# A suite run gets a blank profile of its own: it must neither read the player's progress
	# and saved kits nor write its own kits over them.
	Profile.use_scratch("user://profile_test.json")
	# The settings screen writes the settings itself, so the suite points them at a scratch
	# file too: a test run must never overwrite the player's own sensitivity or volume.
	Settings.use_scratch("user://settings_test.cfg")
	print("=== NULL SECTOR test run ===")
	if "--maps-only" in OS.get_cmdline_user_args():
		await _test_maps()
		print("--- %d checks, %d failures ---" % [checks, failures.size()])
		for f in failures:
			print("FAILED: ", f)
		if failures.is_empty():
			print("TESTS_OK")
		get_tree().quit(1 if not failures.is_empty() else 0)
		return
	_test_content()
	_test_stats()
	_test_loadouts()
	_test_audio_assets()
	_test_ui()
	await _test_settings()
	_test_score_pips()
	_test_scoreboard_stats()
	await _test_match_report()
	await _test_underpass()
	await _test_stairs()
	await _test_ramps()
	_test_ability_pick()
	await _test_loadout_pages()
	await _test_loadout_persistence()
	await _test_model_arms()
	await _test_attachment_models()
	await _test_weapon_gaps()
	await _test_physics_robustness()
	_test_reload_anim()
	await _test_reload_pose()
	await _test_movement()
	await _test_secondary_weapons()
	await _test_weapon_net()
	await _test_remote_ability_trust()
	_test_damage_accounting()
	await _test_remote_heal_budget()
	await _test_temporary_armour()
	await _test_remote_shot_budget()
	await _test_hit_feedback()
	await _test_damage_direction()
	await _test_ultimate_kinds()
	await _test_ultimates()
	await _test_bot_weapon_swap()
	await _test_health_pickups()
	await _test_maps()
	await _test_spawn_sightlines()
	await _test_teammate_health()
	await _test_support_healing()
	await _test_class_abilities()
	await _test_friendly_fire()
	await _test_bot_aim()
	await _test_close_range_fire()
	await _test_support_backoff()
	_test_squad_roles()
	await _test_squad_plan()
	await _test_role_lock()
	await _test_cover_use()
	await _test_suppression()
	await _test_support_rear()
	await _test_recon()
	await _test_pings()
	await _test_role_line()
	await _test_debug_overlay()
	await _test_bot_match()
	await _test_map_rounds()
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
	check(Db.weapons.size() == 11, "expected 11 weapons, got %d" % Db.weapons.size())
	check(Db.classes.size() == 5, "expected 5 classes, got %d" % Db.classes.size())
	check(Db.attachments.size() >= 15, "expected >=15 attachments, got %d" % Db.attachments.size())
	check(Db.gadgets.size() >= 14, "expected >=14 gadgets, got %d" % Db.gadgets.size())
	check(Db.ultimates.size() >= 8, "expected >=8 ultimates, got %d" % Db.ultimates.size())
	check(Db.mode_order.size() >= 1, "no game mode loaded")

	for cid in Db.class_order:
		var cls: ClassDef = Db.classes[cid]
		check(cls.abilities.size() == 4, "class %s should offer 4 abilities" % cid)
		check(cls.weapons.size() >= 3, "class %s should offer 3 weapons" % cid)
		for wid in cls.weapons:
			check(Db.weapons.has(wid), "class %s weapon %s missing" % [cid, wid])
		check(cls.secondaries.size() >= 1, "class %s needs a secondary pool" % cid)
		for sid in cls.secondaries:
			check(Db.weapons.has(sid), "class %s secondary %s missing" % [cid, sid])
		check(cls.ultimates.size() >= 2, "class %s needs 2 ultimate options" % cid)
		for uid in cls.ultimates:
			check(Db.ultimates.has(uid), "class %s ultimate %s missing" % [cid, uid])
			if Db.ultimates.has(uid):
				var u: UltimateDef = Db.ultimates[uid]
				check(u.class_id == cid, "ultimate %s belongs to %s, not %s" % [uid, cid, u.class_id])
				check(u.kind != "", "ultimate %s has an effect kind" % uid)

	# Every effect kind the plan lists has a definition to drive it.
	var kinds: Array = []
	for uid in Db.ultimate_order:
		kinds.append((Db.ultimates[uid] as UltimateDef).kind)
	for kind in ["bastion", "quake", "rush", "deadeye", "resupply", "swarm", "oracle", "rail"]:
		check(kinds.has(kind), "ultimate kind %s has a definition" % kind)

	# The five newer class abilities exist and carry the kind the runtime switches on.
	for pair in [["mobile_shield", "shield"], ["deflect", "deflect"], ["blight", "blight"],
			["medbeam", "medbeam"], ["blink", "blink"]]:
		var g: GadgetDef = Db.gadget(str(pair[0]))
		check(g != null and g.kind == str(pair[1]), "ability %s is registered as %s" % [pair[0], pair[1]])
	check(Db.gadget("medbeam") != null and Db.gadget("medbeam").charge_time > 0.0,
		"the med beam is driven by a charge bar, not a cooldown")
	check(Db.gadget("blink") != null and Db.gadget("blink").secondary_cooldown > 0.0,
		"static blink owns a second cooldown for its field")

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
	check(MapCatalog.ENTRIES.size() == 11, "catalogue should list Foundry + 10 arenas (got %d)" % MapCatalog.ENTRIES.size())


# --- stat math --------------------------------------------------------------

func _test_stats() -> void:
	print("[stats]")
	var ar: WeaponDef = Db.weapons["ar"]
	var base := ComputedStats.build(ar, [], "")
	# Pinned against the pool a player actually spawns with, not a round number: the class
	# armour times Pawn.HEALTH_SCALE. A Ranger is the 100-armour class, so 200 hp.
	var pool := float(Db.classes["ranger"].armor) * Pawn.HEALTH_SCALE
	approx(pool, 200.0, 0.01, "a Ranger should spawn with a 200 hp pool")
	approx(base.damage_at(30.0), 24.0, 0.6, "AR damage after falloff at 30m")
	check(base.shots_to_kill(pool, 30.0) == 9, "AR needs 9 body shots at 30m for a live pool")
	approx(base.time_to_kill(pool, 30.0), 1.09, 0.03, "AR body TTK at 30m against a live pool")
	check(base.time_to_kill(pool, 30.0, true) < base.time_to_kill(pool, 30.0), "headshots must be faster")

	var sniper: WeaponDef = Db.weapons["sniper"]
	var sniper_stats := ComputedStats.build(sniper, [], "")
	# 95 damage x2.5 clears a 200 hp pool but not the 280 a Vanguard spawns with.
	check(sniper_stats.shots_to_kill(pool, 40.0, true) == 1, "a sniper headshot must one-shot the ranger pool")
	check(sniper_stats.shots_to_kill(float(Db.classes["vanguard"].armor) * Pawn.HEALTH_SCALE, 40.0, true) == 2, "a sniper headshot takes two on the vanguard pool")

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
		if def.heal > 0.0:
			# Support weapons are measured in restored health, not in kills.
			check(s.is_healing(), "weapon %s must resolve as a healing weapon" % wid)
			check(s.heal_at(1.0) > 0.0, "weapon %s heals at close range" % wid)
			check(s.heal_at(def.falloff_end * 2.0) > 0.0, "weapon %s still heals at long range" % wid)
			check(s.heal_at(1.0) > s.heal_at(def.falloff_end * 2.0), "weapon %s heal falls off with range" % wid)
			check(s.damage_at(2.0) <= 1.0, "weapon %s deals no real damage" % wid)
		else:
			check(s.damage > 0.0 and s.rpm > 0.0, "weapon %s has invalid stats" % wid)
			check(s.shots_to_kill(100.0, 10.0) < 40, "weapon %s cannot realistically kill" % wid)
			check(s.heal_at(5.0) == 0.0, "weapon %s must not heal" % wid)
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

	# Every class must offer both pools, and is_valid() must reject what Db would not
	# have written: unknown ids, one gun in both slots, another class's ultimate.
	for cid in Db.class_order:
		check(Db.secondaries_for_class(cid).size() >= 1, "%s offers at least one secondary" % cid)
		check(Db.ultimates_for_class(cid).size() >= 2, "%s offers at least two ultimates" % cid)
	check(Db.secondaries_for_class("does_not_exist").is_empty(), "an unknown class has no secondaries")
	check(Db.ultimates_for_class("does_not_exist").is_empty(), "an unknown class has no ultimates")

	var clash := Db.default_loadout("ranger")
	clash.secondary_id = clash.weapon_id
	check(not clash.is_valid(), "a primary carried as the secondary is invalid")
	clash.sanitize()
	check(clash.is_valid() and clash.secondary_id != clash.weapon_id,
		"sanitize() separates a primary/secondary clash")

	var unknown_secondary := Db.default_loadout("vanguard")
	unknown_secondary.secondary_id = "not_a_weapon"
	check(not unknown_secondary.is_valid(), "an unknown secondary id is invalid")
	unknown_secondary.sanitize()
	check(unknown_secondary.is_valid(), "sanitize() repairs an unknown secondary")
	check(unknown_secondary.secondary_id == Db.default_secondary("vanguard", unknown_secondary.weapon_id),
		"a repaired secondary falls back to the class default")

	var foreign_ult := Db.default_loadout("vanguard")
	foreign_ult.ultimate_id = "ult_oracle"
	check(not foreign_ult.is_valid(), "another class's ultimate is invalid")
	foreign_ult.sanitize()
	check(foreign_ult.ultimate_id == Db.default_ultimate("vanguard"),
		"sanitize() restores the class's own ultimate")

	var unknown_ult := Db.default_loadout("sentinel")
	unknown_ult.ultimate_id = "ult_does_not_exist"
	check(not unknown_ult.is_valid(), "an unknown ultimate id is invalid")
	unknown_ult.sanitize()
	check(Db.ultimates.has(unknown_ult.ultimate_id), "sanitize() repairs an unknown ultimate")

	# A profile written before secondaries and ultimates existed still loads, with its
	# own class's defaults instead of the ranger's.
	var legacy := Loadout.from_dict({
		"class_id": "warden",
		"weapon_id": "arc",
		"attachments": {},
		"passive": "reloader",
		"ability_ids": ["pod", "drone"],
	})
	check(legacy.is_valid(), "an old profile loads with only its original fields")
	check(legacy.secondary_id == Db.default_secondary("warden", "arc"),
		"an old profile falls back to its class's default secondary")
	check(legacy.ultimate_id == Db.default_ultimate("warden"),
		"an old profile falls back to its class's default ultimate")
	var ancient := Loadout.from_dict({ "class_id": "support", "weapon_id": "healbeam" })
	check(ancient.ability_ids.size() == 2, "a profile without abilities gets its class's first two")
	check(ancient.is_valid(), "the oldest possible profile still loads and validates")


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


## The settings screen has to reach every value the game reads, not just the three it used
## to show. FOV, invert-look, head bob and the FPS counter all persisted with no way to
## change them, and `show_fps` was never written anywhere at all; a toggle also has to
## reach the file at once, so a session started after this one picks it up.
func _test_settings() -> void:
	print("[settings]")
	var layer := CanvasLayer.new()
	add_child(layer)
	var menu_ui := _instantiate_ui("res://ui/menu.gd", layer)
	check(menu_ui != null, "menu built for the settings check")
	if menu_ui != null:
		menu_ui.call("_toggle_settings")
		var fps: CheckButton = menu_ui.get("_fps")
		var invert: CheckButton = menu_ui.get("_invert")
		var bob: CheckButton = menu_ui.get("_headbob")
		var fov: HSlider = menu_ui.get("_fov")
		check(fps != null and invert != null and bob != null and fov != null,
			"the settings screen has a row for every saved setting")
		if fps != null:
			check(fps.button_pressed == Settings.show_fps, "the FPS row opens on the saved value")
			var before := Settings.show_fps
			fps.button_pressed = not before
			check(Settings.show_fps == not before, "the FPS row writes its setting")
			var cfg := ConfigFile.new()
			check(cfg.load(Settings.path) == OK, "a toggle writes the settings file")
			check(bool(cfg.get_value("video", "show_fps", before)) == Settings.show_fps,
				"the toggled value is the one on disk")
			fps.button_pressed = before
		if invert != null:
			check(invert.button_pressed == Settings.invert_y, "the invert row opens on the saved value")
		if bob != null:
			check(bob.button_pressed == Settings.headbob_enabled, "the head-bob row opens on the saved value")
		if fov != null:
			check(is_equal_approx(fov.value, Settings.fov_base), "the FOV row opens on the saved value")
		menu_ui.call("_toggle_settings")
	layer.queue_free()
	await get_tree().process_frame


# --- map: the centre deck and the underpass ---------------------------------

## The middle of Foundry used to be a pit open to the void, so the catwalk was the only way
## across and anything that fell was gone. It is a deck now, with a stairwell at each end of a
## covered corridor underneath. This checks the deck covers the old hole, the corridor is a
## room with a floor and a ceiling, and the baked nav mesh actually routes down through the
## stairs instead of leaving the underpass as scenery.
func _test_underpass() -> void:
	print("[underpass]")
	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := host.get_world_3d().direct_space_state

	var open: Array = []
	# Clear of the cover boxes and the stairwells, across the whole old opening.
	for spot in [Vector3(-11.2, 2, 0), Vector3(-9, 2, 4), Vector3(-4, 2, 0), Vector3(0, 2, 0),
			Vector3(4, 2, -4), Vector3(9, 2, 4), Vector3(11.2, 2, -6), Vector3(0, 2, 7.5)]:
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(spot, spot + Vector3.DOWN * 6.0, Kit.WORLD_LAYER))
		if hit.is_empty() or absf((hit["position"] as Vector3).y) > 0.05:
			open.append("%s hit %s" % [str(spot), str(hit.get("position", "nothing"))])
	check(open.is_empty(), "the old pit is a solid deck (%d open spots: %s)" % [open.size(), str(open.slice(0, 3))])

	# The stairwells are the only openings left in the deck; a ray down one has to land on a
	# tread below floor level instead of on the deck.
	var well := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(8, 2, 0), Vector3(8, -6, 0), Kit.WORLD_LAYER))
	check(not well.is_empty() and (well["position"] as Vector3).y < -1.0, "the stairwell is open down to its flight (hit y=%s)" % str((well["position"] as Vector3).y if not well.is_empty() else "nothing"))

	# A clear patch of corridor floor, away from the crate and pillars.
	var probe := Vector3(3.6, Foundry.UNDER_Y + 1.4, 0)
	var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(probe, probe + Vector3.DOWN * 2.0, Kit.WORLD_LAYER))
	check(not down.is_empty() and absf((down["position"] as Vector3).y - Foundry.UNDER_Y) < 0.05,
		"the underpass has a floor at y=%.1f (hit %s)" % [Foundry.UNDER_Y, str((down["position"] as Vector3).y if not down.is_empty() else "nothing")])
	var up := space.intersect_ray(PhysicsRayQueryParameters3D.create(probe, probe + Vector3.UP * 2.0, Kit.WORLD_LAYER))
	check(not up.is_empty() and absf((up["position"] as Vector3).y + 1.0) < 0.05,
		"the deck is the underpass ceiling (hit %s)" % str((up["position"] as Vector3).y if not up.is_empty() else "nothing"))

	var region := map.nav_region
	if region != null and region.navigation_mesh != null:
		var nav_map := region.get_navigation_map()
		# The server syncs its maps on the physics step; a query before that sees an empty
		# map and reports no path at all.
		for i in 6:
			await get_tree().physics_frame
		NavigationServer3D.map_force_update(nav_map)
		var path := NavigationServer3D.map_get_path(nav_map, Vector3(0, 0, 6), Vector3(3.6, Foundry.UNDER_Y, 0), true)
		var lowest := 99.0
		for p in path:
			lowest = minf(lowest, (p as Vector3).y)
		check(path.size() >= 2, "the stairs connect the deck to the underpass (%d path points)" % path.size())
		check(lowest < Foundry.UNDER_Y + 0.6, "that path actually descends into the corridor (lowest y=%.2f)" % lowest)

	host.queue_free()
	await get_tree().physics_frame


# --- map: walking up the stairs ---------------------------------------------

## A riser is a wall to CharacterBody3D, so the pawn used to stop dead at the first tread and
## every step had to be jumped. Both flights have to carry a body that only holds forward:
## the bridge stairs (0.6 m rises) and the stairwell (0.5 m), square on and steered 20 degrees
## off the riser, and waist-high cover must keep stopping it so the step rule is a stair rule
## and not a ramp. The view is checked too: the body snaps up a tread, the camera follows.
func _test_stairs() -> void:
	print("[stairs]")
	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame

	var walked: Array = []

	# The step rule and the nav bake have to agree: the mesh is what routes the bots, and a
	# pawn that steps a different height follows paths it cannot walk (or ignores ones it can).
	var climb: float = map.nav_region.navigation_mesh.agent_max_climb
	approx(Pawn.STEP_HEIGHT, climb, 0.001, "the pawn steps the height the nav bake allows")

	# Bridge flight, south side: the deck floor at z 12.5 up four treads to the catwalk.
	var bridge := _make_pawn("ranger")
	bridge.global_position = Vector3(0, 0.1, 12.5)
	await get_tree().physics_frame
	await get_tree().physics_frame
	bridge.intent.move_dir = Vector2(0, -1)
	var lowest_view := 0.0
	for i in 100:
		await get_tree().physics_frame
		lowest_view = minf(lowest_view, bridge.camera.position.y)
	bridge.intent.move_dir = Vector2.ZERO
	for i in 40:
		await get_tree().physics_frame
	check(lowest_view < -0.15, "the view trails the body over each step (lowest eye %.2f m)" % lowest_view)
	check(absf(bridge.camera.position.y) < 0.05, "the view catches up once the climb is done (%.2f m)" % bridge.camera.position.y)
	if bridge.global_position.y < Foundry.BRIDGE_Y - 0.15:
		walked.append("bridge flight: ended %s" % str(bridge.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	bridge.queue_free()
	await get_tree().physics_frame

	# Stairwell, east side: from the corridor floor at y -4 up the flight to the deck at y 0.
	var well := _make_pawn("ranger")
	well.global_position = Vector3(4.0, Foundry.UNDER_Y + 0.1, 0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	well.intent.move_dir = Vector2(1, 0)
	for i in 120:
		await get_tree().physics_frame
	if well.global_position.y < -0.3:
		walked.append("stairwell: ended %s" % str(well.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	well.queue_free()
	await get_tree().physics_frame

	# Steering at a flight is the normal case, not the exception: a body that only climbed
	# square to the riser slid along the face and never got up at all.
	var angled := _make_pawn("ranger")
	angled.global_position = Vector3(0, 0.1, 12.5)
	await get_tree().physics_frame
	await get_tree().physics_frame
	angled.intent.move_dir = Vector2(0.36, -1).normalized()
	for i in 105:
		await get_tree().physics_frame
	if angled.global_position.y < Foundry.BRIDGE_Y - 0.15:
		walked.append("bridge at 20 degrees: ended %s" % str(angled.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	angled.queue_free()
	await get_tree().physics_frame

	var skewed := _make_pawn("ranger")
	skewed.global_position = Vector3(4.0, Foundry.UNDER_Y + 0.1, 0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	# 20 degrees, not more: the flight is 6 m wide and a body steered harder than this slides
	# along the riser faces out of the flight before it reaches the deck, which is the body
	# ending up somewhere it was aimed and not a step that failed.
	skewed.intent.move_dir = Vector2(1, 0.36).normalized()
	for i in 120:
		await get_tree().physics_frame
	if skewed.global_position.y < -0.3:
		walked.append("stairwell at 20 degrees: ended %s" % str(skewed.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	skewed.queue_free()
	await get_tree().physics_frame

	check(walked.is_empty(), "the stairs are walked up, not jumped (%d: %s)"
		% [walked.size(), str(walked.slice(0, 3))])

	var cover := _make_pawn("ranger")
	cover.global_position = Vector3(9, 0.1, 9)
	await get_tree().physics_frame
	await get_tree().physics_frame
	cover.intent.move_dir = Vector2(0, -1)
	for i in 45:
		await get_tree().physics_frame
	var stopped := cover.global_position
	check(stopped.y < 0.3 and stopped.z > 6.4,
		"a 1.2 m cover panel still stops a walking body (ended %s)" % str(stopped.snapped(Vector3(0.01, 0.01, 0.01))))
	cover.queue_free()
	host.queue_free()
	await get_tree().physics_frame


## Relay Station's ramps are the other shape of the same problem: 0.2 m risers on 0.35-0.43 m
## treads, both narrower than the capsule, so the body always meets the next riser at a tread
## edge. The contact there reports a normal with half of it pointing up, which the riser test
## used to read as a floor and turn away: the body could not leave the comms basement or walk
## up to the deck at all.
func _test_ramps() -> void:
	print("[ramps]")
	var host := Node3D.new()
	add_child(host)
	var map := RelayStation.new()
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame

	var stuck: Array = []

	# Ground ramp to the deck ring, from the strip in front of its foot.
	var deck := _make_pawn("ranger")
	deck.global_position = Vector3(0, 0.1, 19.2)
	await get_tree().physics_frame
	await get_tree().physics_frame
	deck.intent.move_dir = Vector2(0, -1)
	for i in 90:
		await get_tree().physics_frame
	if deck.global_position.y < RelayStation.DECK_Y - 0.15:
		stuck.append("ground ramp: ended %s" % str(deck.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	deck.queue_free()
	await get_tree().physics_frame

	# Comms basement ramp, the narrowest treads in the game, up to the ground floor.
	var base := _make_pawn("ranger")
	base.global_position = Vector3(-17.5, RelayStation.UNDER_Y + 0.1, -7)
	await get_tree().physics_frame
	await get_tree().physics_frame
	base.intent.move_dir = Vector2(1, 0)
	for i in 110:
		await get_tree().physics_frame
	if base.global_position.y < -0.15:
		stuck.append("basement ramp: ended %s" % str(base.global_position.snapped(Vector3(0.01, 0.01, 0.01))))
	base.queue_free()

	check(stuck.is_empty(), "the relay ramps are walked up, not stopped at (%d: %s)"
		% [stuck.size(), str(stuck)])

	host.queue_free()
	await get_tree().physics_frame


# --- scoreboard: match totals -----------------------------------------------

## A round rebuilds its pawns, so a scoreboard reading the live pawn alone would show zeros
## at every spawn. Each round is banked as its pawns are freed and the round in progress is
## added on top; a new match starts both at zero.
func _test_scoreboard_stats() -> void:
	print("[scoreboard stats]")
	Game.match_stats.clear()
	var p := _make_pawn("ranger")
	p.kills = 3
	p.deaths = 1
	p.damage_dealt = 250.0
	Game._bank_stats(p)
	var banked := Game.slot_stats(p.slot)
	check(int(banked["kills"]) == 3, "banking keeps the round's kills (%s)" % str(banked))
	check(int(banked["deaths"]) == 1, "banking keeps the round's deaths (%s)" % str(banked))
	approx(float(banked["damage"]), 250.0, 0.01, "banking keeps the round's damage (%s)" % str(banked))

	# The round in progress is added to the banked totals, not substituted for them.
	Game.pawns.append(p)
	p.kills = 1
	p.deaths = 2
	p.damage_dealt = 40.0
	var live := Game.slot_stats(p.slot)
	check(int(live["kills"]) == 4, "the round in progress adds to the banked kills (%s)" % str(live))
	check(int(live["deaths"]) == 3, "the round in progress adds to the banked deaths (%s)" % str(live))
	approx(float(live["damage"]), 290.0, 0.01, "the round in progress adds to the banked damage (%s)" % str(live))
	Game.pawns.erase(p)

	Game.match_stats.clear()
	var fresh := Game.slot_stats(p.slot)
	check(int(fresh["kills"]) == 0 and int(fresh["deaths"]) == 0 and int(fresh["damage"]) == 0, "a new match starts every total at zero (%s)" % str(fresh))
	p.queue_free()


# --- match report: MVP, round strip and the panel ----------------------------

## The end-of-match report is the only screen that tells the squad's story, so its two
## rules are pinned here: the MVP comparison and the round strip's paint decision. The
## panel is then built over a synthetic 4v4 roster and its labels are read back.
func _test_match_report() -> void:
	print("[match report]")
	var prev_roster := Game.roster
	var prev_stats := Game.match_stats.duplicate(true)
	var prev_scores := Game.scores.duplicate()
	var prev_history := Game.round_history.duplicate(true)
	var prev_round := Game.round_index
	var prev_winner := Game.match_winner
	var prev_phase := Game.phase
	var prev_time := Game.phase_time
	var prev_mode := Game.mode
	var prev_local := Game.local_pawn
	var prev_pawns := Game.pawns
	Game.pawns = []
	Game.local_pawn = null

	# MVP: kills first, then damage, then survival.
	Game.roster = [
		{"slot": 0, "team": 0, "name": "Rook", "class_id": "vanguard"},
		{"slot": 1, "team": 0, "name": "Kestrel", "class_id": "ranger"},
		{"slot": 2, "team": 1, "name": "Sable", "class_id": "sentinel"},
	]
	Game.match_stats = {
		0: {"kills": 3, "deaths": 2, "damage": 400.0},
		1: {"kills": 3, "deaths": 1, "damage": 400.0},
		2: {"kills": 1, "deaths": 3, "damage": 900.0},
	}
	var mvp := Game.match_mvp()
	check(int(mvp.get("slot", -1)) == 1, "the MVP breaks a kill tie on fewer deaths (%s)" % str(mvp))
	var row_one: Dictionary = Game.match_stats[1]
	row_one["damage"] = 100.0
	mvp = Game.match_mvp()
	check(int(mvp.get("slot", -1)) == 0, "the MVP breaks a kill tie on damage (%s)" % str(mvp))
	var row_two: Dictionary = Game.match_stats[2]
	row_two["kills"] = 5
	mvp = Game.match_mvp()
	check(int(mvp.get("slot", -1)) == 2, "the MVP goes to the most kills (%s)" % str(mvp))
	Game.match_stats = {0: {"kills": 0, "deaths": 1, "damage": 0.0}}
	check(Game.match_mvp().is_empty(), "a death alone does not win the MVP")
	Game.match_stats = {}
	check(Game.match_mvp().is_empty(), "a match with no recorded fighting has no MVP")

	# Round-strip paint decision, without a display.
	var overlays_script: GDScript = load("res://ui/overlays.gd")
	check(overlays_script != null, "the report panel script loads")
	if overlays_script == null:
		Game.roster = prev_roster
		Game.match_stats = prev_stats
		Game.pawns = prev_pawns
		Game.local_pawn = prev_local
		return
	var history := [
		{"round": 1, "winner": 0, "reason": "team eliminated"},
		{"round": 2, "winner": 1, "reason": "team eliminated"},
		{"round": 3, "winner": -1, "reason": "time — draw"},
	]
	var colors: Array = overlays_script.round_chip_colors(5, history)
	var empty: Array = overlays_script.round_chip_colors(1, [])
	check(colors.size() == 5, "the round strip has one chip per slot (%d)" % colors.size())
	check(colors[0] == UIStyle.TEAM[0] and colors[1] == UIStyle.TEAM[1], "a decided round wears its winner's colour")
	check(colors[2] != UIStyle.TEAM[0] and colors[2] != UIStyle.TEAM[1] and colors[2] != empty[0],
		"a drawn round is neither team's colour")
	check(colors[3] == empty[0] and colors[4] == empty[0], "an unplayed round keeps the empty track")

	# A recorded round lands in the history the report reads. `_record_round` is the
	# split-out write, so this check costs no phase change and no gameplay sound.
	Game.round_index = 1
	var before := Game.round_history.size()
	Game._record_round(0, "team eliminated")
	var landed: Dictionary = Game.round_history.back()
	check(Game.round_history.size() == before + 1 and int(landed.get("winner", -2)) == 0
		and int(landed.get("round", 0)) == 1, "a recorded round lands in the history (%s)" % str(landed))

	# The panel over a full 4v4 roster: MVP, match totals and both teams.
	Game.phase = Game.Phase.MATCH_END
	Game.phase_time = 0.0
	Game.scores = [4, 2]
	Game.match_winner = 0
	Game.round_history = history
	Game.roster = [
		{"slot": 0, "team": 0, "name": "Rook", "class_id": "vanguard", "peer_id": 1, "is_bot": false},
		{"slot": 1, "team": 0, "name": "Kestrel", "class_id": "ranger", "peer_id": 1, "is_bot": false},
		{"slot": 2, "team": 0, "name": "Anvil", "class_id": "warden", "peer_id": 1, "is_bot": false},
		{"slot": 3, "team": 0, "name": "Moth", "class_id": "support", "peer_id": 1, "is_bot": false},
		{"slot": 100, "team": 1, "name": "Vulture", "class_id": "ranger", "peer_id": 1, "is_bot": false},
		{"slot": 101, "team": 1, "name": "Sable", "class_id": "sentinel", "peer_id": 1, "is_bot": false},
		{"slot": 102, "team": 1, "name": "Cinder", "class_id": "warden", "peer_id": 1, "is_bot": false},
		{"slot": 103, "team": 1, "name": "Drift", "class_id": "support", "peer_id": 1, "is_bot": false},
	]
	Game.match_stats = {
		0: {"kills": 2, "deaths": 3, "damage": 310.0},
		1: {"kills": 9, "deaths": 1, "damage": 1540.0},
		2: {"kills": 4, "deaths": 3, "damage": 800.0},
		3: {"kills": 0, "deaths": 4, "damage": 120.0},
		100: {"kills": 6, "deaths": 3, "damage": 1100.0},
		101: {"kills": 5, "deaths": 2, "damage": 990.0},
		102: {"kills": 2, "deaths": 4, "damage": 600.0},
		103: {"kills": 1, "deaths": 4, "damage": 200.0},
	}
	# The local player is Kestrel, the MVP. The line under the table has to read the
	# 9-kill match total even though the final round's pawn only holds that round.
	var me := _make_pawn("ranger")
	me.slot = 1
	Game.pawns = [me]
	Game.local_pawn = me
	# The match state is the guest's only source: pin the wire values the report reads.
	var wire: Array = Game._public_roster()
	var wire_mine: Dictionary = {}
	for entry in wire:
		if int(entry.get("slot", -1)) == 1:
			wire_mine = entry
	check(int(wire_mine.get("kills", -1)) == 9
		and int(wire_mine.get("deaths", -1)) == 1
		and is_equal_approx(float(wire_mine.get("damage", 0.0)), 1540.0),
		"the match state carries the real per-slot totals (%s)" % str(wire_mine))
	var layer := CanvasLayer.new()
	add_child(layer)
	var ui := _instantiate_ui("res://ui/overlays.gd", layer)
	if ui != null:
		ui.fill_result()
		# Sizing is the one part of the look a headless run can still measure: the panel
		# has to fit the 1280x720 capture box, not only the default window.
		ui.show_result(true)
		await get_tree().process_frame
		var panel: Control = ui.get("_result_panel")
		var needed := panel.get_combined_minimum_size()
		check(needed.x <= 1280.0 and needed.y <= 720.0, "the report fits a 1280x720 capture (%s)" % str(needed))
		check(panel.size.x <= 1280.0 and panel.size.y <= 720.0, "the laid-out report fits (%s)" % str(panel.size))
		var mvp_line: Label = ui.get("_mvp_line")
		check(mvp_line != null and "Kestrel" in mvp_line.text,
			"the report names the MVP (%s)" % (mvp_line.text if mvp_line != null else "no label"))
		var rows: Array = ui.get("_team_rows")
		check(rows.size() == 2 and rows[0].size() >= 4 and rows[1].size() >= 4,
			"the report has four rows a side")
		if rows.size() == 2 and rows[0].size() >= 4 and rows[1].size() >= 4:
			var mvp_cells: Dictionary = rows[0][1]
			var mvp_name: Label = mvp_cells["name"]
			var mvp_kills: Label = mvp_cells["kills"]
			check("MVP" in mvp_name.text, "the MVP row is marked (%s)" % mvp_name.text)
			check(mvp_kills.text == "9", "the row reads the match total, not one round (%s)" % mvp_kills.text)
			var enemy_name: Label = rows[1][0]["name"]
			check(enemy_name.text == "Vulture", "the enemy table is filled too (%s)" % enemy_name.text)
			var chips: Array = ui.get("_round_chip_labels")
			check(chips.size() >= 7 and chips[0].text == "1" and chips[2].text == "3",
				"the round strip numbers every round (%d chips)" % chips.size())
			var chip_nodes: Array = ui.get("_round_chips")
			var want: Array = overlays_script.round_chip_colors(7, history)
			var painted := true
			for i in 3:
				var chip: PanelContainer = chip_nodes[i]
				var box := chip.get_theme_stylebox("panel") as StyleBoxFlat
				if box == null or box.bg_color != want[i]:
					painted = false
			check(painted, "the round strip paints each chip with its round's colour")
			var local_line: Label = ui.get("_result_stats")
			check(local_line != null and "9 kills" in local_line.text,
				"the local line reads the match total, not the last pawn (%s)" % (local_line.text if local_line != null else "no label"))
		ui.show_result(false)
		ui.queue_free()
	Game.local_pawn = null
	Game.pawns = []
	me.queue_free()
	await get_tree().process_frame
	layer.queue_free()
	await get_tree().process_frame

	Game.roster = prev_roster
	Game.match_stats = prev_stats
	Game.scores = prev_scores
	Game.round_history = prev_history
	Game.round_index = prev_round
	Game.match_winner = prev_winner
	Game.phase = prev_phase
	Game.phase_time = prev_time
	Game.mode = prev_mode
	Game.local_pawn = prev_local
	Game.pawns = prev_pawns


# --- hud: the top-bar score pips --------------------------------------------

## Scorelines a match actually reaches at rounds_to_win 4, plus 4-4, which asks for more pips
## than a team has slots: the row has to clamp instead of spilling into the other team.
const SCORELINES := [[0, 0], [1, 0], [0, 1], [3, 2], [2, 3], [3, 3], [4, 4]]


## Each team's pips live in their own half of the row. The old layout put both teams inside
## the same `rounds_to_win` span, one group shifted by a single gap, so the empty track drew
## twice and every win had a grey notch bitten out of it by the other team's slot. This walks
## the scorelines a match reaches and checks the paint decision, not just the slot geometry.
func _test_score_pips() -> void:
	print("[hud pips]")
	var hud: GDScript = load("res://ui/hud.gd")
	check(hud != null, "the HUD script loads for the pip check")
	if hud == null:
		return
	# rounds_to_win 4 is the shipped mode: every scoreline, both canvas sizes.
	for view_w in [1280.0, 1600.0]:
		for line in SCORELINES:
			_check_pip_row(hud, 4, view_w, line)
	# A mode that needs seven rounds gets the same guarantees on its own narrow matrix.
	for view_w in [1280.0, 1600.0]:
		for line in [[0, 0], [2, 3], [3, 3], [4, 4]]:
			_check_pip_row(hud, 7, view_w, line)


func _check_pip_row(hud: GDScript, need: int, view_w: float, scores: Array) -> void:
	var tag := "%d-%d, %d slots, %d wide" % [int(scores[0]), int(scores[1]), need, int(view_w)]
	var pips: Array = hud.pip_rects(need, view_w, 80.0)
	var colors: Array = hud.pip_colors(need, scores)
	if pips.size() != need * 2 or colors.size() != need * 2:
		check(false, "%s: %d slots and %d colours, want %d each" % [tag, pips.size(), colors.size(), need * 2])
		return
	# Geometry: every slot on screen, none sharing a pixel with another.
	var off_screen := 0
	var overlaps := 0
	for i in pips.size():
		var r: Rect2 = pips[i]
		if r.position.x < 0.0 or r.end.x > view_w:
			off_screen += 1
		for j in range(i + 1, pips.size()):
			if r.intersects(pips[j]):
				overlaps += 1
	check(off_screen == 0, "%s: %d slot(s) off screen" % [tag, off_screen])
	check(overlaps == 0, "%s: %d slot pair(s) overlap" % [tag, overlaps])
	# Paint: a slot carries its team's colour exactly when that team has won a round for it,
	# and the track otherwise, so the filled count is the scoreline.
	var filled := [0, 0]
	var wrong := 0
	var first_wrong := ""
	for i in colors.size():
		var team := 0 if i < need else 1
		var slot := i if i < need else i - need
		var got: Color = colors[i]
		var want: Color = UIStyle.TEAM[team] if slot < int(scores[team]) else hud.PIP_TRACK
		if got == UIStyle.TEAM[team]:
			filled[team] += 1
		elif got != hud.PIP_TRACK:
			wrong += 1
			if first_wrong == "":
				first_wrong = "slot %d of team %d is neither track nor a team colour" % [slot, team]
		if got != want:
			wrong += 1
			if first_wrong == "":
				first_wrong = "slot %d of team %d is %s, want %s" % [slot, team, str(got), str(want)]
	check(wrong == 0, "%s: %d pip(s) wrong (%s)" % [tag, wrong, first_wrong])
	check(filled[0] == clampi(int(scores[0]), 0, need), "%s: team 0 fills %d slots, want %d" % [tag, filled[0], clampi(int(scores[0]), 0, need)])
	check(filled[1] == clampi(int(scores[1]), 0, need), "%s: team 1 fills %d slots, want %d" % [tag, filled[1], clampi(int(scores[1]), 0, need)])
	# Own side: no team colour may land in the other team's group, and no win may paint a slot
	# past the gap. This also proves the two groups never run into each other.
	var crossed := 0
	var right_of_a := -INF
	var left_of_b := INF
	for i in pips.size():
		var r: Rect2 = pips[i]
		if i < need:
			right_of_a = maxf(right_of_a, r.end.x)
			if colors[i] == UIStyle.TEAM[1]:
				crossed += 1
		else:
			left_of_b = minf(left_of_b, r.position.x)
			if colors[i] == UIStyle.TEAM[0]:
				crossed += 1
	check(crossed == 0, "%s: %d pip(s) painted on the other team's side" % [tag, crossed])
	check(right_of_a < left_of_b, "%s: the two team rows run into each other" % tag)
	# Each group fills from its outside edge: slot 0 is the outermost pip.
	check((pips[0] as Rect2).position.x < (pips[need - 1] as Rect2).position.x, "%s: team 0 does not fill outwards" % tag)
	check((pips[need] as Rect2).position.x > (pips[need * 2 - 1] as Rect2).position.x, "%s: team 1 does not fill outwards" % tag)


# --- loadout: picking abilities ---------------------------------------------

## Two of three abilities is a choice, so a click has to be able to clear a slot: the old
## handler refilled the slot it had just emptied (the pool loop reached the removed ability
## first), the same box came back ticked, and a class was stuck with its opening pair.
func _test_ability_pick() -> void:
	print("[ability pick]")
	var layer := CanvasLayer.new()
	add_child(layer)
	var previous_phase := Game.phase
	var previous_loadout := Game.local_loadout
	Game.phase = Game.Phase.LOADOUT
	Game.mode = Db.mode("elimination")
	Game.local_loadout = Db.default_loadout("vanguard")
	Game.local_loadout.sanitize()

	var panel = _instantiate_ui("res://ui/loadout.gd", layer)
	check(panel != null, "loadout panel built for the ability check")
	if panel != null:
		panel.refresh()
		var lo: Loadout = panel.loadout
		var boxes: Array = panel.get("_abilities_page").get("_ability_checks")
		var deploy: Button = panel.get("_deploy")
		var hint: Label = panel.get("_ability_hint")
		var cls: ClassDef = Db.classes[lo.class_id]
		check(cls.abilities.size() == 4, "the class offers four abilities (got %d)" % cls.abilities.size())
		check(boxes.size() == cls.abilities.size(), "the panel shows one box per ability (got %d)" % boxes.size())
		check(lo.ability_ids.size() == 2, "a loadout opens with two abilities")
		check(deploy != null and not deploy.disabled, "deploy is available for a full kit")
		check(hint != null and not hint.visible, "no hint while both slots are filled")

		# Clear one: the slot stays open and the same box stays unticked.
		(boxes[0] as CheckBox).button_pressed = false
		check(lo.ability_ids.size() == 1, "unselecting an ability leaves the slot open (got %d)" % lo.ability_ids.size())
		check(not (boxes[0] as CheckBox).button_pressed, "the box the player cleared stays cleared")
		check(deploy.disabled, "deploy waits for the second ability")
		check(hint.visible and hint.text != "", "the panel says which slot is open")

		# Fill it with a different one: the cleared ability must not come back with it.
		(boxes[2] as CheckBox).button_pressed = true
		check(lo.ability_ids.has(str(cls.abilities[2])), "the newly picked ability is equipped")
		check(not lo.ability_ids.has(str(cls.abilities[0])), "the cleared ability stays unequipped (%s)" % str(lo.ability_ids))
		check(lo.ability_ids.size() == 2, "two abilities are equipped again")
		check(not deploy.disabled, "deploy comes back with a full kit")

		# A third pick while two are equipped replaces the oldest, not the newest.
		(boxes[0] as CheckBox).button_pressed = true
		check(lo.ability_ids.has(str(cls.abilities[0])), "the newest pick is equipped")
		check(not lo.ability_ids.has(str(cls.abilities[1])), "the oldest pick made room (%s)" % str(lo.ability_ids))
		check(lo.ability_ids.size() == 2, "still exactly two abilities")
		check(not (boxes[1] as CheckBox).button_pressed, "the evicted box is unticked")
		check(lo.is_valid(), "the edited loadout is still valid")

		# Every class can reach its third ability, not just the one under test.
		for cid in Db.class_order:
			var c: ClassDef = Db.classes[cid]
			if c.abilities.size() < 3:
				continue
			var probe := Loadout.new(str(cid), str(c.weapons[0]))
			probe.ability_ids = [str(c.abilities[0]), str(c.abilities[2])]
			probe.sanitize()
			check(probe.ability_ids == [str(c.abilities[0]), str(c.abilities[2])],
				"%s keeps the two abilities that were picked (%s)" % [cid, str(probe.ability_ids)])

	Game.phase = previous_phase
	Game.local_loadout = previous_loadout
	layer.queue_free()
	await get_tree().process_frame


## The loadout is one screen with four pages: a hub that shows the whole kit and the
## three section screens that replace it. Checks the swap itself, that a class pick
## resets the kit the hub then shows, that ultimate and passive are set from the hub,
## and that deploy follows the ability slots wherever they were filled.
func _test_loadout_pages() -> void:
	print("[loadout pages]")
	var layer := CanvasLayer.new()
	add_child(layer)
	var previous_phase := Game.phase
	var previous_loadout := Game.local_loadout
	Game.phase = Game.Phase.LOADOUT
	Game.mode = Db.mode("elimination")
	Game.local_loadout = Db.default_loadout("vanguard")
	Game.local_loadout.sanitize()

	var panel = _instantiate_ui("res://ui/loadout.gd", layer)
	check(panel != null, "loadout panel built for the page check")
	if panel == null:
		Game.phase = previous_phase
		Game.local_loadout = previous_loadout
		layer.queue_free()
		return
	panel.visible = true
	panel.refresh()
	await get_tree().process_frame
	await get_tree().process_frame

	var pages: Dictionary = panel.get("_pages")
	var host: Control = panel.get("_page_host")
	var back: Button = panel.get("_back")
	check(pages.size() == 4, "the loadout has four pages (got %d)" % pages.size())
	if pages.size() == 4:
		check(str(panel.get("_page")) == "main", "the loadout opens on the hub")
		check(_visible_pages(pages) == ["main"], "only the hub is visible at open (%s)" % str(_visible_pages(pages)))
		check(not back.visible, "the hub has no back button")
		check((pages["main"] as Control).size == host.size and host.size.x > 0.0,
			"the hub fills the page host (%s of %s)" % [str((pages["main"] as Control).size), str(host.size)])

		# Each section replaces the hub, fills the same box and offers a way back.
		for name in ["class", "abilities", "weapons"]:
			var action: Button = panel.get("_%s_action" % name)
			check(action != null and action.is_visible_in_tree(), "the hub shows the %s action" % name)
			if action == null:
				continue
			action.pressed.emit()
			check(str(panel.get("_page")) == name, "%s opens from the hub" % name)
			var shown := _visible_pages(pages)
			check(shown == [name], "%s replaces the hub (%s)" % [name, str(shown)])
			check((pages[name] as Control).size == host.size, "the %s page fills the host" % name)
			check(back.visible, "the %s page offers a back button" % name)
			back.pressed.emit()
			check(str(panel.get("_page")) == "main", "back returns from %s to the hub" % name)
			check(_visible_pages(pages) == ["main"], "back leaves only the hub visible")

	var lo: Loadout = panel.loadout
	var cls: ClassDef = Db.classes.get(lo.class_id, null)
	check(cls != null, "the loadout holds a class that resolves")
	if cls != null:
		# The hub reads the kit it is holding.
		var class_line: Label = panel.get("_class_summary")
		check(class_line.text.begins_with(cls.display_name.to_upper()), "the hub names the class (%s)" % class_line.text)
		check(class_line.text.contains("%d armour" % cls.armor), "the hub prints the armour pool (%s)" % class_line.text)
		check((panel.get("_role_line") as Label).text.begins_with("SQUAD ROLE"), "the hub prints the squad role")
		var abilities_line: Label = panel.get("_abilities_summary")
		var first_gadget: GadgetDef = Db.gadget(str(lo.ability_ids[0]))
		check(first_gadget != null and abilities_line.text.contains(first_gadget.display_name),
			"the hub names an equipped ability (%s)" % abilities_line.text)
		var weapons_line: Label = panel.get("_weapons_summary")
		check(weapons_line.text.contains(Db.weapons[lo.weapon_id].display_name.to_upper()),
			"the hub names the primary (%s)" % weapons_line.text)
		check(weapons_line.text.contains(Db.weapons[lo.secondary_id].display_name.to_upper()),
			"the hub names the secondary (%s)" % weapons_line.text)

		# Ultimate and passive are chosen on the hub, not behind a section.
		var ultimate: OptionButton = panel.get("_ultimate_option")
		var uids: Array = Db.ultimates_for_class(lo.class_id)
		var upick := 1 if str(uids[0]) == lo.ultimate_id else 0
		ultimate.item_selected.emit(upick)
		check(lo.ultimate_id == str(uids[upick]), "the hub ultimate pick stores (%s)" % lo.ultimate_id)
		check((panel.get("_ultimate_desc") as Label).text.begins_with(Db.ultimate(lo.ultimate_id).description),
			"the hub describes the chosen ultimate")
		var passive: OptionButton = panel.get("_passive_option")
		passive.item_selected.emit(2)
		check(lo.passive == Loadout.PASSIVES[2], "the hub passive pick stores (%s)" % lo.passive)

		# A class pick resets the kit and returns to the hub, which follows it.
		var other := ""
		for cid in Db.class_order:
			if str(cid) != lo.class_id:
				other = str(cid)
				break
		var class_page: Node = pages["class"]
		(panel.get("_class_action") as Button).pressed.emit()
		var buttons: Dictionary = class_page.get("_class_buttons")
		check(buttons.size() == Db.class_order.size(), "the class page lists every class (%d)" % buttons.size())
		var current_card: Button = buttons.get(lo.class_id, null)
		check(current_card != null and current_card.text == "SELECTED" and current_card.disabled,
			"the class page marks the class in play")
		check(other != "" and buttons.has(other), "the class page offers another class")
		if other != "" and buttons.has(other):
			# A class the player has never set up opens on its defaults; what a class that
			# does have a saved kit opens on is the persistence test's business.
			Profile.saved_loadouts.erase(other)
			(buttons[other] as Button).pressed.emit()
			lo = panel.loadout
			check(lo.class_id == other, "picking a class applies it (%s)" % lo.class_id)
			check(str(panel.get("_page")) == "main", "picking a class returns to the hub")
			var fresh: ClassDef = Db.classes[other]
			check(lo.weapon_id == str(fresh.weapons[0]), "a new class carries its own primary (%s)" % lo.weapon_id)
			check(lo.ability_ids == fresh.abilities.slice(0, 2),
				"a new class starts on its own abilities (%s)" % str(lo.ability_ids))
			check(lo.ultimate_id == Db.default_ultimate(other), "a new class starts on its own ultimate (%s)" % lo.ultimate_id)
			check(lo.attachments.is_empty() and lo.secondary_attachments.is_empty(),
				"a new class clears the old attachments")
			check(class_line.text.begins_with(fresh.display_name.to_upper()),
				"the hub follows the class pick (%s)" % class_line.text)
			check((class_page.get("_class_buttons") as Dictionary).has(other), "the class page rebuilt its cards")

		# The footer and the ability screen agree about an open slot, wherever it was filled.
		var deploy: Button = panel.get("_deploy")
		var hint: Label = panel.get("_ability_hint")
		check(not deploy.disabled, "deploy is available after the class reset")
		(panel.get("_abilities_action") as Button).pressed.emit()
		check(str(panel.get("_page")) == "abilities", "the abilities page opens for the slot check")
		var boxes: Array = pages["abilities"].get("_ability_checks")
		var live: ClassDef = Db.classes[lo.class_id]
		check(boxes.size() == live.abilities.size(),
			"the abilities page shows one box per ability (%d)" % boxes.size())
		var equipped := -1
		for i in boxes.size():
			if (boxes[i] as CheckBox).button_pressed:
				equipped = i
				break
		check(equipped >= 0, "the abilities page opens with a ticked ability")
		if equipped >= 0:
			(boxes[equipped] as CheckBox).button_pressed = false
			check(lo.ability_ids.size() == 1, "clearing an ability leaves one slot open (%d)" % lo.ability_ids.size())
			check(deploy.disabled, "deploy waits while a slot is open")
			check(hint.visible and hint.text.contains("1 more"), "the footer names the open slot (%s)" % hint.text)
			var filled := false
			for i in boxes.size():
				var cb: CheckBox = boxes[i]
				if cb.visible and not cb.button_pressed:
					cb.button_pressed = true
					filled = true
					break
			check(filled and lo.ability_ids.size() == 2, "another ability closes the slot (%s)" % str(lo.ability_ids))
			check(not deploy.disabled, "deploy comes back with a full kit")
			check(not hint.visible, "the footer warning clears with the slot")
			check(lo.is_valid(), "the edited loadout is still valid")
		back.pressed.emit()
		check(str(panel.get("_page")) == "main", "back returns to the hub after the slot check")

		# Every fresh loadout phase — the next round, or a new match after leaving one —
		# opens on the hub and rebinds the draft to the kit the match is carrying.
		(panel.get("_weapons_action") as Button).pressed.emit()
		check(str(panel.get("_page")) == "weapons", "a section is open before the new phase")
		var saved_passive := Game.local_loadout.passive
		lo.passive = Loadout.PASSIVES[0] if saved_passive != Loadout.PASSIVES[0] else Loadout.PASSIVES[1]
		var dirty := lo.passive
		check(dirty != saved_passive, "the draft carries a pick the match does not have")
		Game.phase = Game.Phase.LIVE
		await get_tree().process_frame
		Game.phase = Game.Phase.LOADOUT
		await get_tree().process_frame
		await get_tree().process_frame
		check(str(panel.get("_page")) == "main", "a new loadout phase opens on the hub")
		check(_visible_pages(pages) == ["main"],
			"a new loadout phase shows only the hub (%s)" % str(_visible_pages(pages)))
		check(panel.loadout != lo, "a new loadout phase rebinds the draft")
		check(panel.loadout.passive == saved_passive,
			"a new loadout phase drops the un-deployed pick (%s, expected %s)" % [panel.loadout.passive, saved_passive])

	Game.phase = previous_phase
	Game.local_loadout = previous_loadout
	layer.queue_free()
	await get_tree().process_frame


## A kit belongs to its class. Switching away and back, and relaunching the game, both come
## back to what the player set up on that class rather than to its defaults, and the kits
## survive a trip through the profile file.
func _test_loadout_persistence() -> void:
	print("[loadout persistence]")
	var layer := CanvasLayer.new()
	add_child(layer)
	var previous_phase := Game.phase
	var previous_loadout := Game.local_loadout
	Game.phase = Game.Phase.LOADOUT
	Game.mode = Db.mode("elimination")
	Game.local_loadout = null
	Profile.saved_loadouts.erase("ranger")
	Profile.saved_loadouts.erase("vanguard")
	Profile.last_class = "ranger"
	Game._prepare_local_loadout()
	check(Game.local_loadout != null and Game.local_loadout.class_id == "ranger",
		"a launch opens the class that was last in play")
	check(Game.local_loadout != null and Game.local_loadout.ultimate_id == Db.default_ultimate("ranger"),
		"a class that was never set up opens on its defaults")

	var panel = _instantiate_ui("res://ui/loadout.gd", layer)
	check(panel != null, "loadout panel built for the persistence check")
	if panel == null:
		Game.phase = previous_phase
		Game.local_loadout = previous_loadout
		layer.queue_free()
		return
	panel.visible = true
	panel.refresh()
	await get_tree().process_frame
	await get_tree().process_frame

	var pages: Dictionary = panel.get("_pages")
	var lo: Loadout = panel.loadout
	var uids: Array = Db.ultimates_for_class("ranger")
	check(uids.size() >= 2, "the ranger offers more than one ultimate to pick between")
	var upick := 1 if str(uids[0]) == lo.ultimate_id else 0
	var ranger_ultimate := str(uids[upick])
	(panel.get("_ultimate_option") as OptionButton).item_selected.emit(upick)
	check(lo.ultimate_id == ranger_ultimate, "the ranger ultimate is picked on the hub (%s)" % lo.ultimate_id)
	var passive_index := 2
	(panel.get("_passive_option") as OptionButton).item_selected.emit(passive_index)
	check(lo.passive == Loadout.PASSIVES[passive_index], "the ranger passive is picked on the hub")
	check(Profile.saved_loadouts.has("ranger"), "a pick is written to the profile as it is made")
	var stored: Dictionary = Profile.saved_loadouts.get("ranger", {})
	check(str(stored.get("ultimate_id", "")) == ranger_ultimate, "the ranger ultimate reaches the profile")
	check(str(stored.get("passive", "")) == Loadout.PASSIVES[passive_index], "the ranger passive reaches the profile")

	# Switching away keeps the class being left and opens the new class on its own kit.
	var class_page: Node = pages["class"]
	var buttons: Dictionary = class_page.get("_class_buttons")
	(panel.get("_class_action") as Button).pressed.emit()
	(buttons["vanguard"] as Button).pressed.emit()
	check(panel.loadout.class_id == "vanguard", "the switch lands on the vanguard (%s)" % panel.loadout.class_id)
	check(panel.loadout.ultimate_id == Db.default_ultimate("vanguard"),
		"a class first picked opens on its own defaults (%s)" % panel.loadout.ultimate_id)
	check(panel.loadout.passive == Db.default_loadout("vanguard").passive,
		"the new class does not inherit the old passive (%s)" % panel.loadout.passive)
	check(Profile.saved_loadouts.has("vanguard"), "the new class gets its own slot in the profile")
	check(Profile.last_class == "vanguard", "the class in play is stored (%s)" % Profile.last_class)
	var vids: Array = Db.ultimates_for_class("vanguard")
	var vpick := 1 if str(vids[0]) == panel.loadout.ultimate_id else 0
	var vanguard_ultimate := str(vids[vpick])
	(panel.get("_ultimate_option") as OptionButton).item_selected.emit(vpick)
	check(panel.loadout.ultimate_id == vanguard_ultimate, "the vanguard ultimate is picked on the hub")

	# Switching back restores the ranger's own kit, untouched by the vanguard's.
	(panel.get("_class_action") as Button).pressed.emit()
	(buttons["ranger"] as Button).pressed.emit()
	check(panel.loadout.class_id == "ranger", "the switch back lands on the ranger (%s)" % panel.loadout.class_id)
	check(panel.loadout.ultimate_id == ranger_ultimate,
		"the ranger ultimate came back (%s, expected %s)" % [panel.loadout.ultimate_id, ranger_ultimate])
	check(panel.loadout.passive == Loadout.PASSIVES[passive_index],
		"the ranger passive came back (%s)" % panel.loadout.passive)
	check(str((Profile.saved_loadouts.get("vanguard", {}) as Dictionary).get("ultimate_id", "")) == vanguard_ultimate,
		"the vanguard kept its own pick while the ranger was back in play")
	check(Profile.last_class == "ranger", "the class in play follows the switch (%s)" % Profile.last_class)

	# A relaunch is a fresh process with no local loadout at all.
	Game.local_loadout = null
	Game._prepare_local_loadout()
	check(Game.local_loadout != null and Game.local_loadout.class_id == "ranger",
		"a relaunch opens the class that was last in play")
	check(Game.local_loadout != null and Game.local_loadout.ultimate_id == ranger_ultimate,
		"a relaunch restores the saved ultimate (%s)" % (Game.local_loadout.ultimate_id if Game.local_loadout != null else ""))
	check(Game.local_loadout != null and Game.local_loadout.passive == Loadout.PASSIVES[passive_index],
		"a relaunch restores the saved passive")

	# And the kits really are on disk: what save() wrote is what _load() reads back.
	Profile.save()
	check(FileAccess.file_exists(Profile.path), "the profile is written to %s" % Profile.path)
	Profile.saved_loadouts = {}
	Profile.last_class = "ranger"
	Profile._load()
	check(Profile.saved_loadouts.has("ranger") and Profile.saved_loadouts.has("vanguard"),
		"a reload brings every saved kit back")
	check(Profile.last_class == "ranger", "a reload remembers the class in play (%s)" % Profile.last_class)
	var reloaded: Loadout = Profile.loadout_for_class("ranger")
	check(reloaded.ultimate_id == ranger_ultimate, "a reload restores the ultimate from disk (%s)" % reloaded.ultimate_id)
	check(reloaded.passive == Loadout.PASSIVES[passive_index], "a reload restores the passive from disk (%s)" % reloaded.passive)

	Game.phase = previous_phase
	Game.local_loadout = previous_loadout
	layer.queue_free()
	await get_tree().process_frame


func _visible_pages(pages: Dictionary) -> Array:
	var out: Array = []
	for key in pages:
		if (pages[key] as Control).is_visible_in_tree():
			out.append(str(key))
	return out


# --- movement ---------------------------------------------------------------

# --- weapon part spacing ----------------------------------------------------

## Every attachment must change the model it is mounted on: the look is recorded in
## the stats, and a weapon built with that one option differs from the same weapon with
## nothing mounted. Measured on an AR, where every option fits, so an option that
## quietly builds the base shape fails instead of shipping.
func _test_attachment_models() -> void:
	print("[attachment models]")
	var holder := Node3D.new()
	add_child(holder)
	var ar: WeaponDef = Db.weapons["ar"]

	var bare := _mounted_gun(holder, ar, null)
	await get_tree().process_frame
	check(bare.magazine != null and bare.foregrip != null, "the AR has a magazine and a foregrip to measure")
	var base_len := bare.overall_length
	var base_sight := bare.sight_height
	var base_mag := _node_aabb(bare.magazine).size
	var base_device := _node_aabb(bare.find_child("MuzzleDevice", true, false)).size
	var base_tube := _node_aabb(bare.find_child("BarrelTube", true, false)).size
	var base_tilt := bare.foregrip.rotation.x if bare.foregrip != null else 0.0
	bare.queue_free()
	await get_tree().process_frame

	var measured := 0
	for aid in Db.attachment_order:
		var att: AttachmentDef = Db.attachments[aid]
		check(not att.look.is_empty(), "attachment %s declares a look" % aid)
		var stats := ComputedStats.build(ar, [att], "")
		check(str(stats.attachment_looks.get(att.slot, "")) == att.look,
			"attachment %s records its look in the stats" % aid)
		var gun := _mounted_gun(holder, ar, att)
		await get_tree().process_frame
		measured += 1
		match att.slot:
			"barrel":
				var tube := _node_aabb(gun.find_child("BarrelTube", true, false)).size
				check(absf(gun.overall_length - base_len) > 0.01 or (tube - base_tube).length() > 0.003,
					"barrel %s changes the model (%s)" % [aid, att.look])
			"muzzle":
				var dev := _node_aabb(gun.find_child("MuzzleDevice", true, false)).size
				check((dev - base_device).length() > 0.003,
					"muzzle %s changes the model (%s)" % [aid, att.look])
			"optic":
				check(absf(gun.sight_height - base_sight) > 0.004,
					"optic %s changes the model (%s)" % [aid, att.look])
			"grip":
				check(gun.foregrip != null and absf(gun.foregrip.rotation.x - base_tilt) > 0.05,
					"grip %s changes the model (%s)" % [aid, att.look])
				var gap := _aabb_gap(_node_aabb(gun.magazine), _node_aabb(gun.foregrip))
				check(gap > 0.02, "grip %s leaves the magazine clear (%.3f m)" % [aid, gap])
			"mag":
				var mag := _node_aabb(gun.magazine).size
				check((mag - base_mag).length() > 0.004,
					"mag %s changes the model (%s)" % [aid, att.look])
		gun.queue_free()
		await get_tree().process_frame
	check(measured >= 16, "every attachment was built on a weapon (%d)" % measured)

	# Grip options also change a sidearm, where a bare pistol has no foregrip at all.
	var pistol: WeaponDef = Db.weapons["pistol"]
	var sidearm := _mounted_gun(holder, pistol, null)
	await get_tree().process_frame
	check(sidearm.foregrip == null, "a bare pistol has no foregrip")
	sidearm.queue_free()
	await get_tree().process_frame
	for aid in Db.attachment_order:
		var grip: AttachmentDef = Db.attachments[aid]
		if grip.slot != "grip":
			continue
		var gun := _mounted_gun(holder, pistol, grip)
		await get_tree().process_frame
		check(gun.foregrip != null, "grip %s fits a pistol" % aid)
		var gap := _aabb_gap(_node_aabb(gun.magazine), _node_aabb(gun.foregrip))
		check(gap > 0.005, "pistol grip %s clears the magazine (%.3f m)" % [aid, gap])
		gun.queue_free()
		await get_tree().process_frame

	holder.queue_free()
	await get_tree().process_frame


## One weapon built with (at most) one attachment mounted, added under `holder`.
func _mounted_gun(holder: Node3D, def: WeaponDef, att: AttachmentDef) -> GunModel:
	var list: Array = [] if att == null else [att]
	var gun := GunModel.build(ComputedStats.build(def, list, ""), Color(0.2, 0.85, 1.0))
	holder.add_child(gun)
	return gun


## World-space box around a node and everything under it.
func _node_aabb(node: Node3D) -> AABB:
	if node == null:
		return AABB()
	var out := AABB()
	var started := false
	for mi in _node_meshes(node):
		var box: AABB = mi.global_transform * mi.get_aabb()
		out = box if not started else out.merge(box)
		started = true
	return out


func _node_meshes(node: Node) -> Array:
	var found: Array = []
	if node is MeshInstance3D:
		found.append(node)
	for child in node.get_children():
		found.append_array(_node_meshes(child))
	return found


## Closest distance between two boxes, zero when they overlap, -1 when one is empty.
func _aabb_gap(a: AABB, b: AABB) -> float:
	if a.size == Vector3.ZERO or b.size == Vector3.ZERO:
		return -1.0
	var d := Vector3(
		maxf(0.0, maxf(a.position.x - b.end.x, b.position.x - a.end.x)),
		maxf(0.0, maxf(a.position.y - b.end.y, b.position.y - a.end.y)),
		maxf(0.0, maxf(a.position.z - b.end.z, b.position.z - a.end.z)))
	return d.length()


## A magazine has to clear the handles. Every offset in the weapon model is a fraction of
## the receiver length, and a short receiver leaves no room between the magwell and the
## pistol grip: the pistol's magazine sat 38 mm inside its own grip, and the SMG, the Arc
## and the beam guns ran into theirs, because nothing measured the distance. The magazine
## and the magwell it sits in are now pulled forward until MAG_GRIP_CLEARANCE exists, and
## the pawn's hands take the grips instead of the weapon's origin so neither lands on it.
func _test_weapon_gaps() -> void:
	print("[weapon gaps]")
	var holder := Node3D.new()
	add_child(holder)
	var tight := 99.0
	var tight_id := ""
	var mags := 0
	for id in Db.weapon_order:
		var def := Db.weapons.get(str(id)) as WeaponDef
		if def == null:
			continue
		var gun := GunModel.build(ComputedStats.build(def, [], ""), Color(0.2, 0.85, 1.0))
		holder.add_child(gun)
		await get_tree().process_frame
		check(gun.grip != null, "%s has a grip to measure against" % id)
		var mag := _node_aabb(gun.magazine)
		if mag.size != Vector3.ZERO:
			mags += 1
			var gap := _aabb_gap(mag, _node_aabb(gun.grip))
			check(gap > 0.012, "%s magazine clears the pistol grip (%.3f m)" % [id, gap])
			if gap < tight:
				tight = gap
				tight_id = str(id)
			if gun.foregrip != null:
				var fg := _aabb_gap(mag, _node_aabb(gun.foregrip))
				check(fg > 0.02, "%s magazine clears the foregrip (%.3f m)" % [id, fg])
		gun.queue_free()
		await get_tree().process_frame
	check(mags >= 10, "every weapon that carries a magazine was measured (%d)" % mags)
	print("  tightest magazine gap %.3f m (%s)" % [tight, tight_id])

	# Third person: neither hand sits on the magazine either.
	var model := PawnModel.new()
	holder.add_child(model)
	model.build(Db.classes["vanguard"], Color(0.3, 0.6, 1.0), Db.default_loadout("vanguard"), "Gap")
	await get_tree().process_frame
	await get_tree().process_frame
	var pgun: Node3D = model.get("_gun")
	var pmag := _node_aabb(pgun.magazine)
	var gap_l := _aabb_gap(pmag, _node_aabb(model.get("_hand_l")))
	var gap_r := _aabb_gap(pmag, _node_aabb(model.get("_hand_r")))
	check(gap_l > 0.005, "the support hand clears the magazine (%.3f m)" % gap_l)
	check(gap_r > 0.005, "the firing hand clears the magazine (%.3f m)" % gap_r)
	print("  hands: support %.3f m, firing %.3f m" % [gap_l, gap_r])
	holder.queue_free()
	await get_tree().process_frame


# --- physics robustness -----------------------------------------------------

## A bare room: floor slab, optional ceiling, optional thin platform.
func _make_room(gap: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = Kit.WORLD_LAYER
	body.collision_mask = 0
	add_child(body)
	var floor_cs := CollisionShape3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(24, 1, 24)
	floor_cs.shape = floor_shape
	floor_cs.position = Vector3(0, -0.5, 0)
	body.add_child(floor_cs)
	if gap > 0.0:
		var ceil_cs := CollisionShape3D.new()
		var ceil_shape := BoxShape3D.new()
		ceil_shape.size = Vector3(8, 0.4, 8)
		ceil_cs.shape = ceil_shape
		ceil_cs.position = Vector3(0, gap + 0.2, 0)
		body.add_child(ceil_cs)
	return body


## Physics bugs a player actually feels: the body must never end up inside or under the
## level. Standing up is a stance change the solver has to resolve, and a floor snap is a
## downward teleport search, so both can push a capsule through the floor if they are not
## bounded by the geometry they happen in.
func _test_physics_robustness() -> void:
	print("[physics robustness]")

	# 1. Standing up under a ceiling that a standing pawn does not fit under. Growing the
	#    capsule into the ceiling made the solver shove the body downward (it settled 17 cm
	#    inside the floor slab). The stance has to wait for headroom instead.
	var room := _make_room(1.5)
	await get_tree().physics_frame
	var pawn := _make_pawn("vanguard")
	pawn.global_position = Vector3(0, 0.05, 0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	pawn.intent.wish_crouch = true
	for i in 25:
		await get_tree().physics_frame
	check(pawn.crouch_frac > 0.9, "pawn crouches under a low ceiling (%.2f)" % pawn.crouch_frac)
	pawn.intent.wish_crouch = false
	var lowest := 99.0
	for i in 40:
		await get_tree().physics_frame
		lowest = minf(lowest, pawn.global_position.y)
	check(pawn.crouch_frac > 0.85, "a pawn stays crouched while the ceiling is too low (%.2f)" % pawn.crouch_frac)
	check(lowest > -0.06, "standing up under a ceiling must not sink the body (y=%.3f)" % lowest)
	check(pawn.global_position.y > -0.06, "the body is still on the floor (y=%.3f)" % pawn.global_position.y)
	pawn.queue_free()
	room.queue_free()
	await get_tree().physics_frame

	# 2. Headroom returns once the pawn walks out: it may stand again.
	var room2 := _make_room(0.0)
	await get_tree().physics_frame
	var pawn2 := _make_pawn("ranger")
	pawn2.global_position = Vector3(0, 0.05, 0)
	await get_tree().physics_frame
	pawn2.intent.wish_crouch = true
	for i in 20:
		await get_tree().physics_frame
	pawn2.intent.wish_crouch = false
	for i in 40:
		await get_tree().physics_frame
	check(pawn2.crouch_frac < 0.05, "a pawn stands back up in the open (%.2f)" % pawn2.crouch_frac)
	check(absf(pawn2.get("_shape").height - Pawn.STAND_HEIGHT) < 0.02, "the standing capsule is restored (%.2f)" % pawn2.get("_shape").height)
	pawn2.queue_free()
	room2.queue_free()
	await get_tree().physics_frame

	# 3. Real map, real walls: sprint into a wall and slide into it. The pawn has to end on
	#    the floor, inside the arena, and still be alive.
	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := host.get_world_3d().direct_space_state
	var sank: Array = []
	var escaped: Array = []
	for spot in [Vector3(-27, 1.1, 0), Vector3(27, 1.1, 0), Vector3(0, 1.1, 27), Vector3(0, 1.1, -27),
			Vector3(-24, 1.1, -24), Vector3(24, 1.1, 24)]:
		for d in [Vector2(0, 1), Vector2(0, -1), Vector2(1, 0), Vector2(-1, 0)]:
			var runner := _make_pawn("ranger")
			runner.global_position = spot
			await get_tree().physics_frame
			await get_tree().physics_frame
			# The floor the pawn is standing on: straight down from just above its feet, so a
			# ceiling over the spot cannot be mistaken for the ground.
			var floor_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				spot + Vector3.UP * 1.4, spot + Vector3.DOWN * 20.0, Kit.WORLD_LAYER))
			var floor_y: float = (floor_hit["position"] as Vector3).y if not floor_hit.is_empty() else spot.y
			runner.intent.move_dir = d
			runner.intent.wish_sprint = true
			for i in 30:
				await get_tree().physics_frame
			runner.intent.wish_slide = true
			var low := 99.0
			for i in 55:
				await get_tree().physics_frame
				low = minf(low, runner.global_position.y)
			if low < floor_y - 0.6:
				sank.append("%s dir %s ended y=%.2f (floor %.2f)" % [str(spot), str(d), low, floor_y])
			var end := runner.global_position
			if absf(end.x) > 33.0 or absf(end.z) > 33.0:
				escaped.append("%s dir %s ended at %s" % [str(spot), str(d), str(end)])
			runner.queue_free()
			await get_tree().physics_frame
	check(sank.is_empty(), "sliding into a wall never puts the body under the floor (%d: %s)" % [sank.size(), str(sank.slice(0, 2))])
	check(escaped.is_empty(), "sliding into a wall never puts the body outside the arena (%d: %s)" % [escaped.size(), str(escaped.slice(0, 2))])

	# 4. The staircase is solid. Its treads used to be 0.6 m slabs hanging over the floor,
	#    leaving a crawlspace under the upper ones that a crouched slide could enter from the
	#    side: a sweep of the whole arena found the only spot where the body shared space with
	#    level geometry, and it was that crawlspace (the body wedged under a tread at y=0).
	#    A full block per tread has no space to get into.
	var hollow: Array = []
	var point_shape := BoxShape3D.new()
	point_shape.size = Vector3(0.1, 0.1, 0.1)
	for s in [1.0, -1.0]:
		for z in [8.6, 9.0, 9.6, 10.2, 10.9]:
			for x in [-3.0, 0.0, 3.0]:
				var spot := Vector3(x, 0.3, z * s)
				var q := PhysicsShapeQueryParameters3D.new()
				q.shape = point_shape
				q.transform = Transform3D(Basis.IDENTITY, spot)
				q.collision_mask = Kit.WORLD_LAYER
				if space.intersect_shape(q, 1).is_empty():
					hollow.append(str(spot))
	check(hollow.is_empty(), "every staircase tread reaches the floor (%d hollow spots, e.g. %s)"
		% [hollow.size(), str(hollow.slice(0, 3))])

	# 5. Sliding into the staircase's side stops at the riser instead of getting under it.
	var under_stairs: Array = []
	for s in [1.0, -1.0]:
		for side in [-1.0, 1.0]:
			var slider := _make_pawn("ranger")
			# z 8.9 is the band where the slab treads left a crouch-height crawlspace.
			slider.global_position = Vector3(side * 5.5, 0.1, 8.9 * s)
			await get_tree().physics_frame
			await get_tree().physics_frame
			slider.intent.move_dir = Vector2(-side, 0)
			slider.intent.wish_sprint = true
			for i in 20:
				await get_tree().physics_frame
			slider.intent.wish_slide = true
			var low := 99.0
			for i in 50:
				await get_tree().physics_frame
				low = minf(low, slider.global_position.y)
			var end := slider.global_position
			# The treads span x -3.5..3.5; a body whose centre stays outside that never got
			# under one (the slab version let it in to x=3.48 and wedged it there).
			if low < -0.1 or absf(end.x) < 3.75:
				under_stairs.append("side %s, stair %s: ended %s, lowest y %.2f" % [str(side), str(s), str(end.snapped(Vector3(0.01, 0.01, 0.01))), low])
			slider.queue_free()
			await get_tree().physics_frame
	check(under_stairs.is_empty(), "a crouched slide cannot get under the staircase (%d: %s)"
		% [under_stairs.size(), str(under_stairs.slice(0, 2))])
	host.queue_free()
	await get_tree().physics_frame


# --- model arms -------------------------------------------------------------

## Both endpoints of a capsule segment, from its node transform and the length it was
## built with.
func _segment_ends(node: Node3D, length: float) -> Array:
	var half := node.basis.y.normalized() * (length * 0.5)
	return [node.position + half, node.position - half]


## The third-person body carries its weapon with both hands, so each sleeve has to start on
## a shoulder pad and end on a grip. It used to be one capsule pinned at chest height and
## swung forward by the walk cycle, which read as floating forearms with a gap under each
## pad. This measures the chain as built: top of the upper arm on the pad, forearm joined at
## the elbow, hand on its grip, and the hold intact while the weapon pitches and the body
## crouches.
func _test_model_arms() -> void:
	print("[model arms]")
	var holder := Node3D.new()
	add_child(holder)
	var model := PawnModel.new()
	holder.add_child(model)
	model.build(Db.classes["vanguard"], Color(0.3, 0.6, 1.0), Db.default_loadout("vanguard"), "Model")
	await get_tree().process_frame
	await get_tree().process_frame

	var gun: Node3D = model.get("_gun")
	var hand_l: MeshInstance3D = model.get("_hand_l")
	var hand_r: MeshInstance3D = model.get("_hand_r")
	check(gun != null and hand_l != null and hand_r != null, "the body carries a weapon with two hands")

	var pads := [model.get("_shoulder_l"), model.get("_shoulder_r")]
	var uppers := [model.get("_upper_l"), model.get("_upper_r")]
	var fores := [model.get("_fore_l"), model.get("_fore_r")]
	for side in 2:
		var pad_center: Vector3 = pads[side].position + Vector3(0, -PawnModel.PAD_DROP, 0)
		var upper_ends := _segment_ends(uppers[side], PawnModel.UPPER_ARM)
		var upper_off := minf(upper_ends[0].distance_to(pad_center), upper_ends[1].distance_to(pad_center))
		var elbow: Vector3 = upper_ends[0] if upper_ends[0].distance_to(pad_center) > upper_ends[1].distance_to(pad_center) else upper_ends[1]
		check(upper_off < 0.03, "arm %d starts on its shoulder pad (%.3f m off)" % [side, upper_off])
		var fore_ends := _segment_ends(fores[side], PawnModel.FOREARM)
		var elbow_off := minf(fore_ends[0].distance_to(elbow), fore_ends[1].distance_to(elbow))
		var wrist: Vector3 = fore_ends[0] if fore_ends[0].distance_to(elbow) > fore_ends[1].distance_to(elbow) else fore_ends[1]
		check(elbow_off < 0.03, "arm %d forearm joins the elbow (%.3f m off)" % [side, elbow_off])
		var hand: MeshInstance3D = hand_l if side == 0 else hand_r
		var wrist_off := wrist.distance_to(hand.position)
		check(wrist_off < 0.02, "hand %d sits at the end of its forearm (%.3f m off)" % [side, wrist_off])

	var stand_pad_y: float = pads[0].position.y - PawnModel.PAD_DROP
	var pad_l: Vector3 = pads[0].position + Vector3(0, -PawnModel.PAD_DROP, 0)
	var grip_l: Vector3 = gun.transform * PawnModel.FOREGRIP_LOCAL
	# The firing hand wraps the weapon's own grip, not its origin, which sits ahead of it.
	var grip_local := Vector3(0, 0, PawnModel.GRIP_BACK)
	if gun.grip != null:
		grip_local += gun.grip.position
	var grip_r: Vector3 = gun.transform * grip_local
	check(pad_l.distance_to(grip_l) < PawnModel.UPPER_ARM + PawnModel.FOREARM,
		"the left arm can reach the handguard (%.3f m for a %.3f m arm)" % [pad_l.distance_to(grip_l), PawnModel.UPPER_ARM + PawnModel.FOREARM])
	check(hand_r.position.distance_to(grip_r) < 0.03, "the right hand holds the weapon's grip (%.3f m off)" % hand_r.position.distance_to(grip_r))
	check(hand_l.position.distance_to(grip_l) < 0.03, "the left hand holds the handguard (%.3f m off)" % hand_l.position.distance_to(grip_l))

	# Weapon pitched up and body folded: the hold has to follow both.
	model.set_aim_pitch(0.5)
	model.set_crouch(1.0)
	await get_tree().process_frame
	grip_r = gun.transform * grip_local
	grip_l = gun.transform * PawnModel.FOREGRIP_LOCAL
	check(hand_r.position.distance_to(grip_r) < 0.04, "the right hand follows the weapon as it pitches (%.3f m off)" % hand_r.position.distance_to(grip_r))
	check(hand_l.position.distance_to(grip_l) < 0.04, "the left hand follows the weapon as it pitches (%.3f m off)" % hand_l.position.distance_to(grip_l))
	var pad_low: Vector3 = pads[0].position + Vector3(0, -PawnModel.PAD_DROP, 0)
	var low_ends := _segment_ends(uppers[0], PawnModel.UPPER_ARM)
	var low_off := minf(low_ends[0].distance_to(pad_low), low_ends[1].distance_to(pad_low))
	check(low_off < 0.03, "the sleeve stays on the shoulder at full crouch (%.3f m off)" % low_off)
	check(pad_low.y < stand_pad_y - 0.2, "the shoulders ride down with the crouch (%.3f m)" % pad_low.y)
	check(pads[1].position.y - PawnModel.PAD_DROP < stand_pad_y - 0.2, "both shoulders ride down with the crouch")

	holder.queue_free()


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
	# A bare world keeps live weapon fire resolving instead of dereferencing null.
	var world_host := Node3D.new()
	add_child(world_host)
	var previous_world := Game.world
	var previous_local := Game.local_pawn
	var previous_phase := Game.phase
	Game.world = world_host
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

		# Each gun keeps its own reserve and cooldown, and a holstered reload pauses
		# instead of finishing in the pouch.
		primary.reserve = 40
		secondary.reserve = 7
		primary.cooldown = 0.5
		secondary.cooldown = 0.5
		check(pawn.equip(1), "the secondary can be drawn again")
		check(primary.reserve == 40 and secondary.reserve == 7, "each weapon keeps its own reserve")
		primary.reloading = true
		primary.reload_left = 1.0
		for i in 6:
			await get_tree().process_frame
		approx(primary.reload_left, 1.0, 0.001, "a holstered reload pauses")
		approx(primary.cooldown, 0.5, 0.0001, "a holstered weapon's cooldown does not advance")
		check(secondary.cooldown < 0.5, "the active weapon's cooldown advances")
		primary.reloading = false
		primary.reload_left = 0.0

		# The holstered gun never fires, even with the trigger held down.
		secondary.cooldown = 0.0
		primary.ammo = 10
		secondary.ammo = 10
		var fire_guard := 0
		while pawn.swap_lock > 0.0 and fire_guard < 120:
			await get_tree().process_frame
			fire_guard += 1
		pawn.intent.wish_fire = true
		for i in 20:
			await get_tree().process_frame
		pawn.intent.wish_fire = false
		check(secondary.ammo < 10, "the active weapon fires with the trigger held")
		check(primary.ammo == 10, "the holstered weapon never fires")

		# The swap lockout blocks fire and ADS for its 0.35 s.
		check(pawn.equip(0), "the primary can be drawn once more")
		var lock_ammo := primary.ammo
		check(not primary.can_aim(), "a swap blocks aiming down sights")
		pawn.intent.wish_ads = true
		pawn.intent.wish_fire = true
		primary.try_fire()
		check(primary.ammo == lock_ammo, "a swap blocks firing during its lockout")
		await get_tree().process_frame
		check(pawn.ads_frac() < 0.05, "a swap keeps the sights down during its lockout")
		pawn.intent.wish_ads = false
		pawn.intent.wish_fire = false
		var aim_guard := 0
		while pawn.swap_lock > 0.0 and aim_guard < 120:
			await get_tree().process_frame
			aim_guard += 1
		check(primary.can_aim(), "aiming returns once the swap lockout expires")

		# The third-person silhouette rebuilds for the weapon that is actually drawn.
		var gun_before: GunModel = pawn.model.get("_gun")
		check(gun_before != null, "the pawn model carries a third-person gun")
		var length_before := gun_before.overall_length if gun_before != null else 0.0
		check(pawn.equip(1), "the secondary can be drawn for the model check")
		await get_tree().process_frame
		var gun_after: GunModel = pawn.model.get("_gun")
		check(gun_after != null and not is_equal_approx(gun_after.overall_length, length_before),
			"a swap rebuilds the third-person gun to the drawn weapon")

		# HUD: both chips carry the real ammo and only the active slot is highlighted.
		Game.local_pawn = pawn
		Game.mode = Db.mode("elimination")
		Game.phase = Game.Phase.LIVE
		var hud_layer := CanvasLayer.new()
		add_child(hud_layer)
		var hud = _instantiate_ui("res://ui/hud.gd", hud_layer)
		await get_tree().process_frame
		await get_tree().process_frame
		if hud != null:
			var slots_root: Control = hud.get("_weapon_slots")
			var slot_labels: Array = hud.get("_slot_labels")
			var slot_bars: Array = hud.get("_slot_bars")
			check(slots_root != null and slots_root.visible, "the HUD shows the weapon chips in a live round")
			check((slot_labels[1] as Label).text == "%d  %s   %d/%d" % [2, secondary.stats.display_name.to_upper(), secondary.ammo, secondary.reserve],
				"the secondary chip reads its own name, ammo and reserve")
			check((slot_bars[1] as ColorRect).visible and not (slot_bars[0] as ColorRect).visible,
				"the HUD highlights only the active slot")
			check(pawn.equip(0), "swapping back must update the HUD")
			await get_tree().process_frame
			await get_tree().process_frame
			check((slot_bars[0] as ColorRect).visible and not (slot_bars[1] as ColorRect).visible,
				"the HUD highlight follows the swap")
			check((slot_labels[0] as Label).modulate == UIStyle.ACCENT, "the active chip is bright")
		Game.local_pawn = previous_local
		hud_layer.queue_free()

		# The plan's input map: X cycles, 1 and 2 select directly.
		InputSetup.ensure()
		check(_action_has_key("weapon_swap", KEY_X), "X is bound to weapon_swap")
		check(_action_has_key("weapon_primary", KEY_1), "1 is bound to weapon_primary")
		check(_action_has_key("weapon_secondary", KEY_2), "2 is bound to weapon_secondary")

	Game.phase = previous_phase
	Game.world = previous_world
	pawn.queue_free()
	floor_node.queue_free()
	world_host.queue_free()
	await get_tree().process_frame


func _action_has_key(action: String, key: int) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == key:
			return true
	return false


# --- weapon swap over the wire ------------------------------------------------

## The swap is server-authoritative and ordered with the shot: a client may only
## move its own living pawn between slots 0 and 1, and once the server has applied
## it the next shot resolves with the newly active weapon's stats.
func _test_weapon_net() -> void:
	print("[weapon net]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var shooter := _make_pawn("ranger")
	var victim := _make_pawn("vanguard")
	shooter.slot = 900
	victim.slot = 901
	victim.team = 1
	shooter.global_position = Vector3(0, 0.2, 0)
	victim.global_position = Vector3(0, 0.2, -6)
	Game.pawns = [shooter, victim]
	await get_tree().physics_frame
	await get_tree().physics_frame

	# Ownership, index and liveness are all checked before the server moves a pawn.
	check(shooter.active_weapon_index == 0, "the shooter starts on its primary")
	Game.resolve_remote_weapon(4242, shooter.slot, 1)
	check(shooter.active_weapon_index == 0, "a swap from a peer that does not own the pawn is refused")
	Game.resolve_remote_weapon(shooter.peer_id, shooter.slot, 5)
	check(shooter.active_weapon_index == 0, "an out-of-range weapon index is refused")
	Game.resolve_remote_weapon(shooter.peer_id, shooter.slot, -1)
	check(shooter.active_weapon_index == 0, "a negative weapon index is refused")
	Game.resolve_remote_weapon(shooter.peer_id, shooter.slot, 1)
	check(shooter.active_weapon_index == 1, "the owner's swap is applied on the server")

	shooter.is_alive = false
	Game.resolve_remote_weapon(shooter.peer_id, shooter.slot, 0)
	check(shooter.active_weapon_index == 1, "a dead pawn cannot be swapped")
	shooter.is_alive = true

	# The applied swap is what damage resolves with: the secondary, then the primary.
	var primary: ComputedStats = shooter.stats_primary
	var secondary: ComputedStats = shooter.stats_secondary
	victim.health.hp = victim.health.max_hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, victim))
	var secondary_damage := victim.health.max_hp - victim.health.hp
	approx(secondary_damage, secondary.damage_at(6.0), 0.6, "a shot after the swap uses the secondary's damage")

	check(shooter.equip(0), "the shooter swaps back to its primary")
	victim.health.hp = victim.health.max_hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, victim))
	var primary_damage := victim.health.max_hp - victim.health.hp
	approx(primary_damage, primary.damage_at(6.0), 0.6, "a shot after swapping back uses the primary's damage")
	check(secondary_damage < primary_damage, "each weapon hits for its own damage")

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	shooter.queue_free()
	victim.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- remote combat trust -----------------------------------------------------

## A client's ability hit names the cause, never the number. The authority reads the damage
## and the radius from the attacker's own definitions, refuses a cause the attacker does not
## carry or cannot cast again, and keeps a slam on its caster. This is the S1 the old plan
## called out: one modified client used to pick the number that decides a round.
func _test_remote_ability_trust() -> void:
	print("[remote combat]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	# No match clock and no round flow: these checks drive the handlers directly, and a
	# leftover timer would end the round between the setup and the call.
	Game.mode = null
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var attacker := _make_pawn("ranger")
	var victim := _make_pawn("vanguard")
	var shooter := _make_pawn("vanguard")
	attacker.slot = 910
	victim.slot = 911
	shooter.slot = 912
	victim.team = 1
	shooter.team = 1
	await get_tree().physics_frame
	attacker.global_position = Vector3(0, 0.0, 0)
	victim.global_position = Vector3(0, 0.0, -6)
	shooter.global_position = Vector3(2, 0.0, -6)
	Game.pawns = [attacker, victim, shooter]

	var knife: GadgetDef = Db.gadget("knife")
	check(knife != null, "the knife is registered")
	if knife != null:
		# Out of reach: refused before the slot is spent, so the throw is still available.
		victim.global_position = Vector3(0, 0.0, -40)
		var far_hp := victim.health.total()
		Game.resolve_remote_direct(attacker.slot, victim.slot, false, "knife", 1)
		approx(victim.health.total(), far_hp, 0.001, "a knife request outside its range changes nothing")
		victim.global_position = Vector3(0, 0.0, -6)
		# The authority traces against the physics state, which needs a step to see the move.
		await get_tree().physics_frame

		var before := victim.health.total()
		Game.resolve_remote_direct(attacker.slot, victim.slot, false, "knife", 1)
		approx(before - victim.health.total(), knife.power, 0.01,
			"a remote knife lands its definition's damage, not a number the client picked")
		check(victim.is_marked(), "a remote knife marks the body for the squad")

		# The slot was spent on the authority, so the same client cannot throw twice at once.
		var after := victim.health.total()
		Game.resolve_remote_direct(attacker.slot, victim.slot, false, "knife", 1)
		approx(victim.health.total(), after, 0.001, "a second knife inside the cooldown is refused")

		# A cause the attacker does not carry is refused outright.
		Game.resolve_remote_direct(attacker.slot, victim.slot, false, "slam", 1)
		approx(victim.health.total(), after, 0.001, "a cause the attacker does not carry changes nothing")

		# A request from a peer that does not own the pawn is refused.
		attacker.peer_id = 4242
		Game.resolve_remote_direct(attacker.slot, victim.slot, false, "knife", 9999)
		approx(victim.health.total(), after, 0.001, "a request from a peer that does not own the pawn is refused")
		attacker.peer_id = 1

		# A forged deflection must not become free damage. The authority resolves the real
		# return leg where the round lands, so no client ever needs to send this cause.
		var shooter_hp := shooter.health.total()
		Game.resolve_remote_direct(attacker.slot, shooter.slot, false, "deflect", 1)
		approx(shooter.health.total(), shooter_hp, 0.001, "a forged deflection request changes nothing")

	# Slam: damage and radius come from the gadget, and the centre has to be the caster.
	var slammer := _make_pawn("vanguard")
	var near := _make_pawn("ranger")
	var far := _make_pawn("ranger")
	slammer.slot = 920
	near.slot = 921
	far.slot = 922
	near.team = 1
	far.team = 1
	await get_tree().physics_frame
	slammer.global_position = Vector3(10, 0.0, 0)
	near.global_position = Vector3(10.8, 0.0, 0)
	far.global_position = Vector3(20, 0.0, 0)
	Game.pawns = [slammer, near, far]
	var slam: GadgetDef = Db.gadget("slam")
	check(slam != null, "the slam is registered")
	if slam != null:
		var near_hp := near.health.total()
		Game.resolve_remote_aoe(slammer.slot, Vector3(40, 0.0, 0), "slam", 1)
		approx(near.health.total(), near_hp, 0.001, "a slam centred away from its caster is refused")
		var far_hp := far.health.total()
		Game.resolve_remote_aoe(slammer.slot, slammer.global_position, "slam", 1)
		var reach := near.global_position.distance_to(slammer.global_position)
		var want := slam.power * lerpf(1.0, 0.45, clampf(reach / maxf(0.1, slam.radius), 0.0, 1.0))
		approx(near_hp - near.health.total(), want, 0.5, "a slam damages bodies in its own radius")
		approx(far.health.total(), far_hp, 0.001, "a slam cannot reach past its own radius")
		var once := near.health.total()
		Game.resolve_remote_aoe(slammer.slot, slammer.global_position, "slam", 1)
		approx(near.health.total(), once, 0.001, "a second slam inside the cooldown is refused")

	# Recon pulse: a paint is information, so the authority grants it and spends the slot.
	var pulse: GadgetDef = Db.gadget("pulse")
	var scout := _make_pawn("sentinel")
	var seen := _make_pawn("ranger")
	var hidden := _make_pawn("ranger")
	scout.slot = 930
	seen.slot = 931
	hidden.slot = 932
	seen.team = 1
	hidden.team = 1
	_equip_abilities(scout, ["pulse", "knife"])
	await get_tree().physics_frame
	scout.global_position = Vector3(30, 0.0, 0)
	seen.global_position = Vector3(30, 0.0, -8)
	hidden.global_position = Vector3(30, 0.0, -40)
	Game.pawns = [scout, seen, hidden]
	seen.revealed_until = 0.0
	hidden.revealed_until = 0.0
	check(pulse != null, "the recon pulse is registered")
	if pulse != null:
		# The caster is told what it found, and that number is the authority's own tally of
		# the paints it made: one body stands inside the radius here, the other outside it.
		var toasts: Array = []
		var toast_cb := func(t: String) -> void: toasts.append(t)
		Events.hud_toast.connect(toast_cb)
		Game.resolve_remote_ability(1, scout.slot, 0, scout.get_eye_position(),
			scout.get_aim_direction(), scout.global_position)
		check(seen.is_revealed_to(scout.team), "a remote pulse paints the enemy inside its radius")
		check(not hidden.is_revealed_to(scout.team), "a remote pulse cannot paint past its radius")
		check(toasts.has("Recon pulse: 1 contacts"),
			"the pulse reports the count of the paints the authority made (%s)" % str(toasts))
		# The slot was spent on the authority, so a second press inside the cooldown paints
		# nothing: that is the rate the host enforces, not the caster's own timer.
		seen.revealed_until = 0.0
		Game.resolve_remote_ability(1, scout.slot, 0, scout.get_eye_position(),
			scout.get_aim_direction(), scout.global_position)
		check(not seen.is_revealed_to(scout.team), "a second pulse inside the cooldown paints nothing")
		# A peer that does not own the pawn cannot ask for a pulse either.
		seen.revealed_until = 0.0
		Game.resolve_remote_ability(9999, scout.slot, 0, scout.get_eye_position(),
			scout.get_aim_direction(), scout.global_position)
		check(not seen.is_revealed_to(scout.team), "a pulse request from a peer that does not own the pawn is refused")
		check(toasts.size() == 1, "a refused pulse reports no count of its own")
		Events.hud_toast.disconnect(toast_cb)

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	for p in [attacker, victim, shooter, slammer, near, far, scout, seen, hidden]:
		(p as Pawn).queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- damage accounting -------------------------------------------------------

## A hit reports what the body actually took. The damage totals, the ultimate meter and the
## mirrored hurt all read this value, so an overkill or an absorbed shot must not inflate it.
func _test_damage_accounting() -> void:
	print("[damage accounting]")
	var h := Health.new()
	add_child(h)
	h.setup(200.0)
	h.bonus = 25.0
	approx(h.apply_damage(30.0), 30.0, 0.001, "a hit counts the armour it spent and the hit points it took")
	approx(h.hp, 195.0, 0.001, "the pool absorbs before hit points")
	approx(h.bonus, 0.0, 0.001, "the pool is spent by the hit")
	approx(h.apply_damage(999.0), 195.0, 0.001, "an overkill hit reports only the pool it emptied")
	approx(h.hp, 0.0, 0.001, "the body is down")
	h.queue_free()


# --- heal budget -------------------------------------------------------------

## A remote healer is held to the design's own throughput, and a Quick Med's 50 HP is one
## request that has to land whole. The old path clamped every request to 30, which quietly
## halved the med kit online, and had no rate limit at all.
func _test_remote_heal_budget() -> void:
	print("[heal budget]")
	Net.start_offline()
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	Game.mode = null
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var healer := _make_pawn("support")
	var ally := _make_pawn("ranger")
	healer.slot = 940
	ally.slot = 941
	healer.peer_id = 1
	Game.pawns = [healer, ally]
	await get_tree().physics_frame

	ally.health.hp = 1.0
	Game._heal_credit.clear()
	var healed := 0.0
	for i in 20:
		var before := ally.health.hp
		Game.resolve_remote_heal_direct(healer.slot, ally.slot, 30.0, 1)
		healed += ally.health.hp - before
	approx(healed, Game.HEAL_BUDGET_BURST, 0.05, "a spam loop can spend one burst and no more")

	# A Quick Med is a single 50-point request, not a 30-point one.
	ally.health.hp = 1.0
	Game._heal_credit.clear()
	Game.resolve_remote_heal_direct(healer.slot, ally.slot, 50.0, 1)
	approx(ally.health.hp, 51.0, 0.01, "a Quick Med lands its full 50 through the authority")

	# A request from a peer that does not own the healer is refused.
	ally.health.hp = 1.0
	Game._heal_credit.clear()
	healer.peer_id = 4242
	Game.resolve_remote_heal_direct(healer.slot, ally.slot, 50.0, 9999)
	approx(ally.health.hp, 1.0, 0.001, "a heal from a peer that does not own the healer is refused")

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	healer.queue_free()
	ally.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- temporary armour --------------------------------------------------------

## Temporary armour is the authority's, and so is the pod's resupply. A pool the caster
## predicted used to vanish on every other machine, and a pod a teammate walked into did
## nothing at all because the prop only existed on its owner's screen.
func _test_temporary_armour() -> void:
	print("[temporary armour]")
	Net.start_offline()
	var host := Node3D.new()
	add_child(host)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_effects := Game.effects_root
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	Game.mode = null
	Game.effects_root = fx
	Game.phase = Game.Phase.LIVE

	var pawn := _make_pawn("warden")
	var mate := _make_pawn("ranger")
	pawn.slot = 930
	mate.slot = 931
	pawn.team = 0
	mate.team = 0
	await get_tree().physics_frame
	pawn.global_position = Vector3(0, 0.0, 0)
	mate.global_position = Vector3(1.5, 0.0, 0)
	Game.pawns = [pawn, mate]

	pawn.health.bonus = 0.0
	Game.grant_bonus(pawn, 30.0, 8.0)
	approx(pawn.health.bonus, 25.0, 0.01, "temporary armour stops at its cap")
	var hp := pawn.health.hp
	pawn.take_damage(30.0, null)
	approx(pawn.health.bonus, 0.0, 0.01, "the pool absorbs the hit before hit points")
	approx(pawn.health.hp, hp - 5.0, 0.01, "only the damage past the pool reaches hit points")

	var pod := AbilityFx.spawn_kind("pod", pawn, pawn.global_position, 4.0, 20.0, 25.0) as AbilityFx.PodNode
	check(pod != null, "the supply pod is built from the routed spawn path")
	if pod != null:
		pawn.health.bonus = 0.0
		mate.health.bonus = 0.0
		for w in pawn.weapons:
			w.reserve = 0
		pod._process(1.1)
		approx(pawn.health.bonus, 8.0, 0.01, "the pod tops up a standing ally's armour")
		approx(mate.health.bonus, 8.0, 0.01, "the pod tops up every ally in range, not only its caster")
		check(pawn.weapons[0].reserve > 0, "the pod refills the ammo of the body this peer drives")
		pod.queue_free()

	Game.effects_root = previous_effects
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	pawn.queue_free()
	mate.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- fire budget -------------------------------------------------------------

## The magazine lives on the firing peer, so a shot used to resolve with no ammunition
## behind it: a modified client fired a dry weapon forever. The authority now spends a fire
## budget of one magazine at the weapon's own cycle rate, and a resupply fills it again.
func _test_remote_shot_budget() -> void:
	print("[fire budget]")
	Net.start_offline()
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	Game.mode = null
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var shooter := _make_pawn("ranger")
	var victim := _make_pawn("vanguard")
	shooter.slot = 950
	victim.slot = 951
	victim.team = 1
	await get_tree().physics_frame
	shooter.global_position = Vector3(0, 0.1, 0)
	victim.global_position = Vector3(0, 0.1, -8)
	# Room for a whole magazine: this measures the budget, not a kill.
	victim.health.setup(100000.0)
	Game.pawns = [shooter, victim]
	await get_tree().physics_frame

	Game._shot_budget.clear()
	var origin := shooter.get_eye_position()
	var dir := (victim.get_chest_position() - origin).normalized()
	var landed := 0
	for i in 200:
		var before := victim.health.total()
		Game.resolve_remote_shot(shooter.slot, origin, dir, 1)
		if victim.health.total() < before - 0.001:
			landed += 1
	var cap := int(round(Game._shot_capacity(shooter)))
	check(cap > 1, "a weapon's fire budget holds a magazine (cap=%d)" % cap)
	print("[fire budget] cap=%d landed=%d of 200 requests" % [cap, landed])
	check(landed <= cap, "a dry weapon stops landing after one magazine (%d of %d landed)" % [landed, cap])
	check(landed >= cap - 1, "a full magazine still lands (%d of %d landed)" % [landed, cap])

	# The pod's resupply has to reach the authority's allowance, not only the local reserve,
	# or a resupplied client is refused its next shot.
	var pod := AbilityFx.spawn_kind("pod", shooter, shooter.global_position, 4.0, 20.0, 25.0) as AbilityFx.PodNode
	check(pod != null, "the supply pod is built for the fire budget check")
	if pod != null:
		pod._process(1.1)
		var before_pod := victim.health.total()
		Game.resolve_remote_shot(shooter.slot, origin, dir, 1)
		check(victim.health.total() < before_pod - 0.001, "the pod's resupply lets the next shot land")
		pod.queue_free()

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	Game._shot_budget.clear()
	shooter.queue_free()
	victim.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- bot weapon choice --------------------------------------------------------

## Bots swap only when it buys them something: a dry or reloading primary at close
## range, and back once the primary is loaded and the fight is far away.
func _test_bot_weapon_swap() -> void:
	print("[bot swap]")
	var previous_phase := Game.phase
	Game.phase = Game.Phase.LIVE
	var pawn := _make_pawn("ranger")
	var enemy := _make_pawn("vanguard")
	enemy.team = 1
	await get_tree().physics_frame
	var brain := BotBrain.new(pawn, Game.director_for(0))
	var intent := IntentSource.new()
	intent.absolute_aim = true
	brain.target = enemy
	var primary: Weapon = pawn.weapons[0]

	enemy.global_position = pawn.global_position + Vector3(0, 0, -8)
	primary.ammo = 0
	brain._manage_weapons(intent)
	check(intent.wish_weapon == IntentSource.WEAPON_SECONDARY,
		"a bot draws its secondary when the primary is dry at 8 m")

	intent.wish_weapon = -1
	primary.ammo = 30
	primary.reloading = true
	brain._manage_weapons(intent)
	check(intent.wish_weapon == IntentSource.WEAPON_SECONDARY,
		"a bot draws its secondary while the primary reloads at 8 m")

	check(pawn.equip(1), "the bot can be on the secondary")
	pawn.swap_lock = 0.0
	primary.reloading = false
	enemy.global_position = pawn.global_position + Vector3(0, 0, -25)
	intent.wish_weapon = -1
	brain._manage_weapons(intent)
	check(intent.wish_weapon == IntentSource.WEAPON_PRIMARY,
		"a bot returns to its primary once it is loaded and the target is far")

	enemy.global_position = pawn.global_position + Vector3(0, 0, -10)
	intent.wish_weapon = -1
	brain._manage_weapons(intent)
	check(intent.wish_weapon == -1, "a bot does not swap without a reason")

	Game.phase = previous_phase
	enemy.queue_free()
	pawn.queue_free()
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


# --- recon kit ---------------------------------------------------------------

## The recon kit has to reach across a lane and leave the contact glowing: a reveal the
## squad cannot see is only a number in a toast.
func _test_recon() -> void:
	print("[recon]")
	var pulse: GadgetDef = Db.gadget("pulse")
	var drone: GadgetDef = Db.gadget("drone")
	var swarm: UltimateDef = Db.ultimates.get("ult_swarm", null)
	var oracle: UltimateDef = Db.ultimates.get("ult_oracle", null)
	check(pulse != null and pulse.radius >= 26.0,
		"the recon pulse reaches the far side of a lane (%.1f m)" % (pulse.radius if pulse != null else 0.0))
	check(pulse != null and pulse.duration >= 5.0,
		"a pulsed contact stays painted long enough to act on (%.1f s)" % (pulse.duration if pulse != null else 0.0))
	check(drone != null and drone.radius >= 20.0,
		"the scout drone looks past the next doorway (%.1f m)" % (drone.radius if drone != null else 0.0))
	check(drone != null and drone.duration >= 12.0,
		"the drone stays up for a push (%.1f s)" % (drone.duration if drone != null else 0.0))
	check(swarm != null and swarm.radius >= 20.0,
		"the recon swarm paints at the same reach (%.1f m)" % (swarm.radius if swarm != null else 0.0))
	check(oracle != null and oracle.duration >= 7.0,
		"the oracle sweep holds the whole squad's picture (%.1f s)" % (oracle.duration if oracle != null else 0.0))

	# The glow follows the same timers the minimap reads: enemies that are revealed or
	# marked, never teammates, never an untracked body.
	var viewer := _make_pawn("sentinel")
	var enemy := _make_pawn("ranger")
	enemy.team = 1
	enemy.revealed_until = 0.0
	enemy.marked_until = 0.0
	check(not PawnModel.is_tracked_by(enemy, viewer), "an unpainted enemy does not glow")
	check(not PawnModel.is_tracked_by(enemy, enemy), "a pawn never glows for itself")
	enemy.revealed_until = Time.get_ticks_msec() / 1000.0 + 3.0
	check(PawnModel.is_tracked_by(enemy, viewer), "a revealed enemy glows for the squad that painted it")
	enemy.revealed_until = 0.0
	enemy.marked_until = Time.get_ticks_msec() / 1000.0 + 3.0
	check(PawnModel.is_tracked_by(enemy, viewer), "a marked enemy glows too")
	var mate := _make_pawn("warden")
	mate.revealed_until = Time.get_ticks_msec() / 1000.0 + 3.0
	check(not PawnModel.is_tracked_by(mate, viewer), "a teammate never wears the tracking glow")

	# The shell itself: off until a track is live, and drawn with depth testing off so a
	# tracked body is legible through a wall.
	var model := PawnModel.new()
	add_child(model)
	model.build(Db.classes["sentinel"], Color(0.3, 0.6, 1.0), Db.default_loadout("sentinel"), "Recon")
	check(model.reveal_glow_bar_count() == 2 * PawnModel.REVEAL_BARS_PER_VOLUME,
		"the outline cages both body volumes (%d bars)" % model.reveal_glow_bar_count())
	check(PawnModel.REVEAL_BAR < 0.03,
		"the outline is a thin rim, not a filled body (%.3f m bars)" % PawnModel.REVEAL_BAR)
	check(model.reveal_glow_through_walls(), "the outline draws through walls")
	check(not model.reveal_glow_visible(), "the outline stays off until something is tracked")
	model._set_glow(true)
	check(model.reveal_glow_visible(), "the outline switches on with a live track")
	model._set_glow(false)
	check(not model.reveal_glow_visible(), "the outline clears when the track expires")
	# Hollow by construction: every bar runs one edge and is thin across the other two
	# axes, so nothing is ever drawn across a face of the body.
	var thin := 0
	var bars: Array = model.get("_glow_bars")
	for bar in bars:
		var sz: Vector3 = (bar as MeshInstance3D).mesh.size
		var narrow := 0
		for axis in 3:
			if sz[axis] <= PawnModel.REVEAL_BAR * 1.5:
				narrow += 1
		if narrow >= 2:
			thin += 1
	check(thin == bars.size() and thin > 0,
		"every outline bar is thin, so the cage is hollow (%d of %d)" % [thin, bars.size()])
	# At range the band thickens in screen space; the cage itself never grows off the
	# silhouette. 75 degrees over 720 px is the project's camera and viewport.
	var far_px := 720.0 / (2.0 * 25.0 * tan(deg_to_rad(75.0) * 0.5))
	var far_thick := PawnModel.rim_thickness(far_px)
	check(far_thick <= PawnModel.REVEAL_BAR_MAX + 0.0001,
		"the rim never stands more than %.0f cm off the body (%.3f m at 25 m)" % [
			PawnModel.REVEAL_BAR_MAX * 100.0, far_thick])
	check(far_thick * far_px >= 0.9,
		"the rim is still about a pixel wide at 25 m (%.2f px)" % (far_thick * far_px))
	var near_thick := PawnModel.rim_thickness(720.0 / (2.0 * 5.0 * tan(deg_to_rad(75.0) * 0.5)))
	check(near_thick < 0.02 and near_thick >= PawnModel.REVEAL_BAR,
		"up close the rim is a thin bar, not a slab (%.3f m)" % near_thick)
	var off_body := 0
	for bar in bars:
		var at: Vector3 = (bar as MeshInstance3D).position
		if absf(at.x) > 0.26 or absf(at.y) > 0.32 or absf(at.z) > 0.15:
			off_body += 1
	check(off_body == 0,
		"every rim bar sits on a body edge, not in a floating box (%d off-body)" % off_body)
	model.queue_free()
	viewer.queue_free()
	enemy.queue_free()
	mate.queue_free()
	await get_tree().process_frame


# --- ultimate kinds ----------------------------------------------------------

## Every kind the data offers has a real effect, not a placeholder: walls appear, the
## shockwave damages and throws, the rush moves the caster, the pod supplies, the
## drones and the oracle reveal, and the rail pierces a line. Deadeye is covered in
## _test_ultimates, where its buff can be read straight off the runtime.
func _test_ultimate_kinds() -> void:
	print("[ultimate kinds]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var caster := _make_pawn("vanguard")
	var mate := _make_pawn("ranger")
	var near := _make_pawn("sentinel")
	var far := _make_pawn("sentinel")
	var off := _make_pawn("sentinel")
	caster.slot = 900
	mate.slot = 901
	near.slot = 902
	far.slot = 903
	off.slot = 904
	near.team = 1
	far.team = 1
	off.team = 1
	caster.global_position = Vector3(0, 0.2, 0)
	mate.global_position = Vector3(2, 0.2, -4)
	near.global_position = Vector3(0, 0.2, -5)
	far.global_position = Vector3(0, 0.2, -10)
	off.global_position = Vector3(9, 0.2, -5)
	Game.pawns = [caster, mate, near, far, off]
	await get_tree().physics_frame
	await get_tree().physics_frame

	# bastion: three hard-light panels on the barrier layer, carrying their HP.
	var barriers_before := get_tree().get_nodes_in_group("barrier").size()
	check(_cast_ult(caster, "ult_bulwark"), "bulwark protocol casts")
	var barriers := get_tree().get_nodes_in_group("barrier")
	check(barriers.size() == barriers_before + 3,
		"bulwark raises three walls (got %d)" % (barriers.size() - barriers_before))
	var bulwark: UltimateDef = Db.ultimate("ult_bulwark")
	var checked_walls := 0
	for raw in barriers:
		var wall := raw as AbilityFx.BarrierBody
		if wall == null:
			continue
		checked_walls += 1
		check(wall.collision_layer == Kit.BARRIER_LAYER, "bulwark walls block shots")
		approx(wall.hp, bulwark.power, 0.01, "bulwark walls carry the authored HP")
	check(checked_walls >= 3, "the raised walls are real barrier bodies")

	# quake: damage falls off with distance, throws its victims, spares the squad.
	near.health.hp = near.health.max_hp
	far.health.hp = far.health.max_hp
	mate.health.hp = mate.health.max_hp
	check(_cast_ult(caster, "ult_quake"), "seismic charge casts")
	var near_damage := near.health.max_hp - near.health.hp
	var far_damage := far.health.max_hp - far.health.hp
	check(near_damage > 0.0, "the shockwave damages an enemy in range")
	check(far_damage > 0.0 and far_damage < near_damage,
		"the shockwave falls off with distance (%.0f far vs %.0f near)" % [far_damage, near_damage])
	approx(mate.health.hp, mate.health.max_hp, 0.001, "the shockwave never hurts the caster's squad")
	check(near.velocity.y > 0.5, "the shockwave throws its victims off the floor")

	# rush: the caster is thrown along its aim, and the arrival still damages.
	caster.global_position = Vector3(0, 0.2, 0)
	caster.velocity = Vector3.ZERO
	near.health.hp = near.health.max_hp
	check(_cast_ult(caster, "ult_rush"), "breach rush casts")
	check(caster.velocity.length() > 15.0, "breach rush moves the caster (%.1f m/s)" % caster.velocity.length())
	check(caster.velocity.z < -10.0, "breach rush follows the aim direction")
	check(near.health.hp < near.health.max_hp, "breach rush detonates on the enemies it reaches")
	caster.velocity = Vector3.ZERO

	# resupply: a pod refills squad ammo and armour, and ignores the other team.
	var mate_gun: Weapon = mate.weapons[0]
	mate_gun.reserve = 1
	mate.health.clear_bonus()
	near.health.clear_bonus()
	check(_cast_ult(caster, "ult_resupply"), "resupply field casts")
	var pod := _find_pod(fx)
	check(pod != null, "resupply field spawns a pod")
	if pod != null:
		pod._process(1.1)
		check(mate_gun.reserve == mate_gun.stats.reserve_ammo, "the pod refills squad ammo")
		check(mate.health.bonus > 0.0, "the pod grants squad armour")
		check(is_zero_approx(near.health.bonus), "the pod does not supply the enemy team")

	# swarm: three drones orbit the caster and paint what they can see.
	near.revealed_until = 0.0
	far.revealed_until = 0.0
	check(_cast_ult(caster, "ult_swarm"), "recon swarm casts")
	var drones := _drones(fx)
	check(drones.size() == 3, "recon swarm launches three drones (got %d)" % drones.size())
	await get_tree().process_frame
	await get_tree().process_frame
	check(near.is_revealed_to(caster.team), "a drone reveals an enemy in line of sight")

	# oracle: every living enemy is revealed, through walls and cover.
	near.revealed_until = 0.0
	far.revealed_until = 0.0
	off.revealed_until = 0.0
	check(_cast_ult(caster, "ult_oracle"), "oracle sweep casts")
	for target in [near, far, off]:
		check((target as Pawn).is_revealed_to(caster.team), "oracle reveals every living enemy")

	# rail: a piercing beam damages everyone on its line, and only them.
	caster.global_position = Vector3(0, 0.2, 0)
	caster.velocity = Vector3.ZERO
	mate.global_position = Vector3(2, 0.2, -4)
	near.global_position = Vector3(0, 0.2, -5)
	far.global_position = Vector3(0, 0.2, -10)
	off.global_position = Vector3(9, 0.2, -5)
	for p in [caster, mate, near, far, off]:
		(p as Pawn).velocity = Vector3.ZERO
	near.health.hp = near.health.max_hp
	far.health.hp = far.health.max_hp
	off.health.hp = off.health.max_hp
	mate.health.hp = mate.health.max_hp
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(_cast_ult(caster, "ult_rail"), "railshot casts")
	check(near.health.hp < near.health.max_hp, "railshot hits the first enemy on the line")
	check(far.health.hp < far.health.max_hp, "railshot pierces through to the second")
	approx(off.health.hp, off.health.max_hp, 0.001, "railshot misses an enemy off the line")
	approx(mate.health.hp, mate.health.max_hp, 0.001, "railshot never hits the caster's squad")

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	for p in [caster, mate, near, far, off]:
		(p as Pawn).queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


## Charges a pawn's ultimate meter and casts it on the server path.
func _cast_ult(pawn: Pawn, ult_id: String) -> bool:
	pawn.loadout.ultimate_id = ult_id
	pawn.ultimate.setup(pawn)
	pawn.ultimate.add_damage(100000.0)
	return Game.resolve_ultimate(pawn)


func _find_pod(root: Node) -> AbilityFx.PodNode:
	for child in root.get_children():
		if child is AbilityFx.PodNode:
			return child as AbilityFx.PodNode
	return null


func _drones(root: Node) -> Array:
	var out: Array = []
	for child in root.get_children():
		if child is AbilityFx.DroneNode:
			out.append(child)
	return out


# --- teammate health bars ------------------------------------------------------

## Teammates carry their health above them, and only teammates: the bar is gated to
## the local player's own squad, follows the name tag's decluttering, and goes down
## with the teammate.
func _test_teammate_health() -> void:
	print("[teammate health]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_local := Game.local_pawn
	var previous_phase := Game.phase
	var previous_block := Game.ui_blocks_gameplay
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	Game.ui_blocks_gameplay = false
	var floor_node := _make_floor()

	var me := _make_pawn("ranger")
	var mate := _make_pawn("vanguard")
	var enemy := _make_pawn("sentinel")
	me.slot = 900
	mate.slot = 901
	enemy.slot = 902
	me.team = 0
	mate.team = 0
	enemy.team = 1
	# One camera only: a second local pawn would steal the view mid-frame.
	mate.is_local = false
	enemy.is_local = false
	me.global_position = Vector3(0, 0.2, 0)
	me.yaw = 0.0
	me.pitch = 0.0
	mate.global_position = Vector3(2.5, 0.2, -6.0)
	enemy.global_position = Vector3(3.5, 0.2, -6.0)
	Game.pawns = [me, mate, enemy]
	Game.local_pawn = me
	me.camera.current = true
	mate.model.set_name_tag_visible(true)
	enemy.model.set_name_tag_visible(true)
	mate.health.hp = 74.0
	await get_tree().physics_frame
	await get_tree().process_frame
	await get_tree().process_frame

	check(mate.model.teammate_bar_visible(), "a teammate's health is shown above them")
	approx(mate.model.teammate_bar_fraction(), 74.0 / mate.health.max_hp, 0.02,
		"the bar's fill is the teammate's health fraction")
	check(not enemy.model.teammate_bar_visible(), "an enemy never shows a health bar")
	check(not me.model.teammate_bar_visible(), "the local player does not show their own health")

	# A wounded teammate reads as wounded: the fill shrinks and the colour warms.
	mate.health.hp = 18.0
	await get_tree().process_frame
	approx(mate.model.teammate_bar_fraction(), 18.0 / mate.health.max_hp, 0.02,
		"the fill follows the health as it drops")
	var bar_col := mate.model.teammate_bar_color()
	check(is_equal_approx(bar_col.r, UIStyle.WARN.r) and is_equal_approx(bar_col.g, UIStyle.WARN.g),
		"low health turns the bar red")

	# Menus own the input: no world nameplates, no bars.
	Game.ui_blocks_gameplay = true
	await get_tree().process_frame
	check(not mate.model.teammate_bar_visible(), "the bar hides while a menu owns the input")
	Game.ui_blocks_gameplay = false
	await get_tree().process_frame
	check(mate.model.teammate_bar_visible(), "the bar returns when the round is interactive again")

	# Past the tag's range the label is gone, so the bar goes with it.
	mate.global_position = Vector3(0, 0.2, -40.0)
	await get_tree().physics_frame
	await get_tree().process_frame
	check(not mate.model.teammate_bar_visible(), "a teammate past the tag range shows no bar")
	mate.global_position = Vector3(2.5, 0.2, -6.0)
	await get_tree().physics_frame
	await get_tree().process_frame
	check(mate.model.teammate_bar_visible(), "the bar comes back when the teammate is close again")

	mate.take_damage(9999.0, null)
	await get_tree().process_frame
	await get_tree().process_frame
	check(not mate.model.teammate_bar_visible(), "a downed teammate shows no health bar")

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.local_pawn = previous_local
	Game.phase = previous_phase
	Game.ui_blocks_gameplay = previous_block
	for p in [me, mate, enemy]:
		(p as Pawn).queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- health pickups ----------------------------------------------------------

func _test_health_pickups() -> void:
	print("[health pickups]")
	var spots := Foundry.health_pickup_positions()
	check(spots.size() >= 5, "the arena places several health packs (got %d)" % spots.size())
	var min_gap := 999.0
	for i in spots.size():
		var point: Vector3 = spots[i]
		check(absf(point.x) < Foundry.HALF and absf(point.z) < Foundry.HALF, "health pack %d sits inside the walls" % i)
		check(point.y >= 0.0, "health pack %d sits on a floor" % i)
		for j in i:
			min_gap = minf(min_gap, point.distance_to(spots[j]))
	check(min_gap >= 8.0, "health packs are spread around the map (closest %.1f m)" % min_gap)

	var previous_phase := Game.phase
	Game.phase = Game.Phase.LIVE
	var pawn := _make_pawn("vanguard")
	var pack := HealthPickup.new()
	pack.index = 0
	add_child(pack)
	await get_tree().process_frame

	pawn.health.hp = 40.0
	approx(pack.consume(pawn), 50.0, 0.001, "a health pack restores its full amount")
	approx(pawn.health.hp, 90.0, 0.001, "health is restored on the pawn")
	check(not pack.available, "a used pack goes on cooldown")
	var visual := pack.get_node_or_null("Visual") as Node3D
	check(visual != null and not visual.visible, "a used pack hides its visual")
	approx(pack.consume(pawn), 0.0, 0.001, "a spent pack cannot be reused")

	pack.tick(HealthPickup.RESPAWN_TIME * 0.5)
	check(not pack.available, "a pack stays hidden through its cooldown")
	pack.tick(HealthPickup.RESPAWN_TIME * 0.5 + 0.1)
	check(pack.available, "a pack returns after its respawn time")
	check(visual != null and visual.visible, "a returned pack shows its visual")

	pawn.health.hp = pawn.health.max_hp
	approx(pack.consume(pawn), 0.0, 0.001, "a full-health pawn does not consume a pack")
	check(pack.available, "a full-health pawn leaves the pack for others")

	pawn.health.hp = 10.0
	pawn.is_alive = false
	approx(pack.consume(pawn), 0.0, 0.001, "a dead pawn cannot use a pack")
	check(pack.available, "a dead pawn leaves the pack alone")
	pawn.is_alive = true

	pawn.health.hp = pawn.health.max_hp - 10.0
	approx(pawn.heal(50.0), 10.0, 0.001, "healing cannot exceed max health")
	approx(pawn.health.hp, pawn.health.max_hp, 0.001, "a heal clamps at max health")
	check(is_zero_approx(pawn.heal(-5.0)), "a negative heal does nothing")

	Game.phase = previous_phase
	pack.queue_free()
	pawn.queue_free()
	await get_tree().process_frame


# --- support class -----------------------------------------------------------

## The support class heals through its guns. A shot that lands on a teammate restores
## health by the weapon's own heal (with range falloff) and charges the healer's
## ultimate; a shot that lands on an enemy, or on an ally at full health, does nothing.
func _test_support_healing() -> void:
	print("[support]")
	var cls: ClassDef = Db.classes.get("support", null)
	check(cls != null, "the support class is registered")
	if cls == null:
		return
	for wid in cls.weapons:
		var def: WeaponDef = Db.weapons.get(str(wid), null)
		check(def != null and def.heal > 0.0, "support weapon %s heals allies instead of damaging" % str(wid))
	check(Db.default_loadout("support").is_valid(), "the support default loadout is valid")

	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_phase := Game.phase
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var healer := _make_pawn("support")
	var ally := _make_pawn("ranger")
	var enemy := _make_pawn("vanguard")
	healer.global_position = Vector3(0, 0.2, 0)
	ally.global_position = Vector3(0, 0.2, -6)
	enemy.global_position = Vector3(4, 0.2, -6)
	enemy.team = 1
	await get_tree().physics_frame
	await get_tree().physics_frame

	var beam: ComputedStats = healer.stats_primary
	check(beam != null and beam.is_healing(), "the support primary resolves as a healing weapon")
	if beam != null:
		ally.health.hp = 40.0
		Game.request_shot(healer, healer.get_eye_position(), _aim_at(healer, ally))
		approx(ally.health.hp, 40.0 + beam.heal, 0.01, "a healing shot mends the teammate for the weapon's heal")
		check(healer.ultimate.charge_ratio() > 0.0, "healing charges the support ultimate")

		# An enemy in the line of fire takes nothing: support weapons carry no damage.
		var enemy_hp := enemy.health.hp
		Game.request_shot(healer, healer.get_eye_position(), _aim_at(healer, enemy))
		approx(enemy.health.hp, enemy_hp, 0.001, "a healing weapon cannot damage an enemy")

		# A full-health teammate absorbs nothing, so the shot is simply wasted.
		ally.health.hp = ally.health.max_hp
		Game.request_shot(healer, healer.get_eye_position(), _aim_at(healer, ally))
		approx(ally.health.hp, ally.health.max_hp, 0.001, "healing cannot exceed max health in the field")

		# Control: an ordinary weapon on the same target still damages it.
		var ally_hp := ally.health.hp
		Game.request_shot(enemy, enemy.get_eye_position(), _aim_at(enemy, ally))
		check(ally.health.hp < ally_hp, "an ordinary weapon still damages the same teammate")

		# A bot that inherits the support class mends instead of hunting: it picks the
		# wounded ally, holds fire on them, and the shot that leaves the gun heals.
		# Bot senses read Game.pawns, so the fixture has to register its pawns there.
		var previous_pawns := Game.pawns
		Game.pawns = [healer, ally, enemy]
		ally.health.hp = 50.0
		var support_intent := PlantedBotIntent.new(healer, Game.director_for(0))
		healer.intent = support_intent
		var fired := false
		for i in 40:
			await get_tree().physics_frame
			if support_intent.wish_fire or support_intent.wish_fire_pressed:
				fired = true
		check(support_intent.brain.patient == ally, "a support bot picks the wounded teammate to mend")
		check(fired, "a support bot presses fire for its teammate")
		check(ally.health.hp > 50.0, "a support bot actually heals its teammate (%.0f hp)" % ally.health.hp)
		Game.pawns = previous_pawns

	Game.phase = previous_phase
	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	healer.queue_free()
	ally.queue_free()
	enemy.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


# --- class abilities ---------------------------------------------------------

## Every ability is exercised through the path a match uses: a cast goes through Game, the
## shields and pools resolve where bullets actually land, and the timers and modifiers are
## read off the runtime rather than sampled from a frame.
func _test_class_abilities() -> void:
	print("[class abilities]")
	Net.start_offline()
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_phase := Game.phase
	var previous_pawns := Game.pawns
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()
	var made: Array = []

	# --- Vanguard: Mobile Shield
	var vanguard := _ability_pawn("vanguard", 901, 0, Vector3(0, 0.1, 0), 0.0)
	var enemy := _ability_pawn("ranger", 902, 1, Vector3(0, 0.1, -7), 0.0)
	var ally := _ability_pawn("warden", 903, 0, Vector3(6, 0.1, 0), 0.0)
	made.append_array([vanguard, enemy, ally])
	_equip_abilities(vanguard, ["mobile_shield", "barrier"])
	Game.pawns = [vanguard, enemy, ally]
	await _settle(4)
	var shield_def: GadgetDef = Db.gadget("mobile_shield")
	check(vanguard.abilities.use(0), "the vanguard can raise a mobile shield")
	await _settle(4)
	check(vanguard.abilities.shield_active(), "the mobile shield is up for its window")
	approx(vanguard.speed_multiplier(), shield_def.power, 0.03, "the shield slows its carrier")
	vanguard.weapons[0].ammo = 5
	vanguard.weapons[0].start_reload()
	check(not vanguard.weapons[0].reloading, "reloading is disabled behind the mobile shield")
	var vanguard_hp := vanguard.health.hp
	Game.request_shot(enemy, enemy.get_eye_position(), _aim_at(enemy, vanguard))
	approx(vanguard.health.hp, vanguard_hp, 0.001, "an enemy round stops on the mobile shield")
	var enemy_hp := enemy.health.hp
	Game.request_shot(vanguard, vanguard.get_eye_position(), _aim_at(vanguard, enemy))
	check(enemy.health.hp < enemy_hp, "the carrier shoots straight through their own shield")

	# --- Vanguard: the Contact Barrier earns back the fire it stops
	var barrier_def: GadgetDef = Db.gadget("barrier")
	var barrier_walls_before := get_tree().get_nodes_in_group("barrier").size()
	check(vanguard.abilities.use(1), "the vanguard can deploy a contact barrier")
	var barrier_nodes := get_tree().get_nodes_in_group("barrier")
	check(barrier_nodes.size() == barrier_walls_before + 1, "the barrier raises one wall")
	var panel := barrier_nodes.back() as AbilityFx.BarrierBody
	if panel != null:
		approx(panel.hp, barrier_def.power, 0.01, "the barrier starts at its full health")
		var full_cd := vanguard.abilities.cooldown_left(1)
		approx(full_cd, barrier_def.cooldown, 0.05, "the barrier starts its full cooldown")
		panel.take_damage(barrier_def.power * 0.5)
		approx(full_cd - vanguard.abilities.cooldown_left(1), barrier_def.cooldown * 0.25, 0.05,
			"stopping half the wall's health earns a quarter of its cooldown")
		panel.take_damage(barrier_def.power)
		approx(full_cd - vanguard.abilities.cooldown_left(1), barrier_def.cooldown * 0.5, 0.05,
			"a barrier shot until broken earns half its cooldown back")
		check(panel.is_queued_for_deletion(), "the broken barrier is gone")
		var earned := full_cd - vanguard.abilities.cooldown_left(1)
		panel.take_damage(barrier_def.power)
		approx(full_cd - vanguard.abilities.cooldown_left(1), earned, 0.001,
			"a wall already broken earns nothing more")
		# A joining player owns only the mirror of the wall, so the authority's credit and
		# close reach its timer and its prop through these two entry points.
		var cd_before_credit := vanguard.abilities.cooldown_left(1)
		Game.apply_remote_barrier_soaked(vanguard.slot, 1, barrier_def.power * 0.25)
		approx(cd_before_credit - vanguard.abilities.cooldown_left(1), barrier_def.cooldown * 0.125, 0.05,
			"a remote hit still shortens the caster's own timer")
		var mirror := AbilityFx.spawn_barrier(vanguard, 4.8, barrier_def.power, barrier_def.duration)
		var ult_panel := AbilityFx.spawn_wall(vanguard, 3.0, 2.4, 3.0, 2.6, 100.0, 12.0)
		Game.apply_remote_barrier_gone(vanguard.slot)
		check(mirror != null and mirror.is_queued_for_deletion(),
			"the authority's close drops the barrier mirror")
		check(ult_panel != null and not ult_panel.is_queued_for_deletion(),
			"an ultimate's panels are not the barrier's to clear")
		if ult_panel != null:
			ult_panel.queue_free()

	# --- Sentinel: Precise Deflection
	var sentinel := _ability_pawn("sentinel", 904, 0, Vector3(14, 0.1, 0), 0.0)
	var shooter := _ability_pawn("ranger", 905, 1, Vector3(14, 0.1, -7), 0.0)
	made.append_array([sentinel, shooter])
	_equip_abilities(sentinel, ["deflect", "pulse"])
	Game.pawns = [sentinel, shooter]
	await _settle(4)
	var deflect_def: GadgetDef = Db.gadget("deflect")
	check(sentinel.abilities.use(0), "the sentinel can plant a deflection pane")
	await _settle(4)
	check(sentinel.abilities.deflect_active(), "the deflection is up for its window")
	check(sentinel.firing_blocked(), "a deflecting sentinel cannot fire")
	var model_gun: Node3D = sentinel.model.get("_gun")
	check(model_gun != null and not model_gun.visible, "the sentinel's gun model is stowed while deflecting")
	approx(sentinel.speed_multiplier(), deflect_def.power, 0.03, "deflection hurries the sentinel")
	var sentinel_hp := sentinel.health.hp
	var shooter_hp := shooter.health.hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, sentinel))
	approx(sentinel.health.hp, sentinel_hp, 0.001, "the deflection pane stops the round")
	check(shooter.health.hp < shooter_hp, "the deflection sends the round back at its shooter")
	var deflect_pane := _shot_shield(sentinel, "deflect")
	check(deflect_pane != null and deflect_pane.max_hp <= 0.0,
		"the deflection pane carries no health to break")
	if deflect_pane != null:
		deflect_pane.take_damage(10000.0)
		check(is_instance_valid(deflect_pane) and not deflect_pane.is_queued_for_deletion(),
			"a hit cannot close the deflection pane")
		approx(deflect_pane.damage_ratio(), 0.0, 0.001, "the deflection pane never shows wear")
		check(sentinel.abilities.deflect_active(), "the deflection stays up through enemy fire")
		check(sentinel.abilities.cooldown_left(0) <= 0.0, "fire on the pane does not start its cooldown")
		# A deflection always sends damage home, so even a round with nothing behind it
		# (a support weapon carries no damage) cannot get off free.
		var live_stats: Variant = shooter.stats
		shooter.stats = null
		var rebound_hp := shooter.health.hp
		deflect_pane.deflect_shot(shooter, deflect_pane.global_position)
		approx(rebound_hp - shooter.health.hp, AbilityFx.ShieldBody.REFLECT_MIN_DAMAGE, 0.01,
			"a deflection sends back at least its minimum damage")
		shooter.stats = live_stats

	# --- Shield constructs: health, the sidearm's shield-breaking bonus, and the early close
	var holder := _ability_pawn("vanguard", 908, 0, Vector3(22, 0.1, 0), 0.0)
	var breaker := _ability_pawn("sentinel", 909, 1, Vector3(22, 0.1, -4), 0.0)
	made.append_array([holder, breaker])
	_equip_abilities(holder, ["mobile_shield", "dash"])
	Game.pawns = [holder, breaker]
	await _settle(4)
	check(breaker.equip(1), "the sentinel can draw its sidearm")
	check(breaker.stats.weapon_id == "pistol", "the sidearm is the active weapon")
	check(holder.abilities.use(0), "the vanguard can raise a shield construct")
	await _settle(4)
	var pane := _shot_shield(holder, "shield")
	check(pane != null, "the raised shield exists as a construct")
	if pane != null:
		check(pane.max_hp > 0.0 and pane.hp == pane.max_hp, "the shield construct starts at full health")
		var sidearm_hit := breaker.stats.damage_at(0.0) * breaker.stats.shield_damage_mult
		approx(sidearm_hit, 52.0, 0.01, "the sidearm carries a 2x shield-construct bonus")
		Game.request_shot(breaker, breaker.get_eye_position(), _aim_at(breaker, holder))
		await _settle(2)
		if is_instance_valid(pane):
			approx(pane.max_hp - pane.hp, sidearm_hit, 1.0, "a sidearm round spends the shield's health")
			check(pane.damage_ratio() > 0.0, "a damaged shield shows its damage")
		var guard := 0
		while pane != null and is_instance_valid(pane) and pane.hp > 0.0 and guard < 12:
			Game.request_shot(breaker, breaker.get_eye_position(), _aim_at(breaker, holder))
			guard += 1
		check(guard < 12, "the sidearm can break the shield")
	await _settle(3)
	check(not holder.abilities.shield_active(), "a depleted shield closes")
	check(holder.abilities.cooldown_left(0) > 0.0, "a broken shield starts its ability's cooldown")
	check(_shot_shield(holder, "shield") == null, "the broken construct leaves the world")
	# A live shield answers a second press by closing early, and only then goes on cooldown.
	holder.abilities.cooldowns[0] = 0.0
	check(holder.abilities.use(0), "the shield can be raised again once its cooldown clears")
	await _settle(4)
	check(holder.abilities.shield_active(), "the second shield is up")
	check(holder.abilities.use(0), "pressing the slot again lowers the shield early")
	check(not holder.abilities.shield_active(), "the retrigger closes the shield")
	check(holder.abilities.cooldown_left(0) > 0.0, "the retrigger starts the cooldown")
	await _settle(3)
	check(_shot_shield(holder, "shield") == null, "the lowered construct leaves the world")

	# --- Ranger: Blighted Rounds
	var ranger := _ability_pawn("ranger", 906, 0, Vector3(-14, 0.1, 12), 0.0)
	var target := _ability_pawn("vanguard", 907, 1, Vector3(-14, 0.1, 5), 0.0)
	made.append_array([ranger, target])
	# A practice wall, so every blighted round lands somewhere the test can point at.
	var wall := StaticBody3D.new()
	wall.collision_layer = Kit.WORLD_LAYER
	wall.collision_mask = 0
	wall.position = Vector3(-14, 2.0, 8.0)
	var wall_shape := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(8, 4, 0.4)
	wall_shape.shape = wall_box
	wall.add_child(wall_shape)
	host.add_child(wall)
	_equip_abilities(ranger, ["blight", "dash"])
	Game.pawns = [ranger, target]
	await _settle(4)
	var blight_def: GadgetDef = Db.gadget("blight")
	check(ranger.abilities.use(0), "the ranger can arm blighted rounds")
	check(ranger.abilities.blight_shots_left == int(round(blight_def.power)),
		"arming loads five blighted rounds (got %d)" % ranger.abilities.blight_shots_left)
	check(not ranger.abilities.ready(0), "an armed slot cannot be cast again")
	check(not ranger.abilities.gun_hidden(), "the ranger keeps their weapon")
	for i in int(round(blight_def.power)):
		ranger.weapons[0].cooldown = 0.0
		ranger.swap_lock = 0.0
		ranger.weapons[0].try_fire()
	check(ranger.abilities.blight_shots_left == 0, "five shots spend the armed rounds")
	check(ranger.abilities.cooldown_left(0) > 0.0, "the cooldown starts once the last round is spent")
	var pools := _blight_pools(fx)
	check(pools.size() == int(round(blight_def.power)), "every blighted round left a pool (%d)" % pools.size())
	if not pools.is_empty():
		var pool: Node3D = pools[0]
		target.global_position = Vector3(pool.global_position.x, 0.1, pool.global_position.z)
		var hp_before := target.health.hp
		Game.request_zone_tick(ranger, pool.global_position, blight_def.radius, blight_def.amount)
		approx(target.health.hp, hp_before - blight_def.amount, 0.01, "a blight pool ticks its damage")
		var hp_after := target.health.hp
		Game.request_zone_tick(ranger, pool.global_position, blight_def.radius, blight_def.amount)
		approx(target.health.hp, hp_after, 0.01, "overlapping pools cannot tick one victim twice")
		await _settle(3)
		check(target.speed_multiplier() < 1.0, "the blight slows whoever stands in it")
	# Blighted Rounds ride either weapon: a secondary shot spends an armed round and
	# leaves its pool just like the primary does.
	ranger.abilities.cooldowns[0] = 0.0
	check(ranger.abilities.use(0), "the ranger can re-arm after the cooldown")
	check(ranger.equip(1), "the ranger draws the secondary")
	ranger.weapons[1].ammo = 20
	ranger.weapons[1].reserve = 40
	var pools_before := _blight_pools(fx).size()
	ranger.swap_lock = 0.0
	ranger.weapons[1].cooldown = 0.0
	ranger.weapons[1].try_fire()
	check(ranger.abilities.blight_shots_left == int(round(blight_def.power)) - 1,
		"a secondary shot spends an armed round (got %d)" % ranger.abilities.blight_shots_left)
	check(_blight_pools(fx).size() > pools_before, "a secondary round leaves its pool")
	for i in int(round(blight_def.power)) - 1:
		ranger.swap_lock = 0.0
		ranger.weapons[1].cooldown = 0.0
		ranger.weapons[1].try_fire()
	check(ranger.abilities.blight_shots_left == 0, "a secondary empties the armed rounds")
	check(ranger.abilities.cooldown_left(0) > 0.0,
		"the cooldown follows the secondary's last round")

	# A death drops the armed rounds, so no ammunition tracker outlives the player.
	ranger.abilities.cooldowns[0] = 0.0
	check(ranger.abilities.use(0), "the ranger can arm a second time")
	# `previous_phase` already holds the pre-test phase in this function's scope.
	var death_phase := Game.phase
	Game.phase = Game.Phase.LOADOUT
	ranger.health.kill(target)
	Game.phase = death_phase
	check(not ranger.is_alive, "the ranger's death lands")
	check(not ranger.abilities.blight_armed(), "dying clears the armed blighted rounds")
	check(ranger.abilities.readout(0).get("mode", "") != "armed",
		"a dead ranger's pill no longer counts blighted shots")

	# --- Support: Med Beam
	var support := _ability_pawn("support", 908, 0, Vector3(20, 0.1, 20), 0.0)
	var patient := _ability_pawn("ranger", 909, 0, Vector3(20, 0.1, 15), 0.0)
	var near := _ability_pawn("warden", 910, 0, Vector3(22, 0.1, 15), 0.0)
	made.append_array([support, patient, near])
	_equip_abilities(support, ["medbeam", "pod"])
	Game.pawns = [support, patient, near]
	await _settle(4)
	var med_def: GadgetDef = Db.gadget("medbeam")
	patient.health.hp = 40.0
	near.health.hp = 60.0
	support.health.hp = 80.0
	var charge_before := support.abilities.charge_ratio(0)
	support.abilities.set_held(0, true)
	check(support.abilities.is_channeling(0), "holding the key starts the med beam")
	support.abilities.tick(0.6)
	check(patient.health.hp > 40.0, "the beam mends the teammate under it")
	check(near.health.hp > 60.0, "the beam chains to an ally beside the patient")
	check(support.health.hp > 80.0, "the beam mends the support too")
	check(support.abilities.charge_ratio(0) < charge_before, "channelling drains the bar")
	support.abilities.set_held(0, false)
	check(not support.abilities.is_channeling(0), "releasing the key stops the beam")
	var drained := support.abilities.charge_ratio(0)
	support.abilities.tick(1.0)
	check(support.abilities.charge_ratio(0) > drained, "the bar refills while the beam is idle")
	check(med_def.charge_time > 0.0 and med_def.cooldown <= 0.0, "the med beam runs on charge alone")

	# --- Quick Med: the third slot every loadout carries
	support.health.hp = 40.0
	check(support.abilities.slot(2) != null and support.abilities.slot(2).id == "quick_med",
		"every player carries a quick med in the third slot")
	check(vanguard.abilities.slot(2) != null and vanguard.abilities.slot(2).id == "quick_med",
		"the med kit comes with every class, not from a pool")
	check(support.abilities.use(2), "the quick med can be started below full health")
	approx(support.health.hp, 40.0, 0.001, "the heal waits for its windup")
	support.abilities.tick(1.0)
	approx(support.health.hp, 40.0, 0.001, "one second of windup heals nothing yet")
	support.abilities.tick(1.2)
	approx(support.health.hp, 90.0, 0.01, "two seconds later the med restores 50 health")
	check(not support.abilities.use(2), "the quick med goes on cooldown once used")
	support.abilities.tick(30.0)
	support.health.hp = support.health.max_hp
	check(not support.abilities.use(2), "a full-health player cannot waste the med")
	# The same slot reached the way a player does it: a wish on the intent, consumed by
	# the pawn's round gate, and reported to the HUD through the readout.
	support.health.hp = 30.0
	support.intent.wish_ability = 2
	await _settle(2)
	check(str(support.abilities.readout(2).get("mode")) == "active",
		"the med key starts its windup through the pawn")
	support.abilities.tick(2.5)
	approx(support.health.hp, 80.0, 0.01, "the med lands when the key press is used")

	# --- Warden: Static Blink
	var warden := _ability_pawn("warden", 911, 0, Vector3(-20, 0.1, -20), 0.0)
	var zapped := _ability_pawn("ranger", 912, 1, Vector3(-20, 0.1, -23), 0.0)
	var zone_ally := _ability_pawn("vanguard", 913, 0, Vector3(-16, 0.1, -18), 0.0)
	made.append_array([warden, zapped, zone_ally])
	_equip_abilities(warden, ["blink", "pod"])
	Game.pawns = [warden, zapped]
	await _settle(4)
	var blink_def: GadgetDef = Db.gadget("blink")
	var start := warden.global_position
	var zapped_hp := zapped.health.hp
	check(warden.abilities.use(0), "the warden can blink")
	await _settle(3)
	var moved := start.distance_to(warden.global_position)
	check(moved > 2.0, "the blink moves the body (%.1f m)" % moved)
	check(zapped.health.hp < zapped_hp, "the blink shocks an enemy in its path")
	check(warden.abilities.cooldown_left(0) > 0.0, "the blink starts its own short cooldown")
	approx(warden.abilities.zone_cooldown_left(0), blink_def.secondary_cooldown, 0.25,
		"the landing spends the field's long cooldown")
	check(not warden.abilities.use(0), "a second blink waits for its cooldown")
	var fields := _static_fields(fx)
	check(fields.size() == 1, "the blink seeds one lightning field (%d)" % fields.size())
	if not fields.is_empty():
		var field: Node3D = fields[0]
		zone_ally.global_position = Vector3(field.global_position.x + 1.0, 0.1, field.global_position.z + 1.0)
		zone_ally.weapons[0].reserve = 10
		Game.pawns = [warden, zapped, zone_ally]
		await _settle(4)
		check(zone_ally.fire_rate_multiplier() > 1.0, "the static field quickens allied fire")
		check(zone_ally.damage_multiplier() > 1.0, "the static field sharpens allied damage")
		check(zone_ally.speed_multiplier() < 1.0, "the static field slows allies a little")
		var reserve_before: int = zone_ally.weapons[0].reserve
		field.call("_process", 0.6)
		check(zone_ally.weapons[0].reserve > reserve_before, "the field trickles reserve ammo to allies")

	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	for p in made:
		if is_instance_valid(p):
			(p as Node).queue_free()
	wall.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


## Lets both the idle and the physics step run, so a spawned node's own _process and any
## physics query agree before the next assertion.
func _settle(frames: int = 3) -> void:
	for i in frames:
		await get_tree().process_frame
		await get_tree().physics_frame


func _ability_pawn(class_id: String, slot: int, team: int, pos: Vector3, yaw_rad: float) -> Pawn:
	var p := _make_pawn(class_id)
	p.slot = slot
	p.team = team
	p.global_position = pos
	p.yaw = yaw_rad
	p.rotation.y = yaw_rad
	return p


func _equip_abilities(p: Pawn, ids: Array) -> void:
	p.loadout.ability_ids = ids.duplicate()
	p.abilities.setup(p)


func _shot_shield(pawn: Pawn, kind: String) -> AbilityFx.ShieldBody:
	for raw in get_tree().get_nodes_in_group("shot_shield"):
		var body := raw as AbilityFx.ShieldBody
		if body != null and is_instance_valid(body) and not body.is_queued_for_deletion() \
				and body.owner_pawn == pawn and body.kind == kind:
			return body
	return null


func _blight_pools(root: Node) -> Array:
	var out: Array = []
	for child in root.get_children():
		if child is AbilityFx.BlightNode:
			out.append(child)
	return out


func _static_fields(root: Node) -> Array:
	var out: Array = []
	for child in root.get_children():
		if child is AbilityFx.StaticZoneNode:
			out.append(child)
	return out


## A bullet does not stop at its own team: a teammate standing square in the line of fire
## neither takes the shot nor costs it anything, and the enemy behind them is hit for the
## full damage. The same body on the other team does stop it. Support weapons keep their
## friendly hit, because a teammate is what they are aimed at ([support] covers that).
func _test_friendly_fire() -> void:
	print("[friendly fire]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_phase := Game.phase
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var shooter := _make_pawn("ranger")
	var mate := _make_pawn("vanguard")
	var enemy := _make_pawn("vanguard")
	var blocker := _make_pawn("vanguard")
	shooter.global_position = Vector3(0, 0.2, 0)
	mate.global_position = Vector3(0, 0.2, -4)
	enemy.global_position = Vector3(0, 0.2, -8)
	blocker.global_position = Vector3(6, 0.2, -6)
	enemy.team = 1
	blocker.team = 1
	await get_tree().physics_frame
	await get_tree().physics_frame

	# A teammate squarely in the way: the shot carries on to the enemy behind them.
	var mate_hp := mate.health.hp
	var enemy_hp := enemy.health.hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, enemy))
	approx(mate.health.hp, mate_hp, 0.001, "a shot is not absorbed by a teammate")
	check(enemy.health.hp < enemy_hp, "the enemy behind a teammate takes the shot")
	approx(enemy_hp - enemy.health.hp, shooter.stats_primary.damage_at(8.0), 0.8,
		"the teammate in the way costs the shot no damage")
	check(mate.is_alive and enemy.is_alive, "the teammate is untouched and the enemy took the hit")

	# The same body on the other team does stop it: an enemy ahead of their own teammate
	# eats the shot, and the teammate behind them is never touched.
	# One body at a time: teleporting the blocker onto the spot the teammate just left would
	# leave the solver to resolve an overlap that only exists mid-frame, and kick it clear.
	mate.global_position = Vector3(6, 0.2, -3)
	await get_tree().physics_frame
	await get_tree().physics_frame
	blocker.global_position = Vector3(0, 0.2, -4)
	enemy.health.hp = enemy.health.max_hp
	await get_tree().physics_frame
	await get_tree().physics_frame
	var blocker_hp := blocker.health.hp
	var far_hp := enemy.health.hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, enemy))
	check(blocker.health.hp < blocker_hp, "an enemy in the way does stop the shot")
	approx(enemy.health.hp, far_hp, 0.001, "the enemy behind their own teammate is not hit")

	# A barrier still stops a bullet even with a teammate in front of it, and the tracer the
	# client draws ends where the server's ray ends.
	var space := host.get_world_3d().direct_space_state
	var traced: Dictionary = Game.trace_shot(space, shooter, shooter.get_eye_position(), _aim_at(shooter, blocker), 160.0)
	check(not traced.is_empty() and traced.get("collider") == blocker,
		"the shot ray ends on the first enemy it meets")

	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.phase = previous_phase
	shooter.queue_free()
	mate.queue_free()
	enemy.queue_free()
	blocker.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


## Unit direction from a pawn's eye to another pawn's chest.
func _aim_at(from: Pawn, to: Pawn) -> Vector3:
	return (to.get_chest_position() - from.get_eye_position()).normalized()


# --- hit feedback -------------------------------------------------------------

## A body hit reports white, a head hit yellow, the killing hit red, and each one drops a
## damage number at the impact point in the matching colour.
func _test_hit_feedback() -> void:
	print("[hit feedback]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	Game.attach_world(host, pawns_root, fx, null)
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var shooter := _make_pawn("ranger")
	var victim := _make_pawn("vanguard")
	shooter.slot = 900
	victim.slot = 901
	victim.team = 1
	shooter.global_position = Vector3(0, 0.2, 0)
	victim.global_position = Vector3(0, 0.2, -6)
	Game.pawns = [shooter, victim]
	await get_tree().physics_frame
	await get_tree().physics_frame

	var hits: Array = []
	var sink := func(headshot: bool, killed: bool) -> void:
		hits.append([headshot, killed])
	Events.local_hit_confirmed.connect(sink)

	# The band under the head node is the head; the chest is not.
	check(victim.is_head_hit(victim.global_position + Vector3.UP * 1.62), "a hit at the head node is a headshot")
	check(not victim.is_head_hit(victim.get_chest_position()), "a hit at the chest is not a headshot")
	check(victim.is_head_hit(victim.global_position + Vector3.UP * 1.52), "the neck is still inside the head band")

	# Body hit: white marker, white number, and it lands next to the impact.
	victim.health.hp = victim.health.max_hp
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, victim))
	check(hits.size() == 1, "a body hit confirms exactly once (got %d)" % hits.size())
	if hits.size() == 1:
		check(hits[0] == [false, false], "a body hit reports a body hit (%s)" % str(hits[0]))
	var body_number := _last_number(fx)
	check(body_number != null, "a body hit spawns a damage number")
	if body_number != null:
		check(body_number.modulate.is_equal_approx(DamageNumber.HIT), "the body number is white (%s)" % str(body_number.modulate))
		check(int(body_number.text) > 0, "the body number shows the damage (%s)" % body_number.text)
		check(body_number.global_position.distance_to(victim.get_chest_position()) < 1.2, "the number sits where the shot landed")

	# Headshot: yellow marker and yellow number.
	victim.health.hp = victim.health.max_hp
	var head_dir := (victim.get_head_position() - shooter.get_eye_position()).normalized()
	Game.request_shot(shooter, shooter.get_eye_position(), head_dir)
	check(hits.size() == 2 and hits[1] == [true, false], "a level shot at the head confirms a headshot (%s)" % str(hits.slice(1)))
	var head_number := _last_number(fx)
	check(head_number != null and head_number.modulate.is_equal_approx(DamageNumber.HEADSHOT), "the headshot number is yellow")

	# Killing hit: red marker and red number.
	victim.health.hp = 4.0
	Game.request_shot(shooter, shooter.get_eye_position(), _aim_at(shooter, victim))
	check(not victim.is_alive, "the finishing shot kills the target")
	check(hits.size() >= 3 and hits[hits.size() - 1] == [false, true], "the kill confirms as a kill (%s)" % str(hits[hits.size() - 1]))
	var kill_number := _last_number(fx)
	check(kill_number != null and kill_number.modulate.is_equal_approx(DamageNumber.KILL), "the kill number is red")
	check(DamageNumber.color_for(true, true) == DamageNumber.KILL, "a headshot kill still reads as a kill")

	Events.local_hit_confirmed.disconnect(sink)
	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	shooter.queue_free()
	victim.queue_free()
	floor_node.queue_free()
	host.queue_free()
	await get_tree().process_frame


## The most recent number spawned under `root`, or null.
func _last_number(root: Node) -> Label3D:
	var found: Label3D = null
	for child in root.get_children():
		if child is Label3D:
			found = child
	return found


# --- damage direction -------------------------------------------------------

## A hit on the local pawn has to say which way it came from, and the HUD has to keep that
## as a marker near the crosshair: one per hit, capped, fading, and pinned to the right
## screen angle as the camera turns.
func _test_damage_direction() -> void:
	print("[damage direction]")
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	var previous_local := Game.local_pawn
	Game.attach_world(host, pawns_root, fx, null)
	Game.mode = Db.mode("elimination")
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()

	var victim := _make_pawn("vanguard")
	var shooter := _make_pawn("ranger")
	shooter.slot = 901
	shooter.team = 1
	shooter.is_local = false
	victim.global_position = Vector3(0, 0.2, 0)
	shooter.global_position = Vector3(8, 0.2, 0)
	Game.pawns = [victim, shooter]
	Game.local_pawn = victim
	await get_tree().physics_frame
	await get_tree().physics_frame

	var got: Array = []
	var sink := func(direction: Vector3, headshot: bool) -> void:
		got.append([direction, headshot])
	Events.damage_direction.connect(sink)

	# Hit from the right, landing on the victim itself: the marker follows the shooter.
	var applied := victim.take_damage(10.0, shooter, false, victim.global_position + Vector3(0.4, 1.2, 0.0))
	check(applied > 0.0, "the local pawn takes the hit")
	check(got.size() == 1, "one hit raises one damage direction (got %d)" % got.size())
	if got.size() == 1:
		var dir: Vector3 = got[0][0]
		check(dir.x > 0.9 and absf(dir.z) < 0.2, "a shot from the right points right (%s)" % str(dir))
		check(got[0][1] == false, "a body hit is not flagged as a headshot")

	# Hit from the front-left carrying only an impact point: the point is enough on its own.
	victim.health.hp = victim.health.max_hp
	got.clear()
	victim.take_damage(10.0, null, true, victim.global_position + Vector3(-3.0, 1.3, -6.0))
	check(got.size() == 1, "an impact point alone places the marker")
	if got.size() == 1:
		var dir2: Vector3 = got[0][0]
		check(dir2.z < -0.5 and dir2.x < -0.3, "the marker points at the impact (%s)" % str(dir2))
		check(got[0][1] == true, "a headshot is flagged")

	# A wound on someone else's pawn must not mark this screen.
	got.clear()
	shooter.health.hp = shooter.health.max_hp
	shooter.take_damage(10.0, victim, false, shooter.global_position + Vector3(0.3, 1.2, 0.0))
	check(got.is_empty(), "another pawn's wound does not draw a local marker")

	# The HUD's half: the angle map, one marker per hit, the cap and a real draw pass.
	var layer := CanvasLayer.new()
	add_child(layer)
	var hud = _instantiate_ui("res://ui/hud.gd", layer)
	check(hud != null, "HUD built for the damage marker")
	if hud != null:
		# The HUD owns the marker's life; read it from the script rather than restating it.
		var marker_time := float(hud.get_script().get_script_constant_map().get("DAMAGE_MARKER_TIME", 0.0))
		check(marker_time > 0.5, "the HUD declares how long a damage marker lives")
		var ahead := Vector3(0, 0, -1)
		var right := Vector3(1, 0, 0)
		check(absf(hud.damage_screen_angle(ahead, right, ahead)) < 0.01,
			"a hit from ahead maps to the top of the ring")
		check(absf(hud.damage_screen_angle(ahead, right, right) - PI * 0.5) < 0.01,
			"a hit from the right maps to +90 deg")
		check(absf(absf(hud.damage_screen_angle(ahead, right, -ahead)) - PI) < 0.01,
			"a hit from behind maps to 180 deg")
		check(absf(hud.damage_screen_angle(Vector3(-1, 0, 0), Vector3(0, 0, -1), ahead) - PI * 0.5) < 0.01,
			"an attacker straight ahead reads to the right after a 90 deg turn")

		victim.health.hp = victim.health.max_hp
		victim.take_damage(5.0, shooter, false, victim.global_position + Vector3(0.4, 1.2, 0.0))
		var marks: Array = hud.get("_damage_marks")
		check(marks.size() == 1, "the HUD holds one marker for the hit (got %d)" % marks.size())
		if marks.size() == 1:
			check(marks[0]["head"] == false, "the marker remembers it was a body hit")
			approx(float(marks[0]["t"]), marker_time, 0.02, "a fresh marker starts its full life")
		Events.damage_direction.emit(Vector3.ZERO, false)
		check(hud.get("_damage_marks").size() == 1, "a hit with no direction draws nothing")
		for i in 8:
			Events.damage_direction.emit(Vector3(0, 0, -1), i == 0)
		var capped: Array = hud.get("_damage_marks")
		check(capped.size() == 6, "the marker list is capped at six (got %d)" % capped.size())
		check(capped[capped.size() - 1]["head"] == false, "the newest marker is the last one added")

		# A real draw pass with a live pawn and camera, then the fade.
		hud.queue_redraw()
		await get_tree().process_frame
		await get_tree().process_frame
		check(is_instance_valid(hud), "HUD survived a damage-marker draw pass")
		check(hud.get("_damage_marks").size() > 0, "the draw pass does not consume the markers")
		hud._process(marker_time + 0.05)
		check(hud.get("_damage_marks").is_empty(), "markers fade out after their life")

	Events.damage_direction.disconnect(sink)
	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	Game.local_pawn = previous_local
	victim.queue_free()
	shooter.queue_free()
	floor_node.queue_free()
	layer.queue_free()
	host.queue_free()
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
	check(map.health_pickups().size() == Foundry.health_pickup_positions().size(), "the built arena instantiates every health pack")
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

	# A best-of-seven can hit its round cap without anyone reaching four when rounds have
	# been drawn (drawn rounds replay, so the cap can land mid-series). The leader still
	# has to be named; only a level score is a drawn match.
	Game.scores = [3, 2]
	Game.round_index = Game.mode.max_rounds
	Game._after_round()
	check(Game.match_winner == 0, "a cap reached at 3-2 is won by the leader (winner=%d)" % Game.match_winner)
	Game.scores = [2, 2]
	Game._after_round()
	check(Game.match_winner == -1, "a cap reached level is a drawn match (winner=%d)" % Game.match_winner)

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


# --- map: spawn sightlines ---------------------------------------------------

## A spawn bay is not a firing position: from inside one you cannot see the other
## team's bay, at any height a shot starts or lands at. Rays go through the real
## collision geometry and the same layer mask a weapon uses, so a brush that opens
## a lane between the bays is caught here instead of in someone's first 3 seconds.
func _test_spawn_sightlines() -> void:
	print("[spawn sightlines]")
	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	map.name = "Foundry"
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := host.get_world_3d().direct_space_state

	var blocked := func(from: Vector3, to: Vector3) -> bool:
		return not space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, Kit.WORLD_LAYER)).is_empty()

	# The whole interior of each bay, not only the four spawn points: a round can
	# leave the camera anywhere in there, and the shot that kills you starts there.
	var bays: Array = []
	for team in [0, 1]:
		var bay: Array = []
		for i in 4:
			bay.append(map.spawn_transform(team, i).origin)
		var side := 1.0 if team == 0 else -1.0
		for x in [-8.0, -6.0, -4.0, -2.0, 0.0, 2.0, 4.0, 6.0, 8.0]:
			for z in [23.5, 26.0, 28.5, 31.0]:
				bay.append(Vector3(x, 0.0, z * side))
		bays.append(bay)

	# Heights a shot starts at (standing/crouched eye) and lands at (eye, chest, low).
	var from_heights: Array = [Pawn.EYE_STAND, Pawn.EYE_CROUCH]
	var to_heights: Array = [Pawn.EYE_STAND, Pawn.EYE_CROUCH, 1.2, 0.864, 0.5]

	# Every spawn point against every enemy spawn point, every height pair: the exact
	# shot a player eats before they can move after the freeze lifts.
	var open_spawns: Array = []
	for a in 4:
		var p: Vector3 = map.spawn_transform(0, a).origin
		for b in 4:
			var q: Vector3 = map.spawn_transform(1, b).origin
			for hf in from_heights:
				for ht in to_heights:
					if not blocked.call(p + Vector3.UP * hf, q + Vector3.UP * ht):
						open_spawns.append("%d->%d %.2f/%.2f" % [a, b, hf, ht])
	check(open_spawns.is_empty(), "no spawn can shoot into the enemy spawn (%d open: %s)" % [open_spawns.size(), str(open_spawns.slice(0, 3))])

	# The rest of each bay, sampled both ways.
	var open_samples := 0
	var samples := 0
	for point in bays[0]:
		for target in bays[1]:
			samples += 2
			if not blocked.call(point + Vector3.UP * Pawn.EYE_STAND, target + Vector3.UP * 1.2):
				open_samples += 1
			if not blocked.call(target + Vector3.UP * Pawn.EYE_STAND, point + Vector3.UP * 1.2):
				open_samples += 1
	check(open_samples == 0, "the bay interiors are opaque to each other (%d of %d rays open)" % [open_samples, samples])
	print("  bay-to-bay: %d spawn rays + %d bay rays, %d open" % [4 * 4 * from_heights.size() * to_heights.size(), samples, open_spawns.size() + open_samples])

	# Each bay: a floor underfoot, headroom overhead, and the blast wall in front of it.
	for team in [0, 1]:
		var side := -1.0 if team == 0 else 1.0
		for i in 4:
			var p: Vector3 = map.spawn_transform(team, i).origin
			check(blocked.call(p + Vector3.UP * 0.1, p - Vector3.UP * 1.0), "spawn %d/%d stands on the bay floor" % [team, i])
			check(not blocked.call(p + Vector3.UP * 0.1, p + Vector3.UP * 2.0), "spawn %d/%d has headroom" % [team, i])
			var ahead := PhysicsRayQueryParameters3D.create(p + Vector3.UP * Pawn.EYE_STAND, p + Vector3.UP * Pawn.EYE_STAND + Vector3(0, 0, side) * 12.0, Kit.WORLD_LAYER)
			var hit := space.intersect_ray(ahead)
			var wall_z: float = absf(float(hit.get("position", Vector3.ZERO).z)) if not hit.is_empty() else 99.0
			check(absf(wall_z - (Foundry.SPAWN_WALL_Z + 0.5)) <= 0.4, "spawn %d/%d looks at the bay's blast wall (hit |z|=%.2f)" % [team, i, wall_z])

	host.queue_free()
	await get_tree().process_frame


# --- bot aim ----------------------------------------------------------------

## Bot aim is deliberately loose: the jitter is the difference between a squad that can be
## fought and one that deletes a player the moment it is spotted. This pins the band, that
## it tightens with skill and with time on target, and that the real aim path applies it.
## A bot that has closed on an enemy has to shoot. The trigger used to measure the angle to
## the target's chest while `_aim` levelled the weapon on the head, and at arm's length the
## two points are 15 degrees apart — outside the 3-10 degree tolerance — so both sides held
## fire and circled instead of fighting. Sprinting was the second lock: `Weapon.try_fire`
## refuses while sprinting, and the assault sprinted right through the bodies it was meant
## to be shooting.
## A heal-only operator has no shot to take, so an enemy in reach is a reason to give ground.
## This is the Support that used to hold its station in the enemy's face while the fight went
## on around it: with nobody to mend it must take cover, and its rear station has to sit
## behind the threat rather than inside it.
func _test_support_backoff() -> void:
	print("[support backoff]")
	var previous_phase := Game.phase
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()
	var healer := _make_pawn("support")
	var foe := _make_pawn("vanguard")
	foe.team = 1
	await get_tree().physics_frame
	await get_tree().physics_frame
	healer.global_position = Vector3(0, 0.2, 0)
	foe.global_position = Vector3(0, 0.2, -12)
	await get_tree().physics_frame

	var brain := BotBrain.new(healer, Game.director_for(0))
	brain.patient = null
	brain.target = foe
	brain.last_seen = foe.global_position
	brain.last_seen_time = brain._tick
	check(brain._unarmed(), "the support carries nothing that can hurt anyone")
	check(brain._unarmed_backing(), "an enemy in reach with nobody to mend makes it give ground")

	# The point it backs off to cannot be the station the support already holds.
	var station: Vector3 = brain._pushed_back(healer.global_position + Vector3(0, 0, 6))
	check(station.distance_to(foe.global_position) >= BotBrain.SUPPORT_BACKOFF - 0.01,
		"the backoff point sits behind the threat (%.1f m from it)" % station.distance_to(foe.global_position))
	brain._decide(1.0 / 60.0)
	check(brain.state == BotBrain.State.COVER,
		"a support with nothing to mend gives ground instead of holding (%s)" % brain.state_name())
	# With no wall in reach the cover goal falls back to the squad's claim, which is where
	# the support was standing when it loitered: it has to land out of reach instead.
	check(brain.cover_goal.distance_to(foe.global_position) >= BotBrain.SUPPORT_BACKOFF - 0.01,
		"its cover goal is out of the enemy's reach (%.1f m)" % brain.cover_goal.distance_to(foe.global_position))

	# With the enemy at range it keeps its station: the rule is about being in reach.
	foe.global_position = Vector3(0, 0.2, -60)
	brain.last_seen = foe.global_position
	brain.last_seen_time = brain._tick
	brain.target = foe
	check(not brain._unarmed_backing(), "an enemy at range is not a reason to give ground")
	brain._decide(1.0 / 60.0)
	check(brain.state != BotBrain.State.COVER,
		"a support with the enemy at range holds its station (%s)" % brain.state_name())

	Game.phase = previous_phase
	floor_node.queue_free()
	healer.queue_free()
	foe.queue_free()
	await get_tree().physics_frame


func _test_close_range_fire() -> void:
	print("[close-range fire]")
	var previous_phase := Game.phase
	var previous_difficulty := Settings.bot_difficulty
	Game.phase = Game.Phase.LIVE
	Settings.bot_difficulty = 0.55
	var floor_node := _make_floor()

	var shooter := _make_pawn("ranger")
	var foe := _make_pawn("vanguard")
	foe.team = 1
	await get_tree().physics_frame
	await get_tree().physics_frame
	shooter.global_position = Vector3(0, 0.2, 0)
	foe.global_position = Vector3(0, 0.2, -1.5)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var brain := BotBrain.new(shooter, Game.director_for(0))
	brain.target = foe
	brain.last_seen_time = brain._tick
	brain.reaction_left = 0.0
	brain._pause_left = 0.0
	brain._burst_left = 0.0

	# Levelled exactly on the head, the way `_aim` leaves the weapon at this range. The pose
	# is set on the transform rather than through the pawn's own tick, which would slew the
	# aim back to the stub intent's zero and turn this into a test of the wrong thing.
	# Two passes: turning the body moves the head the aim is measured from.
	for i in 2:
		var to := foe.get_head_position() - shooter.get_eye_position()
		shooter.rotation = Vector3(asin(clampf(to.normalized().y, -1.0, 1.0)), atan2(-to.x, -to.z), 0.0)

	check(brain._should_headshot(), "a bot at arm's length goes for the head")
	var chest := (foe.get_chest_position() - shooter.get_eye_position()).normalized()
	var chest_angle := rad_to_deg((-shooter.global_transform.basis.z).angle_to(chest))
	var tolerance := lerpf(9.0, 3.0, brain.skill) + (4.0 if brain.state == BotBrain.State.PUSH else 0.0)
	check(chest_angle > tolerance,
		"the chest reads %.0f deg off the head at arm's length (tolerance %.0f)" % [chest_angle, tolerance])

	var intent := IntentSource.new()
	intent.absolute_aim = true
	brain._trigger(intent, 1.0 / 60.0)
	check(intent.wish_fire, "a bot levelled on the head fires at arm's length")

	# Running is for closing the distance, not for crossing the last few metres of it.
	brain.target = foe
	foe.global_position = Vector3(0, 0.2, -4.0)
	await get_tree().physics_frame
	check(brain._target_in_sprint_range(), "a target at four metres stops the sprint")
	foe.global_position = Vector3(0, 0.2, -40.0)
	await get_tree().physics_frame
	check(not brain._target_in_sprint_range(), "a target across the map is worth sprinting for")

	Game.phase = previous_phase
	Settings.bot_difficulty = previous_difficulty
	floor_node.queue_free()
	shooter.queue_free()
	foe.queue_free()
	await get_tree().physics_frame


func _test_bot_aim() -> void:
	print("[bot aim]")
	var previous_phase := Game.phase
	var previous_difficulty := Settings.bot_difficulty
	Game.phase = Game.Phase.LIVE
	Settings.bot_difficulty = 0.55
	var floor_node := _make_floor()

	var pawn := _make_pawn("ranger")
	var enemy := _make_pawn("vanguard")
	enemy.team = 1
	await get_tree().physics_frame
	pawn.global_position = Vector3(0, 0.2, 0)
	enemy.global_position = Vector3(0, 0.2, -20)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var brain := BotBrain.new(pawn, Game.director_for(0))
	var intent := IntentSource.new()
	intent.absolute_aim = true
	brain.target = enemy
	brain.last_seen_time = brain._tick

	var fresh := brain.aim_error_scale(0.0)
	var settled := brain.aim_error_scale(1.0)
	print("  aim jitter: %.2f deg fresh, %.2f deg settled" % [rad_to_deg(fresh), rad_to_deg(settled)])
	check(rad_to_deg(fresh) >= 2.0 and rad_to_deg(fresh) <= 5.0,
		"a default bot carries 2-5 deg of aim jitter (%.2f)" % rad_to_deg(fresh))
	check(settled < fresh and rad_to_deg(settled) > 0.5,
		"jitter tightens on a held angle without becoming perfect (%.2f deg)" % rad_to_deg(settled))

	Settings.bot_difficulty = 0.0
	var rookie_brain := BotBrain.new(pawn, Game.director_for(0))
	Settings.bot_difficulty = 1.0
	var veteran_brain := BotBrain.new(pawn, Game.director_for(0))
	Settings.bot_difficulty = 0.55
	var rookie := rookie_brain.aim_error_scale(0.0)
	var veteran := veteran_brain.aim_error_scale(0.0)
	check(rookie > veteran * 2.0, "a rookie wobbles far more than a veteran (%.3f vs %.3f)" % [rookie, veteran])

	# The real aim function has to carry that jitter: the yaw it hands the pawn wanders off
	# a stationary target by roughly the design band, and no further.
	var point := enemy.get_head_position() if brain._should_headshot() else enemy.get_chest_position()
	var to := point - pawn.get_eye_position()
	var exact := atan2(-to.x, -to.z)
	var worst := 0.0
	for i in 200:
		brain._aim(intent, 0.016)
		worst = maxf(worst, absf(angle_difference(intent.aim_yaw, exact)))
	print("  aim path: worst %.2f deg off a stationary target, slew %.1f" % [rad_to_deg(worst), intent.aim_speed])
	# The smoothing filter trims the raw band, so the wobble is asserted where it lands: the
	# old band and rate peaked near 0.4 deg, which the floor rejects.
	check(rad_to_deg(worst) > 1.0, "the aim path carries a real wobble to the pawn (worst %.2f deg)" % rad_to_deg(worst))
	check(rad_to_deg(worst) < 5.0, "the aim does not wander off the target (worst %.2f deg)" % rad_to_deg(worst))
	check(intent.aim_speed >= BotBrain.SLEW_LOW and intent.aim_speed <= BotBrain.SLEW_HIGH,
		"tracking speed stays inside the designed slew band (%.1f)" % intent.aim_speed)

	Settings.bot_difficulty = previous_difficulty
	Game.phase = previous_phase
	enemy.queue_free()
	pawn.queue_free()
	floor_node.queue_free()
	await get_tree().process_frame


# --- squad roles --------------------------------------------------------------

## Roles are pinned to operators: EMBER fields exactly one of each, and AZURE's bots take
## the three roles the player's class did not, whichever of the five classes that is.
func _test_squad_roles() -> void:
	print("[squad roles]")
	var previous_mode := Game.mode
	var previous_loadout := Game.local_loadout
	var previous_roster: Array = Game.roster.duplicate(true)
	Game.mode = Db.mode("elimination")
	for class_id in Db.class_order:
		Game.local_loadout = Db.default_loadout(str(class_id))
		Game._build_roster()
		Game._assign_bot_roles()
		var mine := SquadDirector.role_for_class(str(class_id))
		var ember_roles: Array = []
		var azure_roles: Array = []
		var azure_classes: Array = [str(class_id)]
		for entry in Game.roster:
			var cid := str(entry["class_id"])
			if int(entry["team"]) == 1:
				ember_roles.append(SquadDirector.role_for_class(cid))
			elif bool(entry["is_bot"]):
				azure_roles.append(SquadDirector.role_for_class(cid))
				azure_classes.append(cid)
		check(ember_roles.size() == 4, "EMBER should field four bots (%d)" % ember_roles.size())
		for role in SquadDirector.ROLE_ORDER:
			check(ember_roles.count(str(role)) == 1,
				"EMBER must field exactly one %s against a %s player (got %s)" % [role, class_id, str(ember_roles)])
		check(azure_roles.size() == 3, "AZURE should field three bots beside the player (%d)" % azure_roles.size())
		check(not azure_roles.has(mine),
			"AZURE bots must not take the role the player already picked (%s -> %s)" % [class_id, mine])
		var distinct: Array = []
		for role in azure_roles:
			if not distinct.has(role):
				distinct.append(role)
		check(distinct.size() == azure_roles.size(),
			"the three AZURE bots should hold three different roles (%s)" % str(azure_roles))
		var unique_classes: Array = []
		for cid in azure_classes:
			if not unique_classes.has(cid):
				unique_classes.append(cid)
		check(unique_classes.size() == azure_classes.size(),
			"a four-operator squad should not carry a duplicate class (%s)" % str(azure_classes))
	Game.mode = previous_mode
	Game.local_loadout = previous_loadout
	Game.roster = previous_roster


# --- squad plan ---------------------------------------------------------------

## Roles are stable, stations are spread, and the plan gates the push: probe, form up,
## execute — and no execute at all for a squad that is outnumbered.
func _test_squad_plan() -> void:
	print("[squad plan]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	Game.phase = Game.Phase.LIVE
	# No match clock in this test: the plan should be driven by the contacts, not by a
	# round timer left over from an earlier suite.
	Game.mode = null
	Game.pawns = []
	var floor_node := _make_floor()
	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])

	var team: Array = []
	for i in 4:
		var p := _make_pawn("ranger")
		p.slot = 100 + i
		p.team = 0
		p.global_position = Vector3(-3.0 + i * 2.0, 0.2, 20.0)
		Game.pawns.append(p)
		team.append(p)
	var foes: Array = []
	for i in 4:
		var e := _make_pawn("vanguard")
		e.slot = 200 + i
		e.team = 1
		e.global_position = Vector3(-3.0 + i * 2.0, 0.2, -20.0)
		Game.pawns.append(e)
		foes.append(e)
	await get_tree().physics_frame

	# Four identical operators still cover four roles, and a bot keeps its own across ticks.
	director.tick(0.2, team, foes)
	var first_roles: Array = []
	for p in team:
		first_roles.append(director.role_for(p.slot))
	for i in 10:
		director.tick(0.2, team, foes)
		for p in team:
			p.global_position += Vector3(0.3, 0.0, -0.2)
	for i in team.size():
		check(director.role_for(team[i].slot) == first_roles[i],
			"a bot keeps its role across ticks (%d: %s -> %s)" % [team[i].slot, first_roles[i], director.role_for(team[i].slot)])
	var distinct_roles: Array = []
	for role in first_roles:
		if not distinct_roles.has(role):
			distinct_roles.append(role)
	check(distinct_roles.size() == 4,
		"four rangers should still cover four different roles (%s)" % str(first_roles))

	var too_close := 0
	for i in team.size():
		for j in range(i + 1, team.size()):
			var a := director.claim_for(team[i].slot)
			var b := director.claim_for(team[j].slot)
			if a.distance_to(b) < 2.4:
				too_close += 1
	check(too_close == 0, "squad stations must be separated (%d pairs too close)" % too_close)

	# Even numbers and a fresh contact: probe first, then form up, then execute.
	director.report_contact(foes[0], foes[0].global_position)
	var opened := false
	var saw_probe := false
	for i in 40:
		director.tick(0.2, team, foes)
		if director.plan_phase() == SquadDirector.PLAN_PROBE:
			saw_probe = true
		if director.is_executing():
			opened = true
			break
	check(saw_probe, "a fresh contact should open with a probe, not an all-in push")
	check(opened, "an even squad with a contact should open an execute inside 8 s")

	# Two enemies down the squad's throat: nobody pushes.
	for i in range(1, 4):
		team[i].is_alive = false
		Game.pawns.erase(team[i])
	for i in 6:
		director.tick(0.2, team, foes)
	check(not director.is_executing(), "a squad that is outnumbered must not open an execute")
	check(director.plan_phase() == SquadDirector.PLAN_RESET,
		"an outnumbered squad should reset to holding (got %s)" % director.plan_phase())

	for p in team:
		p.queue_free()
	for p in foes:
		p.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	floor_node.queue_free()
	await get_tree().process_frame


# --- cover --------------------------------------------------------------------

## A wounded bot under fire looks for a wall that breaks the shooter's line, and a bot
## being beaten from two sides leaves toward that wall instead of running to its spawn.
func _test_cover_use() -> void:
	print("[cover]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_world := Game.world
	Game.phase = Game.Phase.LIVE
	var world_host := Node3D.new()
	add_child(world_host)
	Game.world = world_host
	var floor_node := _make_floor()
	var block := StaticBody3D.new()
	block.collision_layer = Kit.WORLD_LAYER
	block.collision_mask = 0
	block.position = Vector3(0, 1.0, 26)
	var shape := BoxShape3D.new()
	shape.size = Vector3(4, 2, 1)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	block.add_child(cs)
	world_host.add_child(block)

	var bot := _make_pawn("ranger")
	bot.slot = 100
	bot.team = 0
	bot.global_position = Vector3(0, 0.2, 30)
	var mate := _make_pawn("ranger")
	mate.slot = 101
	mate.team = 0
	mate.global_position = Vector3(4, 0.2, 33)
	var foe := _make_pawn("vanguard")
	foe.slot = 200
	foe.team = 1
	foe.global_position = Vector3(0, 0.2, 23)
	Game.pawns = [bot, mate, foe]
	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	director.tick(0.2, [bot, mate], [foe])
	await get_tree().physics_frame

	bot.health.hp = bot.health.max_hp * 0.4
	bot.health.last_damage_time = Time.get_ticks_msec() / 1000.0
	bot.health.last_attacker = foe
	var brain := BotBrain.new(bot, director)
	brain._decide(0.016)
	check(brain.state == BotBrain.State.COVER,
		"a wounded bot under fire should take cover (got %s)" % brain.state_name())
	check(brain.cover_goal != Vector3.ZERO, "the cover state needs a station to walk to")
	var space := world_host.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(foe.get_eye_position(), brain.cover_goal + Vector3.UP * 1.2, Kit.WORLD_LAYER)
	check(not space.intersect_ray(q).is_empty(), "the chosen cover must break the threat's line")

	# Beaten from two sides: leave the angle, toward cover rather than toward spawn.
	bot.health.hp = bot.health.max_hp * 0.3
	var second := _make_pawn("ranger")
	second.slot = 201
	second.team = 1
	second.global_position = Vector3(2, 0.2, 27)
	Game.pawns.append(second)
	brain._decide(0.016)
	check(brain.state == BotBrain.State.DISENGAGE,
		"a bot at 30%% health under fire should disengage (got %s)" % brain.state_name())
	var goal := brain._goal_point()
	var spawn := Game.spawn_position_for(0)
	check(goal.distance_to(spawn) > goal.distance_to(bot.global_position),
		"a disengaging bot falls back to cover, not to its spawn")

	bot.queue_free()
	mate.queue_free()
	foe.queue_free()
	second.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.world = previous_world
	floor_node.queue_free()
	world_host.queue_free()
	await get_tree().process_frame


# --- suppression ---------------------------------------------------------------

## Cover fire is real: the cover bot keeps the contact's head down with nobody visible,
## and a suppression window is what lets the entry take the angle.
func _test_suppression() -> void:
	print("[suppression]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_world := Game.world
	Game.phase = Game.Phase.LIVE
	var world_host := Node3D.new()
	add_child(world_host)
	Game.world = world_host
	var floor_node := _make_floor()
	var cover_bot := _make_pawn("sentinel")
	cover_bot.slot = 100
	cover_bot.team = 0
	cover_bot.global_position = Vector3(0, 0.2, 20)
	var foe := _make_pawn("vanguard")
	foe.slot = 200
	foe.team = 1
	foe.global_position = Vector3(0, 0.2, -20)
	Game.pawns = [cover_bot, foe]
	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	director.tick(0.2, [cover_bot], [foe])
	await get_tree().physics_frame
	check(director.role_for(100) == SquadDirector.ROLE_COVER,
		"a sentinel is the squad's cover operator (got %s)" % director.role_for(100))

	director.report_contact(foe, foe.global_position)
	director._set_plan(SquadDirector.PLAN_EXECUTE, director.now())
	var brain := BotBrain.new(cover_bot, director)
	var intent := IntentSource.new()
	intent.absolute_aim = true
	brain._decide(0.016)
	check(brain.state == BotBrain.State.SUPPRESS,
		"the cover bot should suppress while the entry takes the angle (got %s)" % brain.state_name())
	brain._trigger(intent, 0.016)
	check(intent.wish_fire, "cover fire should put rounds at the contact point with nobody visible")
	check(brain.suppressing, "the suppressing bot should report its window to the squad")
	check(director.is_suppressing(foe.global_position),
		"the suppression window should cover the contact the squad is pushing on")

	director._set_plan(SquadDirector.PLAN_STAGE, director.now())
	intent.wish_fire = false
	brain._decide(0.016)
	brain._trigger(intent, 0.016)
	check(not intent.wish_fire, "cover fire should stop once the plan is no longer pushing")

	cover_bot.queue_free()
	foe.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.world = previous_world
	floor_node.queue_free()
	world_host.queue_free()
	await get_tree().process_frame


# --- role lock ----------------------------------------------------------------

## A death mid-round must not re-roll the survivors' jobs, and no role pushes before the
## plan actually reaches execute.
func _test_role_lock() -> void:
	print("[role lock]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	Game.phase = Game.Phase.LIVE
	Game.mode = null
	Game.pawns = []
	var floor_node := _make_floor()
	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	var team: Array = []
	for i in 4:
		var p := _make_pawn("ranger")
		p.slot = 100 + i
		p.team = 0
		p.global_position = Vector3(i * 2.0, 0.2, 20)
		Game.pawns.append(p)
		team.append(p)
	var foes: Array = []
	for i in 4:
		var e := _make_pawn("vanguard")
		e.slot = 200 + i
		e.team = 1
		e.global_position = Vector3(i * 2.0, 0.2, -20)
		Game.pawns.append(e)
		foes.append(e)
	await get_tree().physics_frame

	director.tick(0.2, team, foes)
	var before: Dictionary = {}
	var entry_pawn: Pawn = null
	for p in team:
		before[p.slot] = director.role_for(p.slot)
		if before[p.slot] == SquadDirector.ROLE_ENTRY:
			entry_pawn = p
	check(entry_pawn != null, "one of four rangers should hold the entry role")

	# A fresh contact alone is not a push order.
	director.report_contact(foes[0], foes[0].global_position)
	director.tick(0.2, team, foes)
	for p in team:
		check(not director.should_push(p.slot),
			"no role pushes before the plan reaches execute (%s at %s)" % [before[p.slot], director.plan_phase()])

	# The entry dies: the survivors keep the jobs they were holding.
	if entry_pawn != null:
		entry_pawn.is_alive = false
		Game.pawns.erase(entry_pawn)
		director.tick(0.2, team, foes)
		for p in team:
			if p == entry_pawn:
				continue
			check(director.role_for(p.slot) == before[p.slot],
				"a death must not re-roll a survivor's role (%s -> %s)" % [before[p.slot], director.role_for(p.slot)])

	for p in team:
		p.queue_free()
	for p in foes:
		p.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	floor_node.queue_free()
	await get_tree().process_frame


# --- support works the back ---------------------------------------------------

## The support trails the squad and mends from there: it never closes on the enemy like the
## assault does, it does not shoot at what its weapon cannot hurt, and its station sits
## behind the ally it is treating.
func _test_support_rear() -> void:
	print("[support rear]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	var previous_world := Game.world
	Game.phase = Game.Phase.LIVE
	Game.mode = null
	Game.pawns = []
	var world_host := Node3D.new()
	add_child(world_host)
	Game.world = world_host
	var floor_node := _make_floor()

	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	var entry := _make_pawn("vanguard")
	entry.slot = 100
	entry.team = 0
	entry.global_position = Vector3(0, 0.2, 0)
	var wounded := _make_pawn("ranger")
	wounded.slot = 102
	wounded.team = 0
	wounded.global_position = Vector3(2, 0.2, 3)
	var healer := _make_pawn("support")
	healer.slot = 103
	healer.team = 0
	healer.global_position = Vector3(-2, 0.2, 12)
	var foe := _make_pawn("vanguard")
	foe.slot = 200
	foe.team = 1
	foe.global_position = Vector3(0, 0.2, -18)
	Game.pawns = [entry, wounded, healer, foe]
	await get_tree().physics_frame
	wounded.health.hp = wounded.health.max_hp * 0.35
	director.report_contact(foe, foe.global_position)

	var brain := BotBrain.new(healer, director)
	var out := StubIntent.new()
	for i in 8:
		brain.think(0.05, out)
	check(brain.patient == wounded, "the healer treats the wounded teammate, not the enemy")
	check(brain.state != BotBrain.State.PUSH, "the support never joins the push")
	check(brain.state != BotBrain.State.ENGAGE,
		"the support holds the rear instead of closing on the enemy (%s)" % brain.state_name())
	check(brain.waypoint.distance_to(foe.global_position) > entry.global_position.distance_to(foe.global_position),
		"the support stations further from the enemy than the entry does (%s)" % str(brain.waypoint))
	check(brain.waypoint.distance_to(wounded.global_position) > 4.0,
		"the support stands off behind the patient, not on top of it (%.1f m)" % brain.waypoint.distance_to(wounded.global_position))
	check(healer.aim_debug == wounded, "the support aims at the patient it is mending")
	# The station is behind the entry's shoulder, measured along the squad's own advance.
	var to_enemy := foe.global_position - healer.global_position
	to_enemy.y = 0.0
	to_enemy = to_enemy.normalized()
	var behind_entry: float = (entry.global_position - brain.waypoint).dot(to_enemy)
	check(behind_entry > 1.0,
		"the support stations behind the entry, not level with it (%.1f m back)" % behind_entry)
	check(out.wish_weapon != IntentSource.WEAPON_SECONDARY,
		"the support keeps its heal weapon in hand instead of swapping to the sidearm")

	# A patient that walks into the fight must not drag the healer in front of the entry.
	wounded.global_position = Vector3(0, 0.2, -10)
	for i in 3:
		brain.think(0.05, out)
	var still_behind: float = (entry.global_position - brain.waypoint).dot(to_enemy)
	check(still_behind > 0.0,
		"a patient ahead of the line does not pull the support in front of the entry (%.1f m back)" % still_behind)

	# Nothing to mend: it still holds the rear and does not shoot a weapon that cannot hurt.
	wounded.health.hp = wounded.health.max_hp
	brain.think(0.05, out)
	check(brain.patient == null, "a healthy squad leaves the healer nobody to mend")
	check(not out.wish_fire, "the support does not fire at enemies its weapon cannot hurt")
	check(brain.state == BotBrain.State.HOLD,
		"the support keeps its rear station with nothing to mend (%s)" % brain.state_name())

	healer.intent = StubIntent.new()
	for p in [entry, wounded, healer, foe]:
		p.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	Game.world = previous_world
	floor_node.queue_free()
	world_host.queue_free()
	await get_tree().process_frame


# --- role line (loadout) ------------------------------------------------------

## The loadout line is generated from the selected class, for every selectable operator,
## and the support role falls back to the warden when the healer is already taken.
func _test_role_line() -> void:
	print("[role line]")
	var previous_mode := Game.mode
	var previous_loadout := Game.local_loadout
	Game.mode = Db.mode("elimination")
	var expected := {
		"vanguard": "ENTRY",
		"sentinel": "COVER",
		"ranger": "FLANK",
		"support": "SUPPORT",
		"warden": "SUPPORT",
	}
	var screen: Control = preload("res://ui/loadout.gd").new()
	add_child(screen)
	for class_id in Db.class_order:
		Game.local_loadout = Db.default_loadout(str(class_id))
		screen.refresh()
		var text: String = screen._role_line.text
		var role: String = expected[str(class_id)]
		var class_text: String = (Db.classes[str(class_id)] as ClassDef).display_name
		check(text.contains(role),
			"the role line should name the %s role for a %s (got \"%s\")" % [role, class_id, text])
		check(text.contains(class_text),
			"the role line should name the operator %s (got \"%s\")" % [class_text, text])
		for other in SquadDirector.ROLE_ORDER:
			if str(other).to_upper() == role:
				continue
			check(text.contains(str(other).to_upper()),
				"the role line should list the %s the bots will fill when the player is %s (got \"%s\")" % [other, role, text])
	# Switching operator on the open screen rewrites the line live, rather than leaving the
	# previous class's role sitting on it.
	Game.local_loadout = Db.default_loadout("vanguard")
	screen.refresh()
	check(screen._role_line.text.contains("ENTRY"),
		"the role line should follow the deployed class (got \"%s\")" % screen._role_line.text)
	screen._select_class("support")
	check(screen._role_line.text.contains("SUPPORT (Support)"),
		"choosing another operator should rewrite the role line (got \"%s\")" % screen._role_line.text)
	check(SquadDirector.class_for_role(SquadDirector.ROLE_SUPPORT, []) == "support",
		"the support role prefers the healer")
	check(SquadDirector.class_for_role(SquadDirector.ROLE_SUPPORT, ["support"]) == "warden",
		"the support role falls back to the warden when the healer is taken")
	check(SquadDirector.role_for_class("warden") == SquadDirector.ROLE_SUPPORT,
		"a warden plays the support role")
	screen.queue_free()
	Game.mode = previous_mode
	Game.local_loadout = previous_loadout
	await get_tree().process_frame


# --- debug overlay ------------------------------------------------------------

## F3's text is read from the live directors: plan phase, per-bot role and element, and the
## squad's focus target or an explicit "none".
func _test_debug_overlay() -> void:
	print("[debug overlay]")
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	var previous_round := Game.round_index
	var previous_time := Game.phase_time
	var previous_directors: Dictionary = Game.directors
	var previous_world := Game.world
	Game.phase = Game.Phase.LIVE
	Game.mode = null
	Game.round_index = 2
	Game.phase_time = 121.0
	Game.pawns = []
	var world_host := Node3D.new()
	add_child(world_host)
	Game.world = world_host
	var floor_node := _make_floor()

	var director := SquadDirector.new()
	director.setup(0, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	var enemy_director := SquadDirector.new()
	enemy_director.setup(1, [Vector3(-10, 0, 0), Vector3(0, 0, 0), Vector3(10, 0, 0)])
	Game.directors = { 0: director, 1: enemy_director }

	var bot := _make_pawn("ranger")
	bot.slot = 100
	bot.team = 0
	bot.display_name = "Kestrel"
	bot.global_position = Vector3(0, 0.2, 20)
	var mate := _make_pawn("sentinel")
	mate.slot = 101
	mate.team = 0
	mate.display_name = "Anvil"
	mate.global_position = Vector3(3, 0.2, 20)
	var foe := _make_pawn("vanguard")
	foe.slot = 200
	foe.team = 1
	foe.display_name = "Vulture"
	foe.global_position = Vector3(0, 0.2, -20)
	Game.pawns = [bot, mate, foe]
	await get_tree().physics_frame

	director.report_contact(foe, foe.global_position)
	for i in 3:
		director.tick(0.2, [bot, mate], [foe])
		enemy_director.tick(0.2, [foe], [bot, mate])
	# The overlay only prints role and element for a bot-driven pawn: give these two the real
	# intent, then assert without letting a physics frame tick them first.
	bot.intent = BotIntent.new(bot, director)
	mate.intent = BotIntent.new(mate, director)

	var overlay: Control = preload("res://ui/debug_overlay.gd").new()
	add_child(overlay)
	var text := _overlay_text(overlay.build_lines())
	var lower := text.to_lower()
	check(text.contains("round 2"),
		"the overlay should show the live round (got \"%s\")" % text)
	check(text.contains("LIVE"),
		"the overlay should show the live phase (got \"%s\")" % text)
	check(text.contains(Game.team_name(0)) and text.contains(Game.team_name(1)),
		"the overlay should list both teams")
	check(text.contains(director.plan_phase().to_upper()),
		"the overlay should print the director's plan phase (%s)" % director.plan_phase())
	check(lower.contains("flank"),
		"the overlay should print the ranger's live role (got \"%s\")" % text)
	check(lower.contains("assault"),
		"the overlay should print the role's element")
	check(text.contains("Kestrel") and text.contains("Anvil"),
		"the overlay should list the live squad")
	check(text.contains("focus " + foe.display_name),
		"the overlay should name the director's focus target (got \"%s\")" % text)

	director.contacts.clear()
	var empty_text := _overlay_text(overlay.build_lines())
	check(empty_text.contains("focus none"),
		"the overlay should say focus none when the squad has no target (got \"%s\")" % empty_text)

	overlay.queue_free()
	bot.intent = StubIntent.new()
	mate.intent = StubIntent.new()
	bot.queue_free()
	mate.queue_free()
	foe.queue_free()
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	Game.round_index = previous_round
	Game.phase_time = previous_time
	Game.directors = previous_directors
	Game.world = previous_world
	floor_node.queue_free()
	world_host.queue_free()
	await get_tree().process_frame


func _overlay_text(lines: Array) -> String:
	var parts := PackedStringArray()
	for line in lines:
		var row: Dictionary = line
		parts.append(str(row["text"]))
	return "\n".join(parts)


func _test_bot_match() -> void:
	print("[bot match]")
	var args := OS.get_cmdline_user_args()
	if "--quick" in args:
		print("  skipped (--quick)")
		return
	# The round is a stochastic process: spawn pick, bot decisions and shot spread all draw
	# from the global RNG, and sampling it once made this check a coin flip (rounds with 1
	# kill and 141 damage next to rounds with 5 kills and 800). Seed it, and run the suite
	# with --fixed-fps so the frame deltas are fixed too, or the same seed still produces
	# different rounds. This seed lands a round with real exchanges over the clock; a seed
	# with no contact at all would only move the flake from random to permanent.
	seed(1)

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


## A round on the two maps whose layouts stress pathing hardest: Relay Station's three levels
## and Dune Vault's open ground and trench. This does not ask for a firefight (that is
## `_test_bot_match`); it asks that bots leave their spawns and that nobody ends up outside
## the shell.
func _test_map_rounds() -> void:
	print("[map rounds]")
	if "--quick" in OS.get_cmdline_user_args():
		print("  skipped (--quick)")
		return
	for id in ["relay_station", "dune_vault"]:
		await _test_map_round(id)


func _test_map_round(id: String) -> void:
	var host := Node3D.new()
	add_child(host)
	var map: Arena = MapCatalog.create(id)
	if map == null:
		check(false, "%s: could not build for a round" % id)
		host.queue_free()
		return
	host.add_child(map)
	map.build()
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var effects := Node3D.new()
	host.add_child(effects)
	var home := Game.map_id
	Game.set_map_id(id)
	Game.attach_world(host, pawns_root, effects, map)
	Game.start_offline("MapTest")
	Game.mode.round_time = 25.0
	Game.mode.freeze_time = 0.3
	Game.mode.round_end_time = 0.3
	Game.request_deploy(Db.default_loadout("vanguard"))
	await get_tree().physics_frame
	check(Game.all_pawns().size() == 8, "%s: eight pawns should deploy" % id)
	var starts := {}
	for p in Game.all_pawns():
		starts[p] = p.global_position
	var frames := 0
	while frames < 900 and Game.last_round_reason == "":
		await get_tree().physics_frame
		frames += 1
	var moved := 0
	var fell := 0
	for p in Game.all_pawns():
		var start: Vector3 = starts.get(p, p.global_position)
		if p.global_position.distance_to(start) > 3.0:
			moved += 1
		if p.global_position.y < -12.0:
			fell += 1
	print("  %s: %d of 8 moved off spawn, %d out of bounds" % [id, moved, fell])
	check(moved >= 6, "%s: bots must leave their spawns on this layout (%d of 8)" % [id, moved])
	check(fell == 0, "%s: no bot may end up outside the shell (%d)" % [id, fell])
	Game.leave_to_menu("")
	Game.set_map_id(home)
	host.queue_free()
	await get_tree().process_frame


# --- maps: roster, reachability and coherence --------------------------------

## Every shipped arena is built for real, then checked the same way: the nav mesh reaches
## every named segment from both spawns and every health pack, each pack sits on a floor and
## is spread out, no bay can trade shots with the other, the perimeter is sealed, and the
## segment data names every class. A failure names the map and the segment, so an arena that
## strands a player or forgets a playstyle is never shipped.
func _test_maps() -> void:
	print("[maps]")
	check(MapCatalog.shipped().size() == MapCatalog.ENTRIES.size(),
		"every catalogued arena must be shipped (%d of %d)" % [MapCatalog.shipped().size(), MapCatalog.ENTRIES.size()])
	var seen := {}
	for entry in MapCatalog.ENTRIES:
		var id := str(entry["id"])
		check(not seen.has(id), "duplicate map id '%s'" % id)
		seen[id] = true
		check(ResourceLoader.exists(str(entry["script"])), "map '%s' has no builder at %s" % [id, str(entry["script"])])
		check(not str(entry["brief"]).is_empty(), "map '%s' needs a menu brief" % id)
	# Online sync: a client follows the host's arena, but only before the spawn payload and
	# only to a map that builds.
	var home := Game.map_id
	check(Game.follows_map("relay_station", Game.Phase.LOADOUT), "a client must follow the host's map in LOADOUT")
	check(not Game.follows_map(home, Game.Phase.LOADOUT), "a client must not rebuild the map it already has")
	check(not Game.follows_map("relay_station", Game.Phase.LIVE), "a client must never swap maps mid-round")
	check(not Game.follows_map("no_such_map", Game.Phase.LOADOUT), "a client must ignore an unknown map id")
	Game.set_map_id(home)
	for entry in MapCatalog.shipped():
		await _verify_map(entry)


func _verify_map(entry: Dictionary) -> void:
	var id := str(entry["id"])
	var host := Node3D.new()
	add_child(host)
	var map: Arena = MapCatalog.create(id)
	if map == null:
		check(false, "map '%s' could not be created" % id)
		host.queue_free()
		return
	host.add_child(map)
	map.build()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space := host.get_world_3d().direct_space_state
	var half := map.arena_half()

	# --- segment data: five named places that between them answer every class ---
	var segments: Array = map.segments()
	check(segments.size() == 5, "%s: five segments, got %d" % [id, segments.size()])
	var favored := {}
	var names := {}
	for seg in segments:
		names[str(seg.get("name", ""))] = true
		for c in seg.get("favors", []):
			favored[str(c)] = true
	check(names.size() == segments.size(), "%s: segment names must be unique" % id)
	for cls in ["vanguard", "ranger", "warden", "sentinel", "support"]:
		check(favored.has(cls), "%s: no segment favours the %s" % [id, cls])

	# --- health packs: on a floor, inside the walls, spread out and near every segment ---
	var packs: Array = map.health_pickups()
	check(packs.size() >= 5, "%s: needs at least five health packs (got %d)" % [id, packs.size()])
	var spots: Array = []
	for p in packs:
		spots.append((p as Node3D).global_position)
	var min_gap := 999.0
	for i in spots.size():
		var point: Vector3 = spots[i]
		check(absf(point.x) < half.x and absf(point.z) < half.y, "%s: health pack %d sits inside the walls" % [id, i])
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(point + Vector3.UP * 2.0, point + Vector3.DOWN * 1.2, Kit.WORLD_LAYER))
		check(not down.is_empty() and absf((down["position"] as Vector3).y - point.y) < 0.3,
			"%s: health pack %d sits on a floor (hit %s)" % [id, i, str(down.get("position", "nothing"))])
		for j in i:
			min_gap = minf(min_gap, point.distance_to(spots[j]))
	check(min_gap >= 8.0, "%s: health packs are spread out (closest %.1f m)" % [id, min_gap])
	for seg in segments:
		var anchor: Vector3 = seg.get("anchor", Vector3.ZERO)
		var nearest := 999.0
		for point in spots:
			nearest = minf(nearest, anchor.distance_to(point))
		check(nearest <= 20.0, "%s/%s: no health pack within 20 m (nearest %.1f)" % [id, str(seg.get("name")), nearest])
		check(_fits(space, anchor), "%s/%s: a body does not fit on the segment anchor" % [id, str(seg.get("name"))])

	# --- the shell: no hole to the void and no gap in the perimeter ---
	var holes: Array = []
	var gx := -half.x + 2.0
	while gx <= half.x - 2.0:
		var gz := -half.y + 2.0
		while gz <= half.y - 2.0:
			var probe := Vector3(gx, 9.0, gz)
			if space.intersect_ray(PhysicsRayQueryParameters3D.create(probe, probe + Vector3.DOWN * 16.0, Kit.WORLD_LAYER)).is_empty():
				holes.append(str(Vector3(gx, 0, gz)))
			gz += 6.0
		gx += 6.0
	check(holes.is_empty(), "%s: the floor has holes to the void (%d, e.g. %s)" % [id, holes.size(), str(holes.slice(0, 3))])
	check(_perimeter_leaks(space, half).is_empty(), "%s: the perimeter is not sealed (%s)" % [id, str(_perimeter_leaks(space, half).slice(0, 3))])

	# --- spawn bays: no straight ray from one bay to the other ---
	var bay_a: Array = map.bay_samples(0)
	var bay_b: Array = map.bay_samples(1)
	check(bay_a.size() >= 8 and bay_b.size() >= 8, "%s: spawn bay samples missing (%d/%d)" % [id, bay_a.size(), bay_b.size()])
	var open: Array = []
	for p in bay_a:
		for q in bay_b:
			for hf in [Pawn.EYE_STAND, Pawn.EYE_CROUCH]:
				for ht in [Pawn.EYE_STAND, Pawn.EYE_CROUCH, 1.2, 0.864, 0.5]:
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create((p as Vector3) + Vector3.UP * hf, (q as Vector3) + Vector3.UP * ht, Kit.WORLD_LAYER))
					if hit.is_empty():
						open.append("%s -> %s" % [str(p), str(q)])
						break
				if not open.is_empty():
					break
			if open.size() >= 3:
				break
		if open.size() >= 3:
			break
	check(open.is_empty(), "%s: a spawn bay can be shot into from the other (%s)" % [id, str(open.slice(0, 3))])

	# --- navigation: every segment and every pack reachable from both spawns ---
	var region := map.nav_region
	check(region != null and region.navigation_mesh != null, "%s: navigation mesh baked" % id)
	if region == null or region.navigation_mesh == null:
		host.queue_free()
		await get_tree().physics_frame
		return
	check(region.navigation_mesh.get_polygon_count() > 40, "%s: nav mesh looks empty (%d polys)" % [id, region.navigation_mesh.get_polygon_count()])
	for i in 6:
		await get_tree().physics_frame
	var nav_map := region.get_navigation_map()
	NavigationServer3D.map_force_update(nav_map)
	var spawn_a := map.spawn_center(0)
	var spawn_b := map.spawn_center(1)
	var lane_path := NavigationServer3D.map_get_path(nav_map, spawn_a, spawn_b, true)
	check(lane_path.size() >= 2, "%s: nav mesh connects both spawns" % id)
	for seg in segments:
		var anchor: Vector3 = seg.get("anchor", Vector3.ZERO)
		for team in [0, 1]:
			var from := map.spawn_center(team)
			var path := NavigationServer3D.map_get_path(nav_map, from, anchor, true)
			var end: Vector3 = path[path.size() - 1] if path.size() > 0 else Vector3.ZERO
			check(path.size() >= 2 and end.distance_to(anchor) < 4.0,
				"%s/%s: unreachable from spawn %d (%d points, ends %s)" % [id, str(seg.get("name")), team, path.size(), str(end.snapped(Vector3(0.1, 0.1, 0.1)))])
	for i in spots.size():
		var pack_path := NavigationServer3D.map_get_path(nav_map, spawn_a, spots[i], true)
		var pack_end: Vector3 = pack_path[pack_path.size() - 1] if pack_path.size() > 0 else Vector3.ZERO
		check(pack_path.size() >= 2 and pack_end.distance_to(spots[i]) < 3.0, "%s: health pack %d is unreachable" % [id, i])

	# --- bots need cover to station on ---
	var cover: Array = map.cover_spots()
	check(cover.size() >= 8, "%s: authored cover spots (%d)" % [id, cover.size()])
	for spot in cover:
		var pos: Vector3 = spot["pos"]
		check(absf(pos.x) < half.x and absf(pos.z) < half.y, "%s: a cover spot sits outside the walls" % id)

	host.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame


func _fits(space: PhysicsDirectSpaceState3D, pos: Vector3) -> bool:
	var probe := CapsuleShape3D.new()
	probe.radius = 0.36
	probe.height = 1.7
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.9)
	query.collision_mask = Kit.MOVE_MASK
	query.margin = 0.01
	return space.intersect_shape(query, 1).is_empty()


## Rays cast outward from just inside each wall. A miss is a hole a player can walk out of.
func _perimeter_leaks(space: PhysicsDirectSpaceState3D, half: Vector2) -> Array:
	var leaks: Array = []
	for axis in [0, 1]:
		for sign in [-1.0, 1.0]:
			# Sample along the wall being walked, not along the axis it faces: on a rectangular
			# map the two differ and the far end samples open sky.
			var limit: float = half.y if axis == 0 else half.x
			var along := -limit + 2.0
			while along <= limit - 2.0:
				var inside := Vector3.ZERO
				var dir := Vector3.ZERO
				if axis == 0:
					inside = Vector3(half.x * sign - sign * 0.6, 0.0, along)
					dir = Vector3(sign, 0.0, 0.0)
				else:
					inside = Vector3(along, 0.0, half.y * sign - sign * 0.6)
					dir = Vector3(0.0, 0.0, sign)
				var from := inside + Vector3.UP * 1.2
				if space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 3.0, Kit.WORLD_LAYER)).is_empty():
					leaks.append(str(inside))
				along += 4.0
	return leaks


func _test_pings() -> void:
	print("[pings]")
	var previous_world := Game.world
	var previous_pawns_root := Game.pawns_root
	var previous_effects := Game.effects_root
	var previous_map := Game.map
	var previous_pawns := Game.pawns
	var previous_phase := Game.phase
	var previous_mode := Game.mode
	var previous_local := Game.local_pawn
	var host := Node3D.new()
	add_child(host)
	var pawns_root := Node3D.new()
	host.add_child(pawns_root)
	var fx := Node3D.new()
	host.add_child(fx)
	Game.attach_world(host, pawns_root, fx, null)
	Game.mode = Db.mode("elimination")
	Game.phase = Game.Phase.LIVE
	var floor_node := _make_floor()
	Pings.clear()

	var me := _make_pawn("vanguard")
	me.slot = 900
	var foe := _make_pawn("ranger")
	foe.slot = 901
	foe.team = 1
	me.global_position = Vector3(0, 0.2, 0)
	foe.global_position = Vector3(20, 0.2, 0)
	Game.pawns = [me, foe]
	Game.local_pawn = me
	await get_tree().physics_frame

	# A callout belongs to one team and always names who placed it.
	check(Pings.place(0, 900, "Vanta", Vector3(5, 0, 0), -1), "a player places a callout")
	check(Pings.visible_for(0).size() == 1, "the placing team sees its own callout")
	check(Pings.visible_for(1).is_empty(), "the other team does not see it")
	var ping: Pings.Ping = Pings.visible_for(0)[0]
	check(ping.placer == "Vanta" and ping.slot == 900, "the callout carries who placed it")
	# Only the viewer's own squad's markers reach the screen: a callout the enemy placed is
	# in their list and never drawn for us, not even for the frame it is spawned in.
	check(ping.marker != null and not ping.marker.visible,
		"a callout is not drawn before the viewer's team is resolved")
	check(Pings.place(1, 901, "Rook", Vector3(-5, 0, 0), -1), "the enemy squad places its own callout")
	var theirs: Pings.Ping = Pings.visible_for(1)[0]
	check(theirs.marker != null and not theirs.marker.visible, "the enemy's marker starts hidden too")
	check(Pings.shown_to_local(ping) and not Pings.shown_to_local(theirs),
		"only our own squad's marker is drawn for us")
	me.team = 1
	check(Pings.shown_to_local(theirs) and not Pings.shown_to_local(ping),
		"the drawn marker follows the viewer's team, not the placer's")
	me.team = 0
	check(Pings.shown_to_local(ping) and not Pings.shown_to_local(theirs),
		"back on our own team, the enemy's callout is hidden again")
	# And the HUD announces only a teammate's callout: never the enemy's, never our own.
	var hud_gd: GDScript = load("res://ui/hud.gd")
	check(not hud_gd.announces_ping(1, 901, me), "an enemy callout is never announced")
	check(not hud_gd.announces_ping(0, me.slot, me), "the player's own callout is not echoed back")
	check(hud_gd.announces_ping(0, 902, me), "a teammate's callout is announced")
	# The HUD feed and the radar read the same rule as the world markers, so a player who is
	# down keeps the squad's callouts everywhere: death costs the body, not the comms.
	check(hud_gd.visible_pings(me).size() == 1, "a live player's HUD feed carries their callout")
	me.is_alive = false
	check(Pings.viewer_team(me) == 0, "a dead player still watches their squad's callouts")
	check(hud_gd.visible_pings(me).size() == 1, "a dead player's HUD feed keeps the callouts too")
	check(hud_gd.announces_ping(0, 902, me), "a dead player is told when a teammate calls")
	check(not hud_gd.announces_ping(1, 901, me), "and never about the other squad's callout")
	check(not hud_gd.announces_ping(0, me.slot, me), "a dead player's own call is not echoed back")
	check(not hud_gd.announces_ping(0, 902, null), "with no local pawn there is nobody to tell")
	me.is_alive = true
	check(hud_gd.visible_pings(me).size() == 1, "alive again, the feed draws it once more")
	check(not Pings.place(0, 900, "Vanta", Vector3(5, 0, 1), -1), "the same ground is not called twice")
	check(Pings.place(0, 900, "Vanta", Vector3(25, 0, 0), -1), "ground twenty metres away is news")
	Pings.clear()

	# A callout on a body names that body but stays on the spot it was called at: the squad is
	# sent to where the contact was reported, not chasing it across the map.
	Pings.place(0, 900, "Vanta", foe.global_position, foe.slot)
	var on_foe: Pings.Ping = Pings.visible_for(0)[0]
	var called_at: Vector3 = foe.global_position
	check(on_foe.is_enemy(), "an enemy callout names the enemy")
	check(on_foe.mat != null and on_foe.mat.no_depth_test, "the world marker ignores depth, so it reads through walls")
	check(on_foe.label != null and on_foe.label.no_depth_test and on_foe.label.text.contains("Vanta"), "the world marker names who placed it")
	# The marker wears the placing squad's colour whether it names an enemy or the ground.
	var team_col: Color = Game.team_color(0)
	check(on_foe.color.is_equal_approx(team_col), "an enemy callout is drawn in the squad's team colour")
	check(on_foe.mat != null and Color(on_foe.mat.albedo_color.r, on_foe.mat.albedo_color.g, on_foe.mat.albedo_color.b).is_equal_approx(team_col),
		"the world marker's material carries the same team colour")
	foe.global_position = Vector3(24, 0.2, 4)
	check(on_foe.position_of().distance_to(called_at) < 0.01, "an enemy callout stays on the spot it was called at")
	check(not Pings.place(0, 900, "Vanta", foe.global_position, foe.slot), "one enemy is not called twice")
	Pings.clear()

	# The marker outlives the order: the squad stops answering before the screen clears.
	Pings.place(0, 900, "Vanta", Vector3(5, 0, 0), -1)
	var old: Pings.Ping = Pings.visible_for(0)[0]
	old.placed_at -= Pings.ACTION_WINDOW + 0.5
	check(Pings.actionable(0) == null, "a callout past the answer window stops being an order")
	check(Pings.visible_for(0).size() == 1, "but its marker is still on screen")
	old.placed_at -= Pings.LIFE
	check(Pings.visible_for(0).is_empty(), "an expired callout is dropped")
	Pings.clear()

	# A bot calls a contact in, once.
	var director := Game.director_for(0)
	director.setup(0, [])
	director.team_alive = 4
	director.roles[me.slot] = SquadDirector.ROLE_ENTRY
	var brain := BotBrain.new(me, director)
	brain._maybe_ping(foe)
	check(Pings.visible_for(0).size() == 1, "a bot calls out an enemy it has seen")
	var called: Pings.Ping = Pings.visible_for(0)[0]
	check(called.enemy_slot == foe.slot and called.slot == me.slot, "the callout names the enemy and the bot")
	brain._maybe_ping(foe)
	check(Pings.visible_for(0).size() == 1, "a bot does not call the same enemy again")
	Pings.clear()

	# A dead player still calls out what the spectate camera is looking at: with no crosshair
	# of their own, the call comes off the camera riding a living teammate.
	# The foe has to be standing where the camera looks in the physics world, and a body moved
	# this frame is only there after the next one.
	foe.global_position = Vector3(20, 0.2, 0)
	var mate := _make_pawn("ranger")
	mate.slot = 902
	# Square on the line from the camera to the foe, so the call only reaches the foe if the
	# body the camera rides is left out of the ray.
	mate.global_position = Vector3(10, 0.2, 0)
	Game.pawns.append(mate)
	await get_tree().physics_frame
	var spectate_cam := Camera3D.new()
	host.add_child(spectate_cam)
	spectate_cam.global_position = Vector3(0, 2.0, 0)
	spectate_cam.look_at(foe.get_chest_position(), Vector3.UP)
	Game.spectator = spectate_cam
	Game.spectate_target = mate
	me.is_alive = false
	# A downed viewer's markers are projected through the camera they are watching through,
	# not through the camera still sitting on the body they left behind.
	check(hud_gd.viewer_camera(me) == spectate_cam,
		"a dead player's callouts project through the spectate camera")
	var dead_aim := Pings.aim_point(me)
	check(not dead_aim.is_empty() and int(dead_aim["enemy_slot"]) == foe.slot,
		"the body the camera rides does not stop the call")
	var dead_pos: Vector3 = dead_aim.get("pos", Vector3.ZERO)
	check(dead_pos.distance_to(foe.get_chest_position()) < 0.5,
		"the call hangs on the body the camera is looking at")
	Game.spectate_target = null
	Game.spectator = null
	check(Pings.aim_point(me).is_empty(), "with nothing to spectate there is no call to make")
	check(hud_gd.viewer_camera(me) == null, "and no camera to project callouts through")
	# The authority takes a dead player's call from any living teammate — the camera rides one
	# of them — and still refuses a point out of that reach.
	mate.global_position = Vector3(100, 0.2, 0)
	check(Game.ping_in_reach(me, Vector3(150, 1.4, 0)), "a dead player's reach comes from a living teammate")
	check(not Game.ping_in_reach(me, Vector3(240, 1.4, 0)), "and a point out of that reach is refused")
	Game.resolve_remote_ping(1, me.slot, Vector3(240, 1.4, 0), -1)
	check(Pings.visible_for(0).is_empty(), "a dead player cannot call the far side of the map")
	Game.resolve_remote_ping(1, me.slot, Vector3(150, 1.4, 0), -1)
	check(Pings.visible_for(0).size() == 1, "a dead player's call inside that reach is taken")
	Pings.clear()
	Game.pawns.erase(mate)
	check(not Game.ping_in_reach(me, Vector3(150, 1.4, 0)), "a squad with nobody standing has no view to call from")
	mate.queue_free()
	me.is_alive = true

	# The nudge: only a bot with the attention to spare answers, and from a standoff.
	director.note_ping(Vector3(30, 0, 0), -1, 902)
	check(director.has_ping(), "a callout reaches the squad's blackboard")
	check(director.ping_from(902) and not director.ping_from(903), "the blackboard knows who is calling")
	brain.state = BotBrain.State.ADVANCE
	brain.target = null
	brain._tick = 120.0
	# A squad that is resetting after a loss holds instead of answering, so this one is
	# staged and formed up before the callout is put in front of it.
	director.plan = SquadDirector.PLAN_STAGE
	check(brain.answers_ping(), "an unengaged bot in good shape answers a callout")
	var goal := brain._goal_point()
	var standoff := goal.distance_to(director.ping_point)
	check(standoff > 4.0 and standoff < BotBrain.PING_ANSWER_RANGE, "it answers from a standoff, not the marker (%.1f m)" % standoff)
	me.health.hp = me.health.max_hp * 0.3
	check(not brain.answers_ping(), "a wounded bot does not drop its own business for a callout")
	me.health.hp = me.health.max_hp
	director.roles[me.slot] = SquadDirector.ROLE_SUPPORT
	check(not brain.answers_ping(), "the support stays on the rear line")
	director.roles[me.slot] = SquadDirector.ROLE_ENTRY
	brain.state = BotBrain.State.ENGAGE
	check(not brain.answers_ping(), "a bot in a fight answers nothing")
	brain.state = BotBrain.State.ADVANCE
	me.global_position = Vector3(300, 0.2, 0)
	check(not brain.answers_ping(), "a callout out of reach is left to someone closer")
	me.global_position = Vector3(0, 0.2, 0)
	director.forget_ping()
	check(not director.has_ping(), "the blackboard clears with the round")

	# The HUD pins an off-screen callout inside the frame, pointing at it.
	var hud_script: GDScript = load("res://ui/hud.gd")
	var edge: Vector2 = hud_script.ping_screen_pos(Vector2(1900, 300), Vector2(1280, 720), false)
	check(edge.x <= 1280 - 45 and edge.y >= 45 and edge.y <= 720 - 45, "an off-screen callout is pinned inside the frame (%s)" % str(edge))
	var behind: Vector2 = hud_script.ping_screen_pos(Vector2(-900, 360), Vector2(1280, 720), true)
	check(behind.x >= 1280 - 60 and absf(behind.y - 360) < 40, "a callout behind the player points the other way (%s)" % str(behind))

	Pings.clear()
	Game.attach_world(previous_world, previous_pawns_root, previous_effects, previous_map)
	Game.pawns = previous_pawns
	Game.phase = previous_phase
	Game.mode = previous_mode
	Game.local_pawn = previous_local
	host.queue_free()
	floor_node.queue_free()
