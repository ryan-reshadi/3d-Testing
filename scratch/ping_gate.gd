extends Node3D
## Scratch harness: a real match, and the shipped gate and patient selection asked directly,
## one case at a time. Nothing here re-implements a rule; every answer is read from the live
## BotBrain the match is running.

## Both patients are put the same number of hit points down, whatever class they are.
const WOUND := 120.0

var checks := 0
var fails: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	seed(11)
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
	Game.start_offline("PingGate")
	Game.mode.round_time = 300.0
	Game.mode.freeze_time = 0.3
	Game.mode.round_end_time = 0.3
	Game.request_deploy(Db.default_loadout("vanguard"))
	await get_tree().physics_frame
	var waited := 0
	while Game.phase != Game.Phase.LIVE and waited < 900:
		await get_tree().physics_frame
		waited += 1
	for i in 30:
		await get_tree().physics_frame
	print("PING_GATE_PHASE %s" % Game.phase_name())

	var director := Game.director_for(1)
	var entry := _bot_with_role(1, SquadDirector.ROLE_ENTRY)
	var support := _bot_with_role(1, SquadDirector.ROLE_SUPPORT)
	var foe := _alive_enemy(1)
	if entry == null or foe == null:
		print("PING_GATE_FAIL no entry bot or no enemy to call")
		get_tree().quit(1)
		return
	var mate := _other(1, entry.slot)
	var brain := (entry.intent as BotIntent).brain
	# The enemy is real and alive; it is put behind the bot at 20 m so this is the case the
	# callout exists for — a teammate can see it, the bot cannot.
	var back := entry.global_transform.basis.z
	foe.global_position = entry.global_position + Vector3(back.x, 0.0, back.z).normalized() * 20.0
	for i in 3:
		await get_tree().physics_frame
	var call := director.ping_target() if director.has_ping() else foe.global_position
	Game.place_ping(1, mate.slot, mate.display_name, foe.global_position, foe.slot, true)
	for i in 2:
		await get_tree().physics_frame
	call = director.ping_target()
	for i in 3:
		await get_tree().physics_frame

	# The gate opens for an unengaged, healthy bot in reach — so the zeros below mean
	# something.
	print("PING_GATE baseline state=%s hp=%.2f plan=%s last_alive=%s fire=%s dist=%.1f has_ping=%s target=%s seen_ago=%.1f" % [
		brain.state_name(), entry.health.ratio(), director.plan_phase(), str(director.last_alive()),
		str(brain._under_fire()), entry.global_position.distance_to(call), str(director.has_ping()),
		brain.target.display_name if brain.target != null else "none", brain._tick - brain.last_seen_time,
	])
	_case("baseline unengaged healthy in reach", brain.answers_ping(), true)
	var goal := brain._goal_point()
	print("PING_GATE goal_from_marker=%.1f standoff_wanted=%.1f" % [goal.distance_to(call), BotBrain.PING_STANDOFF])
	check(goal.distance_to(call) > 4.0, "the answering goal is not the marker itself")

	# Each blocker on its own, then put the bot back.
	entry.health.hp = entry.health.max_hp * 0.3
	_case("at 30% health", brain.answers_ping(), false)
	entry.health.hp = entry.health.max_hp

	brain.target = foe
	brain.last_seen_time = brain._tick
	_case("with a contact of its own", brain.answers_ping(), false)
	brain.target = null
	brain.last_seen_time = -999.0

	var here := entry.global_position
	var away := entry.global_position - director.ping_target()
	away.y = 0.0
	entry.global_position = director.ping_target() + away.normalized() * 60.0
	for i in 2:
		await get_tree().physics_frame
	print("PING_GATE out_of_range dist=%.1f" % entry.global_position.distance_to(director.ping_target()))
	_case("60 m from the call", brain.answers_ping(), false)
	entry.global_position = here
	for i in 2:
		await get_tree().physics_frame

	if support != null:
		var support_brain := (support.intent as BotIntent).brain
		_case("support bot", support_brain.answers_ping(), false)
		print("PING_GATE support=%s role=%s" % [support.display_name, director.role_for(support.slot)])
	else:
		fails.append("no support bot in the roster")

	# --- the nudge: an unengaged bot that cannot see the called enemy moves and stops short.
	await _nudge(entry, foe)

	# --- heal patient preference: the support's own pick, with the call off then on.
	var healer := _healer(1)
	if healer == null:
		fails.append("no healing support to test the patient choice")
	else:
		await _heal_ab(healer, foe)

	# --- last alive: the squad's last body holds an angle instead of chasing a call.
	for raw in Game.pawns_of(1):
		var m := raw as Pawn
		if m != null and m != entry and m.is_alive:
			m.die(null, "staged")
	for i in 90:
		await get_tree().physics_frame
		if director.last_alive():
			break
	print("PING_GATE last_alive=%s alive=%d" % [str(director.last_alive()), Game.alive_count(1)])
	_case("as the last alive", brain.answers_ping(), false)

	print("PING_GATE_SUMMARY checks=%d fails=%d" % [checks, fails.size()])
	for f in fails:
		print("PING_GATE_FAIL %s" % f)
	print("PING_GATE_OK" if fails.is_empty() else "PING_GATE_NOT_OK")
	Game.leave_to_menu("")
	get_tree().quit(0 if fails.is_empty() else 1)


## The support's own `patient` field twice: with no call up the nearest wounded mate wins,
## with the farther mate calling it has to win instead. Both bodies stay equally wounded
## throughout, so only the call separates them.
## The support's own patient field, twice, with everything else held still: the control is a
## wounded mate 5 m away that the support picks on its own, the caller is a wounded mate at
## 7.5 m — inside the 1.8x the call buys — so only the call can flip the choice. The squad is
## put on the map's own lane ground so line of sight is open rather than a wall.
## An unengaged, healthy bot that cannot see the called enemy: it has to move toward the call
## and stop at the cautious standoff rather than walk onto the marker.
func _nudge(bot: Pawn, foe: Pawn) -> void:
	var brain := (bot.intent as BotIntent).brain
	var director := Game.director_for(bot.team)
	var space := bot.get_world_3d().direct_space_state
	var spots: Array = []
	for spot in Game.map.cover_spots():
		spots.append(spot["pos"] as Vector3)
	for pt in Game.map.lane_points():
		spots.append(pt as Vector3)
	# A bot only gets nudged at what it cannot see: standing where the enemy's chest ray is
	# blocked is the honest way to stage "a call for a fight across the lane".
	var best_pt := Vector3.ZERO
	var best_d := 999.0
	for raw_pt in spots:
		var pt: Vector3 = raw_pt
		var d := pt.distance_to(foe.global_position)
		if d < 17.0 or d > 26.0:
			continue
		var from: Vector3 = pt + Vector3.UP * 1.4
		var q := PhysicsRayQueryParameters3D.create(from, foe.get_chest_position(), Kit.WORLD_LAYER)
		if space.intersect_ray(q).is_empty():
			continue
		if d < best_d:
			best_d = d
			best_pt = pt
	var start := best_d
	if start < 900.0:
		bot.global_position = best_pt + Vector3.UP * 0.2
	if start < 0.0 or start > 900.0:
		fails.append("nudge test: no lane point 17-26 m from the enemy with sight blocked")
		return
	for i in 4:
		await get_tree().physics_frame
	Pings.clear()
	director.forget_ping()
	var mate: Pawn = null
	for raw in Game.pawns_of(bot.team):
		var m := raw as Pawn
		if m != null and m != bot and m.is_alive:
			mate = m
			break
	if mate == null:
		fails.append("nudge test: no teammate to place the call")
		return
	Game.place_ping(bot.team, mate.slot, mate.display_name, foe.global_position, foe.slot, true)
	var min_d := start
	var at_t := 0.0
	var answered := 0
	var samples := 0
	var states: Array = []
	var goal_min := 999.0
	var end_goal := 0.0
	var end_answers := true
	var end_d := start
	var t := 0.0
	while t < 10.0:
		for f in 18:
			await get_tree().physics_frame
		t += 0.3
		samples += 1
		var d := bot.global_position.distance_to(foe.global_position)
		var goal := brain._goal_point()
		var st := director.plan_phase()
		if not states.has(st):
			states.append(st)
		if brain.answers_ping():
			answered += 1
		if d < min_d:
			min_d = d
			at_t = t
		var goal_d := goal.distance_to(foe.global_position)
		if brain.answers_ping() and goal_d < goal_min:
			goal_min = goal_d
		end_goal = goal_d
		end_answers = brain.answers_ping()
		end_d = d
		if samples % 4 == 0:
			print("PING_NUDGE_TRACE t=%.1f d=%.1f goal_from_marker=%.1f answers=%s state=%s" % [
				t, d, goal.distance_to(foe.global_position), str(brain.answers_ping()), st,
			])
	print("PING_NUDGE bot=%s start=%.1f min=%.1f at_t=%.1f end=%.1f goal_min=%.1f end_goal=%.1f end_answers=%s answered=%d/%d states=%s" % [
		bot.display_name, start, min_d, at_t, end_d, goal_min, end_goal, str(end_answers),
		answered, samples, str(states),
	])
	_case("unengaged healthy bot shifts toward the call", min_d <= start - 5.0, true)
	_case("its answering goal keeps the standoff off the marker", goal_min >= BotBrain.PING_STANDOFF - 0.5, true)
	_case("and it never walks onto the marker", min_d >= BotBrain.PING_STANDOFF - 2.0, true)
	_case("then goes back to its own plan", not end_answers or end_goal > BotBrain.PING_STANDOFF + 4.0, true)


func _heal_ab(healer: Pawn, foe: Pawn) -> void:
	var brain := (healer.intent as BotIntent).brain
	var director := Game.director_for(healer.team)
	var mates: Array = []
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m != healer and m.is_alive:
			mates.append(m)
	if mates.size() < 2:
		fails.append("heal test: fewer than two mates alive (%d)" % mates.size())
		return
	var saved := {}
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m.is_alive:
			saved[m.slot] = m.health.hp
	var lanes: Array = Game.map.lane_points()
	var control: Pawn = mates[0]
	var caller: Pawn = mates[1]
	var found := false
	var d_control := 0.0
	var d_caller := 0.0
	for i in mini(lanes.size(), 10):
		var at: Vector3 = lanes[i]
		for k in range(1, mini(lanes.size(), 10)):
			var to: Vector3 = lanes[k]
			var axis: Vector3 = to - at
			axis.y = 0.0
			if axis.length() < 3.0:
				continue
			axis = axis.normalized()
			healer.global_position = at + Vector3.UP * 0.2
			control.global_position = at + axis * 5.0 + Vector3.UP * 0.2
			caller.global_position = at + axis * 7.5 + Vector3.UP * 0.2
			# 1. The caller has to be a patient on its own here, or the pair proves nothing.
			control.health.hp = control.health.max_hp
			caller.health.hp = caller.health.max_hp - WOUND
			Pings.clear()
			director.forget_ping()
			for f in 4:
				await get_tree().physics_frame
			if brain.patient != caller:
				continue
			# 2. With the nearer body wounded too, proximity wins on its own.
			control.health.hp = control.health.max_hp - WOUND
			for f in 3:
				await get_tree().physics_frame
			if brain.patient != control:
				continue
			# 3. The call, and only the call, has to move the choice to the farther body.
			d_control = healer.global_position.distance_to(control.global_position)
			d_caller = healer.global_position.distance_to(caller.global_position)
			Game.place_ping(healer.team, caller.slot, caller.display_name, foe.global_position, foe.slot, true)
			for f in 4:
				await get_tree().physics_frame
			found = true
			break
		if found:
			break
	var with_call: Pawn = brain.patient
	var sc_caller: float = (caller.health.max_hp - caller.health.hp) / maxf(4.0, d_caller) * (BotBrain.HEAL_PING_BONUS if director.ping_from(caller.slot) else 1.0)
	var sc_control: float = (control.health.max_hp - control.health.hp) / maxf(4.0, d_control) * (BotBrain.HEAL_PING_BONUS if director.ping_from(control.slot) else 1.0)
	print("PING_HEAL_STATE has_ping=%s ping_by=%d caller=%d control=%d bonus=%.1f pings=%d scores caller=%.1f control=%.1f" % [
		str(director.has_ping()), director.ping_by, caller.slot, control.slot,
		BotBrain.HEAL_PING_BONUS, Pings.items.size(), sc_caller, sc_control,
	])
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m.is_alive and saved.has(m.slot):
			m.health.hp = float(saved[m.slot])
	if not found:
		fails.append("heal test: no open ground where both mates are patients")
		return
	print("PING_HEAL support=%s untouched_pick=%s(%.1fm) caller=%s(%.1fm) with_call=%s" % [
		healer.display_name, control.display_name, d_control, caller.display_name, d_caller,
		with_call.display_name if with_call != null else "none",
	])
	_case("the call wins the patient choice", with_call == caller, true)


## The same absolute wound for both bodies. The patient score divides absolute missing health
## by distance, so equal *percentages* of different class health pools are not equal patients.
func _wound(caller: Pawn, control: Pawn) -> void:
	caller.health.hp = caller.health.max_hp - WOUND
	control.health.hp = control.health.max_hp - WOUND


func _case(name: String, got: bool, want: bool) -> void:
	checks += 1
	if got != want:
		fails.append("%s: answered=%s wanted=%s" % [name, str(got), str(want)])
	print("PING_CASE %-32s answered=%s wanted=%s %s" % [name, str(got), str(want), "OK" if got == want else "WRONG"])


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		fails.append(msg)


func _bot_with_role(team: int, role: String) -> Pawn:
	for raw in Game.pawns_of(team):
		var p := raw as Pawn
		if p != null and p.is_bot and p.is_alive and Game.director_for(team).role_for(p.slot) == role:
			return p
	return null


func _healer(team: int) -> Pawn:
	for raw in Game.pawns_of(team):
		var p := raw as Pawn
		if p != null and p.is_bot and p.is_alive and p.stats != null and p.stats.heal > 0.0:
			return p
	return null


func _other(team: int, slot: int) -> Pawn:
	for raw in Game.pawns_of(team):
		var p := raw as Pawn
		if p != null and p.is_alive and p.slot != slot:
			return p
	return null


func _alive_enemy(team: int) -> Pawn:
	for raw in Game.enemies_of(team):
		var p := raw as Pawn
		if p != null and p.is_alive:
			return p
	return null
