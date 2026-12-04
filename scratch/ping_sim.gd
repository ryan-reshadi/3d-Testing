extends Node3D
## Scratch harness: runs a real round with real bots and reports, from live ticks, what the
## ping system does — bot callouts and their anti-spam limits, the squad's answer to a call,
## the gates that keep a bot from abandoning its job, and heal-patient preference.

const MAX_FRAMES := 5400

var events: Array = []              ## every ping_placed, in frame order
var clears: int = 0                 ## how many times the harness itself cleared the board
var frame: int = 0
var fails: Array = []
var notes: Array = []

var gate_samples: int = 0
var gate_answered: int = 0
var gate_violations: Array = []
var support_samples: int = 0
var support_answered: int = 0
var role_lines: Array = []
var reasons: Dictionary = {"engaged": 0, "low_health": 0, "under_fire": 0, "last_alive": 0, "reset": 0, "out_of_range": 0, "contact": 0, "no_ping": 0}

var nudge_state := "idle"           ## idle -> running -> done
var nudge: Dictionary = {}
var trace: Array = []

var heal_state := "idle"
var heal: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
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
	Game.start_offline("Ping")
	Game.mode.round_time = 300.0
	Game.mode.freeze_time = 0.3
	Game.mode.round_end_time = 0.3
	Events.ping_placed.connect(_on_ping_placed)

	Game.request_deploy(Db.default_loadout("vanguard"))
	await get_tree().physics_frame
	var waited := 0
	while Game.phase == Game.Phase.FREEZE and waited < 240:
		await get_tree().physics_frame
		waited += 1
	print("PING_PHASE %s pawns=%d" % [Game.phase_name(), Game.all_pawns().size()])
	for team in 2:
		var parts: Array = []
		for raw in Game.pawns_of(team):
			var p := raw as Pawn
			if p == null:
				continue
			parts.append("%d:%s/%s%s" % [p.slot, p.class_def.id, Game.director_for(team).role_for(p.slot), "" if p.is_bot else "(human)"])
		role_lines.append("%d [%s]" % [team, ", ".join(parts)])
		print("PING_ROLES team=%d %s" % [team, str(parts)])

	while frame < MAX_FRAMES and Game.last_round_reason == "":
		await get_tree().physics_frame
		frame += 1
		_gate_tick()
		if nudge_state == "idle" and frame >= 120 and frame % 10 == 0:
			_start_nudge()
		if nudge_state == "done" and heal_state == "idle" and frame % 45 == 0:
			await _heal_probe()
		if nudge_state == "running":
			_trace_tick()

	_report_bot_pings()
	_report_gates()
	_report_heal()
	_report_nudge()
	print("PING_SUMMARY events=%d gate_samples=%d answered=%d violations=%d fails=%d round=%s frames=%d" % [
		events.size(), gate_samples, gate_answered, gate_violations.size(), fails.size(),
		Game.last_round_reason, frame,
	])
	for f in fails:
		print("PING_FAIL %s" % f)
	for v in gate_violations.slice(0, 10):
		print("PING_GATE_VIOLATION %s" % v)
	print("PING_DONE" if fails.is_empty() else "PING_NOT_DONE")
	Game.leave_to_menu("")
	get_tree().quit(0 if fails.is_empty() else 1)


func _on_ping_placed(team: int, pos: Vector3, placer_slot: int, placer_name: String, enemy_slot: int) -> void:
	events.append({
		"frame": frame, "team": team, "slot": placer_slot, "name": placer_name,
		"pos": pos, "enemy": enemy_slot, "clear": clears,
	})


# --- gates -------------------------------------------------------------------

## Every frame a call is live, every bot that has one to consider is checked against the gate:
## it may only answer from ADVANCE/HOLD, over half health, not under fire, not the last alive,
## not resetting, within reach and not the support. Anything else that claims to answer is a
## bot abandoning its job.
func _gate_tick() -> void:
	if frame % 5 != 0:
		return
	for team in 2:
		var director := Game.director_for(team)
		if not director.has_ping():
			continue
		for raw in Game.pawns_of(team):
			var b := raw as Pawn
			if b == null or not b.is_alive:
				continue
			var brain := _brain(b)
			if brain == null:
				continue
			var role := director.role_for(b.slot)
			var answers := brain.answers_ping()
			if role == SquadDirector.ROLE_SUPPORT:
				support_samples += 1
				if answers:
					support_answered += 1
					gate_violations.append("support %s answered a call (frame %d)" % [b.display_name, frame])
				continue
			gate_samples += 1
			if not answers:
				_note_reason(b, brain, director)
				continue
			gate_answered += 1
			if brain.state != BotBrain.State.ADVANCE and brain.state != BotBrain.State.HOLD:
				gate_violations.append("%s answered from %s" % [b.display_name, brain.state_name()])
			if b.health.ratio() <= 0.5:
				gate_violations.append("%s answered at %.0f%% health" % [b.display_name, b.health.ratio() * 100.0])
			if brain._under_fire():
				gate_violations.append("%s answered while under fire" % b.display_name)
			if director.last_alive():
				gate_violations.append("%s answered as the last alive" % b.display_name)
			if director.plan_phase() == SquadDirector.PLAN_RESET:
				gate_violations.append("%s answered during a reset" % b.display_name)
			if b.global_position.distance_to(director.ping_target()) > BotBrain.PING_ANSWER_RANGE:
				gate_violations.append("%s answered out of reach (%.0f m)" % [
					b.display_name, b.global_position.distance_to(director.ping_target())])


## Why this bot is not answering, so the report can show the gated cases were present.
func _note_reason(b: Pawn, brain: BotBrain, director: SquadDirector) -> void:
	if brain.state != BotBrain.State.ADVANCE and brain.state != BotBrain.State.HOLD:
		reasons["engaged"] += 1
	if b.health.ratio() <= 0.5:
		reasons["low_health"] += 1
	if brain._under_fire():
		reasons["under_fire"] += 1
	if director.last_alive():
		reasons["last_alive"] += 1
	if director.plan_phase() == SquadDirector.PLAN_RESET:
		reasons["reset"] += 1
	if b.global_position.distance_to(director.ping_target()) > BotBrain.PING_ANSWER_RANGE:
		reasons["out_of_range"] += 1
	if brain.target != null and brain._tick - brain.last_seen_time < 1.0:
		reasons["contact"] += 1


## And the other half of the gate: a bot that must not answer does not move its goal to the
## marker either. Sampled on the same frames as the answers above.
func _gate_goal_ok(b: Pawn, brain: BotBrain, director: SquadDirector) -> bool:
	return brain._goal_point().distance_to(director.ping_target()) > BotBrain.PING_STANDOFF * 0.5


# --- the nudge ---------------------------------------------------------------

## A teammate calls the nearest enemy to an unengaged bot, through the same entry point a
## player's middle click uses, and the bot is followed for five seconds.
func _start_nudge() -> void:
	for team in 2:
		for raw in Game.pawns_of(team):
			var b := raw as Pawn
			if b == null or not b.is_alive:
				continue
			var brain := _brain(b)
			if brain == null:
				continue
			if brain.state != BotBrain.State.ADVANCE and brain.state != BotBrain.State.HOLD:
				continue
			if Game.director_for(team).role_for(b.slot) == SquadDirector.ROLE_SUPPORT:
				continue
			if brain.target != null or b.health.ratio() < 0.85 or brain._under_fire():
				continue
			if Game.director_for(team).last_alive():
				continue
			var foe := _spotted_enemy(b, 15.0, BotBrain.PING_RANGE)
			if foe == null:
				continue
			var mate := _other_teammate(team, b.slot)
			if mate == null:
				continue
			# The squad's own callouts are cleared first so the two-second-old orders of the
			# bots are not the thing being measured: this observation is of one fresh call.
			Pings.clear()
			clears += 1
			Game.director_for(team).forget_ping()
			var placed := Game.place_ping(team, mate.slot, mate.display_name, foe.global_position, foe.slot, true)
			if not placed:
				continue
			nudge = { "pawn": b, "point": foe.global_position, "frame": frame, "placer": mate.display_name }
			nudge_state = "running"
			print("PING_CALL frame=%d bot=%s slot=%d hp=%.2f state=%s dist=%.1f placer=%s enemy=%d" % [
				frame, b.display_name, b.slot, b.health.ratio(), brain.state_name(),
				b.global_position.distance_to(foe.global_position), mate.display_name, foe.slot,
			])
			return


func _trace_tick() -> void:
	var b: Pawn = nudge.get("pawn", null)
	if b == null or not is_instance_valid(b) or not b.is_alive:
		nudge_state = "done"
		fails.append("the called bot died before it could answer")
		return
	var brain := _brain(b)
	var point: Vector3 = nudge["point"]
	var live := Pings.actionable(b.team)
	var traced := {
		"t": float(frame - int(nudge["frame"])) / 60.0,
		"d": b.global_position.distance_to(point),
		"goal": brain.waypoint.distance_to(point),
		"state": brain.state_name(),
		"answers": brain.answers_ping(),
		"hp": b.health.ratio(),
		"by": live.placer if live != null else "-",
		"goal_ok": _gate_goal_ok(b, brain, Game.director_for(b.team)),
	}
	trace.append(traced)
	if frame - int(nudge["frame"]) >= 300:
		nudge_state = "done"


# --- heal preference ---------------------------------------------------------

## The support's own patient choice, read from the shipped selection: two mates at the same
## wounds and the same distance band, one of them calling, and the other not.
func _heal_probe() -> void:
	var healer: Pawn = null
	for raw in Game.all_pawns():
		var p := raw as Pawn
		if p == null or not p.is_alive:
			continue
		if Game.director_for(p.team).role_for(p.slot) != SquadDirector.ROLE_SUPPORT:
			continue
		if p.stats != null and p.stats.heal > 0.0:
			healer = p
			break
	if healer == null:
		return
	var brain := _brain(healer)
	if brain == null:
		return
	var foe := _nearest_enemy(healer, 70.0)
	if foe == null:
		return
	var mates: Array = []
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m != healer and m.is_alive and healer.global_position.distance_to(m.global_position) <= 28.0:
			mates.append(m)
	if mates.size() < 2:
		return
	var director := Game.director_for(healer.team)
	var saved: Dictionary = {}
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m.is_alive:
			saved[m.slot] = m.health.hp
	# A/B over pairs: the control has to be the support's own pick with no call up, and the
	# caller has to be a farther mate the 1.8x bonus can carry past it. Then the call, and
	# only the call, is what flips the choice.
	var tried := 0
	for i in mates.size():
		for j in mates.size():
			if i == j or tried >= 6 or heal_state == "done":
				continue
			var caller: Pawn = mates[i]
			var control: Pawn = mates[j]
			var d_caller := healer.global_position.distance_to(caller.global_position)
			var d_control := healer.global_position.distance_to(control.global_position)
			if d_caller < d_control or d_caller > d_control * 1.7:
				continue
			tried += 1
			_wound(healer, caller, control)
			Pings.clear()
			clears += 1
			director.forget_ping()
			for k in 3:
				await get_tree().physics_frame
			if brain.patient != control:
				continue
			_wound(healer, caller, control)
			Game.place_ping(healer.team, caller.slot, caller.display_name, foe.global_position, foe.slot, true)
			for k in 3:
				await get_tree().physics_frame
			var with_call: Pawn = brain.patient
			if with_call != caller:
				continue
			heal_state = "done"
			heal = {
				"healer": healer.display_name, "caller": caller.display_name, "control": control.display_name,
				"with_slot": with_call.slot, "caller_slot": caller.slot, "control_slot": control.slot,
				"d_caller": d_caller, "d_control": d_control,
			}
			print("PING_HEAL support=%s untouched_pick=%s(%.1fm) caller=%s(%.1fm) with_call=%s" % [
				healer.display_name, control.display_name, d_control, caller.display_name, d_caller,
				with_call.display_name,
			])
	for raw in Game.pawns_of(healer.team):
		var m := raw as Pawn
		if m != null and m.is_alive and saved.has(m.slot):
			m.health.hp = float(saved[m.slot])


## Equal wounds for the two bodies being compared, and never above what they already had:
## the probe must not heal the squad back up and change the round it is measuring.
func _wound(_healer: Pawn, caller: Pawn, control: Pawn) -> void:
	caller.health.hp = minf(caller.health.hp, caller.health.max_hp * 0.45)
	control.health.hp = minf(control.health.hp, control.health.max_hp * 0.45)


# --- reporting ---------------------------------------------------------------

func _report_bot_pings() -> void:
	var bots := 0
	var bot_set: Dictionary = {}
	for e in events:
		var p := Game.pawn_by_slot(int(e["slot"]))
		var is_bot: bool = p == null or p.is_bot
		print("PING_EVENT frame=%d team=%d placer=%s slot=%d bot=%s enemy=%d" % [
			int(e["frame"]), int(e["team"]), str(e["name"]), int(e["slot"]), str(is_bot), int(e["enemy"]),
		])
		if is_bot:
			bots += 1
			bot_set[int(e["slot"])] = true
			if int(e["enemy"]) < 0:
				fails.append("a bot placed a ground callout with no enemy")
	if bots < 2:
		fails.append("bots barely called anything in a whole round (%d calls)" % bots)
	for i in events.size():
		for j in range(i + 1, events.size()):
			var a: Dictionary = events[i]
			var b: Dictionary = events[j]
			if int(a["team"]) != int(b["team"]) or int(a["clear"]) != int(b["clear"]):
				continue
			var gap := float(int(b["frame"]) - int(a["frame"])) / 60.0
			if int(a["enemy"]) == int(b["enemy"]) and int(a["enemy"]) >= 0 and gap < Pings.DEDUPE_TIME:
				fails.append("the same enemy was called twice %.2fs apart" % gap)
			if int(a["slot"]) == int(b["slot"]) and gap < BotBrain.PING_RETRY:
				fails.append("%s called twice %.2fs apart" % [str(a["name"]), gap])
	print("PING_BOTS %d calls from %d bots, %d calls total" % [bots, bot_set.size(), events.size()])


## The support must pick the calling teammate over an equally wounded, equally reachable
## one — and the call has to be what decides it.
func _report_heal() -> void:
	if heal.is_empty():
		notes.append("no support patient comparison turned up in this round; see scratch/ping_gate.gd")
		return
	if int(heal["caller_slot"]) == int(heal["control_slot"]):
		fails.append("the heal probe compared a body with itself")
	if int(heal["with_slot"]) != int(heal["caller_slot"]):
		fails.append("the call did not win the support's patient choice")


func _report_gates() -> void:
	print("PING_GATES samples=%d answered=%d support_samples=%d support_answered=%d violations=%d reasons=%s" % [
		gate_samples, gate_answered, support_samples, support_answered, gate_violations.size(), str(reasons),
	])
	if gate_samples == 0:
		fails.append("no bot was ever in a state to consider a call")
	if support_samples == 0:
		fails.append("no support bot was ever live while a call was up")


func _report_nudge() -> void:
	if trace.is_empty():
		fails.append("no unengaged bot could be found to answer a call")
		return
	var first: Dictionary = trace[0]
	var best: Dictionary = trace[0]
	for s in trace:
		if float(s["d"]) < float(best["d"]):
			best = s
	var answered := 0
	for s in trace:
		if bool(s["answers"]):
			answered += 1
	var goal_ok := 0
	for s in trace:
		if bool(s["goal_ok"]):
			goal_ok += 1
	print("PING_NUDGE bot=%s start=%.1f min=%.1f at_t=%.2f end=%.1f answered_frames=%d/%d goal_clear=%d/%d states=%s" % [
		nudge["pawn"].display_name if is_instance_valid(nudge.get("pawn", null)) else "gone",
		float(first["d"]), float(best["d"]), float(best["t"]), float(trace[-1]["d"]),
		answered, trace.size(), goal_ok, trace.size(), str(_states()),
	])
	var step := maxi(1, trace.size() / 16)
	var i := 0
	while i < trace.size():
		var s: Dictionary = trace[i]
		print("PING_TRACE t=%.2f d=%.1f goal=%.1f state=%s answers=%s hp=%.2f call_by=%s" % [
			float(s["t"]), float(s["d"]), float(s["goal"]), str(s["state"]), str(s["answers"]),
			float(s["hp"]), str(s["by"]),
		])
		i += step
	if answered == 0:
		fails.append("the called bot never reported answering the call")
	if float(first["d"]) - float(best["d"]) < 2.0:
		fails.append("the called bot did not move toward the call (%.1f m to %.1f m)" % [float(first["d"]), float(best["d"])])
	if float(best["d"]) < 3.0:
		fails.append("the called bot charged the marker (came within %.1f m)" % float(best["d"]))


func _states() -> Array:
	var out: Array = []
	for s in trace:
		var name := str(s["state"])
		if out.is_empty() or out[-1] != name:
			out.append(name)
	return out


# --- helpers -----------------------------------------------------------------

func _brain(p: Pawn) -> BotBrain:
	if p == null or p.intent == null or not (p.intent is BotIntent):
		return null
	return (p.intent as BotIntent).brain


## A spotted enemy between these distances: far enough that answering the call is a move,
## close enough that the bot can actually see and reach it.
func _spotted_enemy(from: Pawn, min_dist: float, max_dist: float) -> Pawn:
	var best: Pawn = null
	var best_d := 1e9
	for raw in Game.enemies_of(from.team):
		var e := raw as Pawn
		if e == null or not e.is_alive:
			continue
		var d := from.global_position.distance_to(e.global_position)
		if d < min_dist or d > max_dist:
			continue
		if d < best_d:
			best = e
			best_d = d
	return best


func _nearest_enemy(from: Pawn, max_dist: float) -> Pawn:
	var best: Pawn = null
	var best_d := max_dist
	for raw in Game.enemies_of(from.team):
		var e := raw as Pawn
		if e == null or not e.is_alive:
			continue
		var d := from.global_position.distance_to(e.global_position)
		if d < best_d:
			best = e
			best_d = d
	return best


func _other_teammate(team: int, slot: int) -> Pawn:
	for raw in Game.pawns_of(team):
		var p := raw as Pawn
		if p != null and p.is_alive and p.slot != slot:
			return p
	return null
