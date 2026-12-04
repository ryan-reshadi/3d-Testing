extends Node
## Headless proof of the round loop in a real bot match on Foundry.
##
##   godot --headless --path . --fixed-fps 60 res://tests/match_run.tscn
##
## It does not unit-test the rules; it runs them. A full 4v4 bot match plays out on
## the shipping clock, and the harness watches the real phase machine:
##   - best-of-7 resolving to a recorded winner at four round wins
##   - the 3 s deploy freeze blocking move and fire, then releasing both
##   - an ability's cooldown blocking the next cast until its timer runs out
##   - death being terminal for the round (spectate, same pawn, no respawn)
##   - a mid-round joiner getting no pawn until the next round
##   - a disconnect handing the living pawn to a bot with HP and position intact
## Then a short-clock match proves the timeout order: alive count, combined HP, draw.
##
## `--fixed-fps 60` runs the loop as fast as the machine allows, so the 2:30 clock
## costs no wall time. Exits 1 on any failed check.

const MATCH_BUDGET := 900.0

var checks: int = 0
var failures: Array[String] = []

var host: Node3D
var map: Foundry
var pawns_root: Node3D
var effects: Node3D

var _reasons: Array[String] = []


class ProbeIntent extends IntentSource:
	func update(_delta: float) -> void:
		pass


func _ready() -> void:
	await get_tree().process_frame
	Settings.allow_capture = false
	print("=== NULL SECTOR match run ===")
	_build_world()
	await _match_to_four()
	await _timeout_order()
	_report()


func _build_world() -> void:
	host = Node3D.new()
	host.name = "MatchWorld"
	add_child(host)
	map = Foundry.new()
	map.name = "Foundry"
	host.add_child(map)
	map.build()
	pawns_root = Node3D.new()
	pawns_root.name = "Pawns"
	host.add_child(pawns_root)
	effects = Node3D.new()
	effects.name = "Effects"
	host.add_child(effects)
	Game.attach_world(host, pawns_root, effects, map)


func _report() -> void:
	print("--- %d checks, %d failures ---" % [checks, failures.size()])
	print("  rounds: %s" % str(_reasons))
	for f in failures:
		print("FAILED: ", f)
	if failures.is_empty():
		print("MATCH_RUN_OK")
	get_tree().quit(1 if not failures.is_empty() else 0)


func check(cond: bool, msg: String) -> void:
	checks += 1
	if cond:
		print("  ok   %s" % msg)
	else:
		failures.append(msg)
		print("  FAIL %s" % msg)


func approx(got: float, want: float, tol: float, msg: String) -> void:
	check(absf(got - want) <= tol, "%s (got %.3f, want %.3f +/-%.3f)" % [msg, got, want, tol])


# --- the full match ---------------------------------------------------------

func _match_to_four() -> void:
	print("[match] best-of-7, bots only")
	var mode: GameModeDef = Db.mode("elimination")
	check(mode.round_time == 150.0, "the round clock is 2:30 (%.1f s)" % mode.round_time)
	check(mode.freeze_time == 3.0, "the deploy freeze is 3 s (%.1f s)" % mode.freeze_time)
	check(mode.rounds_to_win == 4 and mode.max_rounds == 7, "best-of-7, first to four")

	Game.local_loadout = Db.default_loadout("sentinel")
	Game.local_loadout.attachments.clear()
	Game.start_offline("Probe")
	check(Game.roster.size() == 8, "eight slots are filled for 4v4")
	Game.request_deploy(Game.local_loadout)

	await _round_one_probe()
	await _round_two_probe()
	await _play_to_match_end()

	print("[match] result: %s wins %s after %d rounds" % [
		Game.team_name(Game.match_winner) if Game.match_winner >= 0 else "nobody",
		str(Game.scores), Game.round_index])
	check(Game.phase == Game.Phase.MATCH_END, "the match reaches MATCH_END (phase=%s)" % Game.phase_name())
	check(Game.match_winner >= 0, "the match records a winner (%d)" % Game.match_winner)
	if Game.match_winner >= 0:
		check(int(Game.scores[Game.match_winner]) == 4, "the winner has exactly four rounds (scores=%s)" % str(Game.scores))
	check(Game.round_index >= 4 and Game.round_index <= 7, "a best-of-7 finishes inside seven rounds (%d)" % Game.round_index)


## Round one: freeze gate, ability cooldowns, death and spectating, late join.
func _round_one_probe() -> void:
	print("[round 1] freeze, abilities, death, late join")
	var probe := Game.local_pawn
	check(probe != null, "the local player spawns for round one")
	if probe == null:
		return

	# Bots stand down while the probes run, so the round cannot end underneath them.
	var saved_bots := _stub_bots()

	var stub := ProbeIntent.new()
	stub.move_dir = Vector2(0, -1)
	# Both the held trigger and the press edge: the sniper is semi-automatic, so it
	# only fires on the edge and a held-only probe would never fire after the freeze.
	stub.wish_fire = true
	stub.wish_fire_pressed = true
	probe.intent = stub

	# Three slots: the two class abilities and the med kit every loadout carries.
	check(probe.abilities.cooldowns == [0.0, 0.0, 0.0], "abilities start the round with no cooldown (%s)" % str(probe.abilities.cooldowns))

	# --- deploy freeze -------------------------------------------------------
	var ammo0: int = probe.weapon.ammo
	var start := probe.global_position
	var drift := 0.0
	var ammo_min := ammo0
	var frozen_for := 0.0
	var frames := 0
	while frames < 600:
		await get_tree().physics_frame
		frames += 1
		if not Game.is_frozen():
			break
		frozen_for += get_physics_process_delta_time()
		drift = maxf(drift, Vector2(probe.global_position.x - start.x, probe.global_position.z - start.z).length())
		ammo_min = mini(ammo_min, probe.weapon.ammo)
	check(Game.phase == Game.Phase.LIVE, "the freeze hands over to LIVE")
	approx(frozen_for, 3.0, 0.35, "the deploy freeze lasts 3 s")
	check(drift < 0.06, "the deploy freeze blocks movement (drift %.3f m)" % drift)
	check(ammo_min == ammo0, "the deploy freeze blocks fire (ammo %d -> %d)" % [ammo0, ammo_min])
	check(Game.phase_time > 149.0, "LIVE opens with the full 2:30 clock (%.1f s)" % Game.phase_time)

	# --- the same input now works -------------------------------------------
	var live_from := probe.global_position
	for i in 30:
		await get_tree().physics_frame
	check(probe.global_position.distance_to(live_from) > 0.8, "the same input moves the pawn once LIVE begins (%.2f m)" % probe.global_position.distance_to(live_from))
	check(probe.weapon.ammo < ammo0, "the same input fires once LIVE begins (ammo %d)" % probe.weapon.ammo)
	stub.wish_fire = false
	stub.wish_fire_pressed = false
	stub.move_dir = Vector2.ZERO
	for i in 4:
		await get_tree().physics_frame

	# --- ability cooldowns ---------------------------------------------------
	# The probe's own input path casts, so this exercises the same route a player uses; the
	# timer is run forward by hand because twenty seconds of it would stall the match probe.
	var ab := probe.abilities
	var gadget: GadgetDef = ab.slot(0)
	check(gadget != null, "the probe carries an ability in its first slot")
	if gadget != null:
		check(ab.ready(0) and ab.ready(1), "both ability slots open ready (%s)" % str(ab.cooldowns))
		stub.wish_ability = 0
		for i in 3:
			await get_tree().physics_frame
		approx(ab.cooldown_left(0), gadget.cooldown, 0.25, "a cast starts the slot's own cooldown")
		check(not ab.ready(0), "the slot is not ready while its cooldown runs")
		check(not ab.use(0), "a second cast is refused during the cooldown")
		check(ab.ready(1), "the other slot is unaffected by the first slot's cooldown")
		ab.tick(gadget.cooldown + 0.01)
		check(ab.ready(0), "the ability comes back when the cooldown runs out")
		check(ab.use(0), "the ability casts again once it is ready")

	# --- one life: death is terminal for the round ---------------------------
	var slot := probe.slot
	var instance := probe.get_instance_id()
	var deaths_before := probe.deaths
	probe.take_damage(9999.0, null, false)
	await get_tree().process_frame
	check(not probe.is_alive, "lethal damage kills the pawn")
	check(probe.deaths == deaths_before + 1, "the death is counted once")
	check(Game.spectator != null and Game.spectator.current, "a dead player spectates their squad")
	check(not probe.camera.current, "the dead player's first-person camera is off")
	var stayed_dead := true
	for i in 150:
		await get_tree().physics_frame
		if probe.is_alive:
			stayed_dead = false
	check(stayed_dead, "the dead pawn never respawns during the round")
	var still_there := Game.pawn_by_slot(slot)
	check(still_there != null and still_there.get_instance_id() == instance, "the dead pawn stays in the round as the same instance")

	# --- late join: no pawn until the next round -----------------------------
	_restore_intents(saved_bots)
	check(Game.phase == Game.Phase.LIVE, "round one is still live for the join probe")
	Game.register_remote_player(42, Db.default_loadout("warden").to_dict(), "Latecomer")
	check(_pawn_of_peer(42) == null, "a mid-round joiner gets no pawn during the round")
	var kept_waiting := true
	for i in 90:
		await get_tree().physics_frame
		if _pawn_of_peer(42) != null:
			kept_waiting = false
			break
	check(kept_waiting, "the joiner keeps spectating to the end of the round")


## Round two: the joiner spawns, then a disconnect hands the pawn to a bot.
func _round_two_probe() -> void:
	print("[round 2] joiner spawns, disconnect hands over")
	var got_loadout := await _wait_phase(Game.Phase.LOADOUT, 200.0)
	check(got_loadout, "round one resolves into the loadout phase")
	_reasons.append(Game.last_round_reason)
	check(Game.last_round_winner >= -1, "round one records a winner field (%d)" % Game.last_round_winner)

	Game.request_deploy(Game.local_loadout)
	check(Game.phase == Game.Phase.FREEZE, "round two opens with the deploy freeze")

	var joiner := _pawn_of_peer(42)
	check(joiner != null, "the mid-round joiner spawns at the next round")
	if joiner != null:
		joiner.global_position += Vector3(2.0, 0.0, 1.0)
		joiner.take_damage(10.0, null, false)
		var hp := joiner.health.total()
		var pos := joiner.global_position
		var jslot := joiner.slot
		Game.on_peer_left(42)
		check(joiner.is_bot, "the disconnected slot becomes a bot")
		check(joiner.intent is BotIntent, "the pawn keeps running under bot intent")
		check(Game.pawn_by_slot(jslot) == joiner, "the disconnect keeps the same pawn instance")
		approx(joiner.health.total(), hp, 0.001, "the disconnect preserves HP")
		check(joiner.global_position.distance_to(pos) < 0.001, "the disconnect preserves position (%.4f m off)" % joiner.global_position.distance_to(pos))


func _play_to_match_end() -> void:
	var spent := 0.0
	var prev := [int(Game.scores[0]), int(Game.scores[1])]
	var last_round := Game.round_index
	while Game.phase != Game.Phase.MATCH_END and spent < MATCH_BUDGET:
		await get_tree().physics_frame
		spent += get_physics_process_delta_time()
		if Game.phase == Game.Phase.LOADOUT:
			Game.request_deploy(Game.local_loadout)
		if Game.round_index != last_round and Game.phase != Game.Phase.MATCH_END:
			last_round = Game.round_index
		var now := [int(Game.scores[0]), int(Game.scores[1])]
		if now != prev:
			var d0: int = now[0] - prev[0]
			var d1: int = now[1] - prev[1]
			check(d0 + d1 == 1 and mini(d0, d1) == 0, "a round awards exactly one point (%s -> %s)" % [str(prev), str(now)])
			prev = now
	check(Game.phase == Game.Phase.MATCH_END, "the match ends without hitting the harness budget (%.0f s of play)" % spent)


# --- timeout resolution order ------------------------------------------------

func _timeout_order() -> void:
	print("[timeout] alive count, then combined HP, then draw")
	Game.leave_to_menu("")
	var mode: GameModeDef = Db.mode("elimination")
	var saved: Array = [mode.round_time, mode.freeze_time, mode.round_end_time]
	mode.round_time = 1.2
	mode.freeze_time = 0.25
	mode.round_end_time = 0.25
	Game.local_loadout = Db.default_loadout("sentinel")
	Game.start_offline("Timeout")
	await _timeout_alive()
	await _timeout_hp()
	await _timeout_draw()
	mode.round_time = float(saved[0])
	mode.freeze_time = float(saved[1])
	mode.round_end_time = float(saved[2])
	Game.leave_to_menu("")


func _timeout_alive() -> void:
	Game.request_deploy(Game.local_loadout)
	_stub_all_pawns()
	var scores_before := [int(Game.scores[0]), int(Game.scores[1])]
	var victim: Pawn = Game.pawns_of(1)[0]
	victim.take_damage(9999.0, null, false)
	check(Game.alive_count(0) == 4 and Game.alive_count(1) == 3, "timeout case A: 4 alive against 3")
	await _wait_round_settled()
	check(Game.last_round_winner == 0, "the team with more players alive takes the timeout (winner=%d)" % Game.last_round_winner)
	check("more players alive" in Game.last_round_reason, "the reason names the alive count (%s)" % Game.last_round_reason)
	check(int(Game.scores[0]) == scores_before[0] + 1, "the alive-count win scores once (%s)" % str(Game.scores))
	_reasons.append(Game.last_round_reason)
	await _wait_phase(Game.Phase.LOADOUT, 8.0)


func _timeout_hp() -> void:
	Game.request_deploy(Game.local_loadout)
	_stub_all_pawns()
	var scores_before := [int(Game.scores[0]), int(Game.scores[1])]
	# Damage the side that starts with more armour until it is strictly behind on combined HP,
	# so the win can only come from the HP tiebreak. The chunk is read off the pools and the
	# live gap: a flat twenty was enough cover for the armour gap on 100-point classes and
	# stopped being enough once every pool doubled.
	var behind: Array = Game.pawns_of(1)
	var lead: float = Game.team_hp(1) - Game.team_hp(0)
	var chunk: float = maxf(1.0, lead / float(maxi(1, behind.size())) + 1.0)
	for p in behind:
		p.take_damage(chunk, null, false)
	check(Game.alive_count(0) == 4 and Game.alive_count(1) == 4, "timeout case B: four alive each")
	check(Game.team_hp(0) > Game.team_hp(1), "team 0 leads on combined HP (%.0f vs %.0f)" % [Game.team_hp(0), Game.team_hp(1)])
	await _wait_round_settled()
	check(Game.last_round_winner == 0, "combined HP breaks an even timeout (winner=%d)" % Game.last_round_winner)
	check("health tiebreak" in Game.last_round_reason, "the reason names the HP tiebreak (%s)" % Game.last_round_reason)
	check(int(Game.scores[0]) == scores_before[0] + 1, "the HP win scores once (%s)" % str(Game.scores))
	_reasons.append(Game.last_round_reason)
	await _wait_phase(Game.Phase.LOADOUT, 8.0)


func _timeout_draw() -> void:
	Game.request_deploy(Game.local_loadout)
	_stub_all_pawns()
	var scores_before := [int(Game.scores[0]), int(Game.scores[1])]
	var rounds_before := Game.round_index
	for p in Game.all_pawns():
		p.health.bonus = 0.0
		p.health.hp = 100.0
	approx(Game.team_hp(0), Game.team_hp(1), 0.01, "timeout case C: combined HP is level")
	await _wait_round_settled()
	check(Game.last_round_winner == -1, "a level timeout resolves as a draw (winner=%d)" % Game.last_round_winner)
	check("draw" in Game.last_round_reason, "the reason names the draw (%s)" % Game.last_round_reason)
	check(Game.scores == scores_before, "a drawn round awards no point (%s)" % str(Game.scores))
	check(Game.round_index == rounds_before, "the drawn round does not advance the round count")
	_reasons.append(Game.last_round_reason)
	await _wait_phase(Game.Phase.LOADOUT, 8.0)
	Game.request_deploy(Game.local_loadout)
	check(Game.round_index == rounds_before + 1, "the drawn round is replayed as the next round (%d -> %d)" % [rounds_before, Game.round_index])
	check(Game.scores == scores_before, "the replay starts level on rounds (%s)" % str(Game.scores))
	check(Game.phase == Game.Phase.FREEZE, "the replayed round opens with a freeze")


# --- helpers ----------------------------------------------------------------

func _stub_bots() -> Dictionary:
	var saved := {}
	for p in Game.all_pawns():
		if p.is_local:
			continue
		saved[p] = p.intent
		p.intent = ProbeIntent.new()
	return saved


func _stub_all_pawns() -> void:
	for p in Game.all_pawns():
		p.intent = ProbeIntent.new()


func _restore_intents(saved: Dictionary) -> void:
	for p in saved.keys():
		if is_instance_valid(p):
			p.intent = saved[p]


func _pawn_of_peer(peer: int) -> Pawn:
	for p in Game.all_pawns():
		if p.peer_id == peer:
			return p
	return null


func _wait_round_settled() -> void:
	var spent := 0.0
	while spent < 12.0:
		await get_tree().physics_frame
		spent += get_physics_process_delta_time()
		if Game.phase == Game.Phase.ROUND_END or Game.phase == Game.Phase.LOADOUT:
			return


func _wait_phase(target: int, budget: float) -> bool:
	var spent := 0.0
	while spent < budget:
		await get_tree().physics_frame
		spent += get_physics_process_delta_time()
		if Game.phase == target:
			return true
	return false
