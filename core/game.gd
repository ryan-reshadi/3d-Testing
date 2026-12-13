extends Node
## Match orchestration: roster, round state machine, spawning, damage resolution,
## spectating and the network glue. This is the only place that decides a round.

enum Phase { MENU, LOADOUT, FREEZE, LIVE, ROUND_END, MATCH_END }

const BOT_NAMES_A := ["Rook", "Kestrel", "Anvil", "Moth"]
const BOT_NAMES_B := ["Vulture", "Sable", "Cinder", "Drift"]
const TEAM_NAMES := ["AZURE", "EMBER"]
const TEAM_COLORS := [Color(0.28, 0.62, 1.0), Color(1.0, 0.42, 0.28)]
const HEAL_COLOR := Color(0.35, 1.0, 0.7)
## Colour of the beam a deflection sends back along the line the round came in on.
const DEFLECT_BEAM := Color(0.9, 0.55, 1.0)
## Healing a Support can honestly reach, in hit points per second: the med beam's primary
## (22), two chained allies (10 each) and the Support itself (8), plus the med kit's 50 every
## 20 s. A client's heal requests share this one bucket, so no script out-heals the design.
const HEAL_BUDGET_RATE := 55.0
## The most a single heal request may carry: one Quick Med, which lands 50 at once.
const HEAL_BUDGET_BURST := 60.0
## A client's shots share a fire budget, because the magazine lives on the firing peer. The
## allowance is one full magazine, refilled at the weapon's own cycle rate. A trigger pull is
## one cycle however many pellets it sends, so the allowance is counted in pellets. The slack
## covers a fire rate the caster raised with its own state (Deadeye), which the server does not
## simulate, so an honest client is never refused.
const SHOT_BUDGET_SLACK := 1.2

var world: Node3D = null
var pawns_root: Node3D = null
var effects_root: Node3D = null
var map: Arena = null
## Which arena the match runs on. Clients receive it in the match state and rebuild the
## world before the deploy payload arrives.
var map_id: String = "foundry"

var mode: GameModeDef = null
var roster: Array = []
var pawns: Array = []
var directors: Dictionary = {}
var local_pawn: Pawn = null
var local_loadout: Loadout = null
var local_player_name: String = "Operator"

var phase: int = Phase.MENU
var phase_time: float = 0.0
var round_index: int = 0
var scores: Array = [0, 0]
var last_round_winner: int = -1
var last_round_reason: String = ""
var match_winner: int = -1
## One entry per finished round: which team took it (-1 for a draw) and why. The match
## report's round strip reads it, and the host sends it so a client tells the same story.
var round_history: Array = []
## Per-slot totals for the whole match. A round rebuilds every pawn, so a pawn's own
## kills, deaths and damage only describe the round in progress; each round is banked here
## when its pawns are freed, and the tab scoreboard shows banked plus live.
var match_stats: Dictionary = {}
## Per-slot totals received from the host. A guest resolves no damage itself, so its own
## totals only describe the band its shots landed through; these take over `slot_stats`
## while online, which is what the report and the scoreboard read.
var _synced_stats: Dictionary = {}

var ui_blocks_gameplay: bool = true
var debug_enabled: bool = false
var spectator: Camera3D = null
var spectate_target: Pawn = null

var _state_timer: float = 0.0
var _pawn_timer: float = 0.0
var _director_timer: float = 0.0
var _feed_log: Array = []
## Per-slot healing credit for requests that arrived from a client. Reset every round.
var _heal_credit: Dictionary = {}
## Per-slot fire budget for shots that arrived from a client. Reset every round.
var _shot_budget: Dictionary = {}


func _ready() -> void:
	process_priority = 0
	Events.ping_placed.connect(_on_ping_placed)


func attach_world(w: Node3D, p_root: Node3D, e_root: Node3D, f_map: Arena) -> void:
	world = w
	pawns_root = p_root
	effects_root = e_root
	map = f_map


# --- lifecycle --------------------------------------------------------------

func has_match() -> bool:
	return phase != Phase.MENU and mode != null


func is_frozen() -> bool:
	return phase == Phase.FREEZE


func is_live() -> bool:
	return phase == Phase.LIVE


func is_server() -> bool:
	return multiplayer.is_server()


func time_left() -> float:
	return maxf(0.0, phase_time)


func phase_name() -> String:
	match phase:
		Phase.MENU:
			return "MENU"
		Phase.LOADOUT:
			return "LOADOUT"
		Phase.FREEZE:
			return "DEPLOY"
		Phase.LIVE:
			return "LIVE"
		Phase.ROUND_END:
			return "ROUND OVER"
		Phase.MATCH_END:
			return "MATCH OVER"
	return "?"


func team_color(team: int) -> Color:
	return TEAM_COLORS[clampi(team, 0, 1)]


func team_name(team: int) -> String:
	return TEAM_NAMES[clampi(team, 0, 1)]


## Set the arena for the next match. Only a shipped catalogue entry is accepted, so a stale
## saved id can never leave a match on a map that does not build.
func set_map_id(id: String) -> void:
	var entry := MapCatalog.get_map(id)
	if entry.is_empty() or str(entry.get("status", "")) != "shipped":
		return
	map_id = id


func current_map_name() -> String:
	return str(MapCatalog.get_map(map_id).get("name", map_id))


func start_offline(player_name: String = "Operator") -> void:
	Net.start_offline()
	local_player_name = player_name
	_prepare_local_loadout()
	_begin_match()


func host_match(port: int = Net.DEFAULT_PORT) -> int:
	var err := Net.host(port)
	if err != OK:
		return err
	local_player_name = "Host"
	_prepare_local_loadout()
	_begin_match()
	push_match_state()
	return OK


func join_match(address: String, port: int = Net.DEFAULT_PORT) -> int:
	var err := Net.join(address, port)
	if err != OK:
		return err
	local_player_name = "Operator"
	_prepare_local_loadout()
	phase = Phase.LOADOUT
	ui_blocks_gameplay = true
	return OK


## A relaunch opens the class the player last set up, with the kit saved under that class,
## instead of always starting over on the ranger's defaults.
func _prepare_local_loadout() -> void:
	if local_loadout == null:
		local_loadout = Profile.loadout_for_class(Profile.last_class)
	local_loadout.sanitize()


func _begin_match() -> void:
	mode = Db.mode("elimination")
	round_index = 0
	scores = [0, 0]
	last_round_winner = -1
	last_round_reason = ""
	match_winner = -1
	round_history.clear()
	_feed_log.clear()
	match_stats.clear()
	_synced_stats.clear()
	_build_roster()
	_ensure_directors()
	phase = Phase.LOADOUT
	phase_time = 0.0
	ui_blocks_gameplay = true
	Settings.release_mouse()
	Audio.start_ambient()
	Events.match_started.emit(mode.id)
	Events.loadout_requested.emit()
	push_match_state()


func leave_to_menu(reason: String = "") -> void:
	_despawn_all()
	phase = Phase.MENU
	phase_time = 0.0
	roster.clear()
	match_stats.clear()
	_synced_stats.clear()
	round_history.clear()
	scores = [0, 0]
	round_index = 0
	match_winner = -1
	ui_blocks_gameplay = true
	Settings.release_mouse()
	Audio.stop_ambient()
	if Net.online:
		Net.leave()
	if reason != "":
		Events.hud_toast.emit(reason)


# --- roster -----------------------------------------------------------------

func _build_roster() -> void:
	roster.clear()
	var size := mode.team_size
	for team in 2:
		for i in size:
			var slot := team * 100 + i
			# Placeholder only: `_assign_bot_roles` re-picks every bot at deploy, when the
			# class the humans actually take is known.
			var role: String = SquadDirector.ROLE_ORDER[i % SquadDirector.ROLE_ORDER.size()]
			var class_id := SquadDirector.class_for_role(role)
			var entry := {
				"slot": slot,
				"team": team,
				"peer_id": 1,
				"is_bot": true,
				"pending_peer": 0,
				"name": _bot_name(team, i),
				"class_id": class_id,
				"loadout": Db.default_loadout(class_id),
				"pending_loadout": null,
			}
			if team == 0 and i == 0:
				entry["is_bot"] = false
				entry["peer_id"] = multiplayer.get_unique_id()
				entry["name"] = local_player_name
				entry["class_id"] = local_loadout.class_id
				entry["loadout"] = local_loadout
			roster.append(entry)
	Events.roster_changed.emit()


## Bots pick their operator at deploy time, from the roles the humans did not take. EMBER
## fields one of each, and AZURE fills in around whatever the player chose, so a squad
## always has an entry, a cover, a flank and a support rather than four copies of whichever
## class the slot index happened to land on. Runs each round, so changing class between
## rounds re-fills the squad around the new pick.
func _assign_bot_roles() -> void:
	if Net.online and not multiplayer.is_server():
		return
	for team in 2:
		var used_roles: Array = []
		var used_classes: Array = []
		for entry in roster:
			if int(entry["team"]) != team or bool(entry["is_bot"]):
				continue
			var human_class := str(entry.get("class_id", "ranger"))
			used_roles.append(SquadDirector.role_for_class(human_class))
			used_classes.append(human_class)
		for entry in roster:
			if int(entry["team"]) != team or not bool(entry["is_bot"]):
				continue
			var role: String = _open_role(used_roles)
			used_roles.append(role)
			var class_id := SquadDirector.class_for_role(role, used_classes)
			used_classes.append(class_id)
			entry["class_id"] = class_id
			entry["loadout"] = Db.default_loadout(class_id)


## The first role in ROLE_ORDER nobody on the team holds, or the thinnest one when every
## role is already covered (more bots than roles, which only happens with duplicate humans).
func _open_role(used_roles: Array) -> String:
	for candidate in SquadDirector.ROLE_ORDER:
		if not used_roles.has(str(candidate)):
			return str(candidate)
	var best := str(SquadDirector.ROLE_ORDER[0])
	var best_count := 99
	for candidate in SquadDirector.ROLE_ORDER:
		var count := used_roles.count(str(candidate))
		if count < best_count:
			best_count = count
			best = str(candidate)
	return best


func _bot_name(team: int, i: int) -> String:
	var list: Array = BOT_NAMES_A if team == 0 else BOT_NAMES_B
	return str(list[i % list.size()])


func _find_open_slot() -> Dictionary:
	var best: Dictionary = {}
	for entry in roster:
		if not entry["is_bot"] and int(entry.get("pending_peer", 0)) == 0:
			continue
		if int(entry.get("pending_peer", 0)) != 0:
			continue
		best = entry
		if int(entry["team"]) == 1:
			break
	return best


func register_remote_player(peer_id: int, loadout_dict: Dictionary, player_name: String) -> void:
	if not multiplayer.is_server():
		return
	if phase == Phase.MENU:
		mode = Db.mode("elimination")
		_build_roster()
		_ensure_directors()
		phase = Phase.LOADOUT
	var entry := _find_open_slot()
	if entry.is_empty():
		Events.hud_toast.emit("Match is full")
		return
	var lo := Loadout.from_dict(loadout_dict)
	lo.sanitize()
	entry["pending_peer"] = peer_id
	entry["pending_loadout"] = lo
	entry["pending_name"] = player_name
	entry["class_id"] = lo.class_id
	if phase == Phase.LOADOUT:
		_commit_pending()
	Events.hud_toast.emit("%s joined" % player_name)
	Events.roster_changed.emit()
	push_match_state()


func register_remote_loadout(peer_id: int, loadout_dict: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var lo := Loadout.from_dict(loadout_dict)
	lo.sanitize()
	for entry in roster:
		if int(entry.get("pending_peer", 0)) == peer_id:
			entry["pending_loadout"] = lo
			entry["class_id"] = lo.class_id
		elif int(entry["peer_id"]) == peer_id and not entry["is_bot"]:
			entry["loadout"] = lo
			entry["class_id"] = lo.class_id
	push_match_state()


func on_peer_left(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	for entry in roster:
		if int(entry.get("pending_peer", 0)) == peer_id:
			entry["pending_peer"] = 0
			entry["pending_loadout"] = null
		if int(entry["peer_id"]) == peer_id and not entry["is_bot"]:
			var p := pawn_by_slot(int(entry["slot"]))
			entry["is_bot"] = true
			entry["peer_id"] = 1
			var team := int(entry["team"])
			var idx := int(entry["slot"]) % 100
			entry["name"] = _bot_name(team, idx)
			if p != null and p.is_alive:
				p.is_bot = true
				p.peer_id = 1
				p.intent = BotIntent.new(p, director_for(p.team))
			Events.hud_toast.emit("A player left — bot took over")
	Events.roster_changed.emit()
	push_match_state()


func _commit_pending() -> void:
	for entry in roster:
		var pending := int(entry.get("pending_peer", 0))
		if pending == 0:
			continue
		entry["peer_id"] = pending
		entry["is_bot"] = false
		entry["name"] = str(entry.get("pending_name", "Player"))
		if entry.get("pending_loadout") != null:
			entry["loadout"] = entry["pending_loadout"]
		entry["pending_peer"] = 0
		entry["pending_loadout"] = null


# --- round flow -------------------------------------------------------------

func request_deploy(loadout: Loadout) -> void:
	if loadout != null:
		loadout.sanitize()
		local_loadout = loadout
		Profile.save_loadout(loadout)
	if Net.online and not multiplayer.is_server():
		Net.send_loadout(loadout.to_dict())
		return
	if phase != Phase.LOADOUT:
		return
	for entry in roster:
		if int(entry["peer_id"]) == multiplayer.get_unique_id() and not entry["is_bot"]:
			entry["loadout"] = loadout
			entry["class_id"] = loadout.class_id
			break
	_start_round()


func _start_round() -> void:
	_commit_pending()
	_assign_bot_roles()
	round_index += 1
	reset_health_pickups()
	_heal_credit.clear()
	_shot_budget.clear()
	# `_spawn_round` is the single spawn path: it despawns, builds one payload, applies it to
	# the host and sends that same payload to the clients. An extra despawn + send here used to
	# make every peer destroy and re-create all pawns (and clear its effects root) twice per
	# deploy, which could wipe a number or marker that landed while the second payload arrived.
	_spawn_round()
	_set_phase(Phase.FREEZE, mode.freeze_time)
	Events.round_started.emit(round_index)
	Audio.play_local("round_start", -4.0)


func _spawn_round() -> void:
	_ensure_directors()
	var payload := _spawn_payload()
	_instantiate_payload(payload)
	if Net.online and multiplayer.is_server():
		Net.send_spawns(payload)


func _spawn_payload() -> Array:
	var payload: Array = []
	var per_team := { 0: 0, 1: 0 }
	for entry in roster:
		var team := int(entry["team"])
		var idx: int = per_team[team]
		per_team[team] = idx + 1
		var tr := map.spawn_transform(team, idx) if map != null else Transform3D(Basis.IDENTITY, Vector3(idx * 2.0, 1.0, 0))
		var lo: Loadout = entry.get("loadout", null)
		if lo == null:
			lo = Db.default_loadout(str(entry.get("class_id", "ranger")))
		payload.append({
			"slot": int(entry["slot"]),
			"team": team,
			"peer_id": int(entry["peer_id"]),
			"is_bot": bool(entry["is_bot"]),
			"name": str(entry["name"]),
			"loadout": lo.to_dict(),
			"pos": tr.origin,
			"yaw": tr.basis.get_euler().y,
		})
	return payload


func _instantiate_payload(payload: Array) -> void:
	_despawn_all()
	if pawns_root == null:
		return
	for e in payload:
		var lo := Loadout.from_dict(e.get("loadout", {}))
		lo.sanitize()
		var p := Pawn.new()
		p.configure({
			"slot": int(e["slot"]),
			"team": int(e["team"]),
			"peer_id": int(e["peer_id"]),
			"is_bot": bool(e["is_bot"]),
			"display_name": str(e["name"]),
			"loadout": lo,
		})
		pawns_root.add_child(p)
		p.global_position = e["pos"]
		p.yaw = float(e["yaw"])
		p.rotation.y = p.yaw
		if bool(e["is_bot"]):
			if multiplayer.is_server():
				p.intent = BotIntent.new(p, director_for(p.team))
		elif int(e["peer_id"]) == multiplayer.get_unique_id():
			p.intent = HumanIntent.new()
			local_pawn = p
		pawns.append(p)
		Events.pawn_spawned.emit(p)
	if local_pawn != null:
		local_pawn.set_camera_active(true)
	_update_cameras()


func _despawn_all() -> void:
	for p in pawns:
		if is_instance_valid(p):
			_bank_stats(p)
			p.queue_free()
	pawns.clear()
	local_pawn = null
	if effects_root != null:
		for c in effects_root.get_children():
			c.queue_free()
	if spectator != null and is_instance_valid(spectator):
		spectator.queue_free()
	spectator = null
	spectate_target = null
	for d in directors.values():
		d.contacts.clear()
		d.forget_ping()
	Pings.clear()


## Folds one pawn's round into its slot's match totals. Called as the round's pawns are
## freed, so the totals survive the respawn and the scoreboard never snaps back to zero.
func _bank_stats(p: Pawn) -> void:
	if p == null or not is_instance_valid(p):
		return
	var s: Dictionary = match_stats.get(p.slot, {"kills": 0, "deaths": 0, "damage": 0.0})
	s["kills"] = int(s["kills"]) + p.kills
	s["deaths"] = int(s["deaths"]) + p.deaths
	s["damage"] = float(s["damage"]) + p.damage_dealt
	match_stats[p.slot] = s


## Match totals for a roster slot: the banked rounds plus the round in progress, so the tab
## scoreboard counts the whole match while a pawn's own counters stay per round.
func slot_stats(slot: int) -> Dictionary:
	# A guest's own pawn only counts what it saw itself; the host's totals are the match.
	if Net.online and not multiplayer.is_server() and _synced_stats.has(slot):
		return (_synced_stats[slot] as Dictionary).duplicate()
	var banked: Dictionary = match_stats.get(slot, {"kills": 0, "deaths": 0, "damage": 0.0})
	var total := {
		"kills": int(banked["kills"]),
		"deaths": int(banked["deaths"]),
		"damage": float(banked["damage"]),
	}
	var p := pawn_by_slot(slot)
	if p != null and is_instance_valid(p):
		total["kills"] = int(total["kills"]) + p.kills
		total["deaths"] = int(total["deaths"]) + p.deaths
		total["damage"] = float(total["damage"]) + p.damage_dealt
	return total


## The best line of the match report: most kills, then most damage, then fewest deaths,
## with a tie settled by roster order. A slot with no kills and no damage never wins it:
## a death alone is not impact, and a match with no fighting reports no MVP at all.
func match_mvp() -> Dictionary:
	var best: Dictionary = {}
	var best_stats: Dictionary = {}
	for entry in roster:
		var slot := int(entry.get("slot", -1))
		var stats := slot_stats(slot)
		var kills := int(stats["kills"])
		var deaths := int(stats["deaths"])
		var damage := float(stats["damage"])
		if kills == 0 and damage <= 0.0:
			continue
		if not best.is_empty() and not _mvp_better(stats, best_stats):
			continue
		best = {
			"slot": slot,
			"name": str(entry.get("name", "?")),
			"class_id": str(entry.get("class_id", "ranger")),
			"kills": kills,
			"deaths": deaths,
			"damage": damage,
		}
		best_stats = stats
	return best


## Kill-first comparison: a clean duel record outranks a support line with the same
## kills, and fewer deaths breaks a tie on both kills and damage.
static func _mvp_better(a: Dictionary, b: Dictionary) -> bool:
	if int(a["kills"]) != int(b["kills"]):
		return int(a["kills"]) > int(b["kills"])
	if not is_equal_approx(float(a["damage"]), float(b["damage"])):
		return float(a["damage"]) > float(b["damage"])
	if int(a["deaths"]) != int(b["deaths"]):
		return int(a["deaths"]) < int(b["deaths"])
	return false


func _set_phase(next: int, time: float) -> void:
	phase = next
	phase_time = time
	Events.phase_changed.emit(phase, phase_time)
	_update_cameras()
	push_match_state()


func _tick_phase(delta: float) -> void:
	if not multiplayer.is_server() or not has_match():
		return
	match phase:
		Phase.FREEZE:
			phase_time -= delta
			if phase_time <= 0.0:
				_set_phase(Phase.LIVE, mode.round_time)
		Phase.LIVE:
			phase_time = maxf(0.0, phase_time - delta)
			_tick_ultimates(delta)
			_check_elimination()
			if phase == Phase.LIVE and phase_time <= 0.0:
				_resolve_timeout()
		Phase.ROUND_END:
			phase_time -= delta
			if phase_time <= 0.0:
				_after_round()
		_:
			pass


func _check_elimination() -> void:
	if phase != Phase.LIVE:
		return
	var a := alive_count(0)
	var b := alive_count(1)
	if a == 0 and b == 0:
		_end_round(-1, "mutual elimination")
	elif a == 0:
		_end_round(1, "team eliminated")
	elif b == 0:
		_end_round(0, "team eliminated")


func _resolve_timeout() -> void:
	var a := alive_count(0)
	var b := alive_count(1)
	if a > b:
		_end_round(0, "time — more players alive")
	elif b > a:
		_end_round(1, "time — more players alive")
	else:
		var ha := team_hp(0)
		var hb := team_hp(1)
		if ha > hb:
			_end_round(0, "time — health tiebreak")
		elif hb > ha:
			_end_round(1, "time — health tiebreak")
		else:
			_end_round(-1, "time — draw")


func _end_round(winner: int, reason: String) -> void:
	last_round_winner = winner
	last_round_reason = reason
	_record_round(winner, reason)
	if winner >= 0:
		scores[winner] = int(scores[winner]) + 1
	Events.round_ended.emit(round_index, winner, reason)
	Events.scores_changed.emit(int(scores[0]), int(scores[1]))
	if winner >= 0:
		Events.hud_toast.emit("%s takes the round — %s" % [team_name(winner), reason])
	else:
		Events.hud_toast.emit("Round drawn — %s" % reason)
	_set_phase(Phase.ROUND_END, mode.round_end_time)
	Audio.play_local("round_end", -5.0)


## Writes the round's result into the history the report reads. Split from `_end_round`
## so the record can be checked without a phase change and its sound.
func _record_round(winner: int, reason: String) -> void:
	round_history.append({"round": round_index, "winner": winner, "reason": reason})


func _after_round() -> void:
	var decided := -1
	for t in 2:
		if int(scores[t]) >= mode.rounds_to_win:
			decided = t
	var out_of_rounds := round_index >= mode.max_rounds
	if decided < 0 and out_of_rounds and int(scores[0]) != int(scores[1]):
		# A best-of-seven that reaches the cap with nobody on four still has a leader:
		# drawn rounds are replayed, so this is a shorter-than-planned match, not a tie.
		decided = 0 if int(scores[0]) > int(scores[1]) else 1
	if decided >= 0 or out_of_rounds:
		_end_match(decided)
	else:
		_despawn_all()
		phase = Phase.LOADOUT
		phase_time = 0.0
		ui_blocks_gameplay = true
		Settings.release_mouse()
		Events.phase_changed.emit(phase, phase_time)
		Events.loadout_requested.emit()
		push_match_state()


func _end_match(winner: int) -> void:
	match_winner = winner
	_set_phase(Phase.MATCH_END, 0.0)
	Events.match_ended.emit(winner)
	ui_blocks_gameplay = true
	Settings.release_mouse()
	var winner_next := winner
	Events.hud_toast.emit("%s wins the match" % team_name(winner_next) if winner >= 0 else "Match drawn")
	if local_pawn != null:
		# The award reads the same match totals as the report: a round rebuilds every
		# pawn, so the body left in the final round holds only that round's counters.
		var mine := slot_stats(local_pawn.slot)
		Profile.add_match_result(int(mine["kills"]), int(mine["deaths"]), local_pawn.team == winner)
	push_match_state()


# --- simulation -------------------------------------------------------------

func _process(delta: float) -> void:
	if world == null:
		return
	_tick_phase(delta)
	# Non-hosts predict their own ultimate meter locally; the server value arrives
	# through the roster sync and can only raise it within a round.
	if not multiplayer.is_server() and phase == Phase.LIVE and local_pawn != null \
			and is_instance_valid(local_pawn) and local_pawn.is_alive and local_pawn.ultimate != null:
		local_pawn.ultimate.add_time(delta)
	_update_directors(delta)
	_update_spectator(delta)
	_sync_net(delta)
	_update_mouse()


func _update_directors(delta: float) -> void:
	if not has_match() or not multiplayer.is_server():
		return
	_director_timer += delta
	if _director_timer < 0.2:
		return
	_director_timer = 0.0
	for team in [0, 1]:
		var d := director_for(team)
		d.tick(0.2, pawns_of(team), enemies_of(team))


func _sync_net(delta: float) -> void:
	if not Net.online or world == null:
		return
	_pawn_timer += delta
	if _pawn_timer >= 0.05:
		_pawn_timer = 0.0
		if local_pawn != null and is_instance_valid(local_pawn) and local_pawn.is_alive and local_pawn.is_controlled_here():
			Net.send_state(local_pawn.slot, local_pawn.global_position, local_pawn.yaw, local_pawn.pitch)
	_state_timer += delta
	if _state_timer >= 0.5 and multiplayer.is_server():
		_state_timer = 0.0
		push_match_state()


func _update_mouse() -> void:
	var capture := (has_match() and (phase == Phase.FREEZE or phase == Phase.LIVE)
		and local_pawn != null and is_instance_valid(local_pawn) and local_pawn.is_alive
		and not ui_blocks_gameplay)
	if capture:
		if not Settings.is_mouse_captured():
			Settings.capture_mouse()
	else:
		if Settings.is_mouse_captured():
			Settings.release_mouse()


func _update_cameras() -> void:
	var active := phase == Phase.FREEZE or phase == Phase.LIVE
	if local_pawn != null and is_instance_valid(local_pawn):
		var show_cam := active and local_pawn.is_alive and not ui_blocks_gameplay
		local_pawn.set_camera_active(show_cam)
		if show_cam and spectator != null:
			spectator.current = false
		if not local_pawn.is_alive and active:
			_ensure_spectator()
	_update_mouse()


func set_ui_open(open: bool) -> void:
	ui_blocks_gameplay = open
	_update_cameras()


# --- pawn queries -----------------------------------------------------------

func all_pawns() -> Array:
	var out: Array = []
	for p in pawns:
		if is_instance_valid(p):
			out.append(p)
	return out


func pawns_of(team: int) -> Array:
	var out: Array = []
	for p in all_pawns():
		if p.team == team:
			out.append(p)
	return out


func enemies_of(team: int) -> Array:
	var out: Array = []
	for p in all_pawns():
		if p.team != team:
			out.append(p)
	return out


func alive_count(team: int) -> int:
	var n := 0
	for p in pawns_of(team):
		if p.is_alive:
			n += 1
	return n


func team_hp(team: int) -> float:
	var total := 0.0
	for p in pawns_of(team):
		if p.is_alive:
			total += p.health.total()
	return total


func pawn_by_slot(slot: int) -> Pawn:
	for p in all_pawns():
		if p.slot == slot:
			return p
	return null


func spawn_position_for(team: int) -> Vector3:
	if map != null:
		return map.spawn_center(team)
	return Vector3(0, 1, 0)


func director_for(team: int) -> SquadDirector:
	if directors.has(team):
		return directors[team]
	var d := SquadDirector.new()
	var lanes: Array = map.lane_points() if map != null else []
	d.setup(team, lanes)
	directors[team] = d
	return d


func _ensure_directors() -> void:
	director_for(0)
	director_for(1)


func report_noise(pos: Vector3, radius: float, source: Pawn) -> void:
	if not multiplayer.is_server():
		return
	for team in directors.keys():
		directors[team].hear_noise(pos, radius, source.team if source != null else -1)


## A paint the squad can see. Only the authority reveals: a reveal is information, and a peer
## that could set its own would keep every enemy glowing through every wall for free. Offline
## play reports itself as the server, so the same path still runs there.
func reveal_enemy(team: int, target: Pawn, duration: float) -> void:
	if target == null:
		return
	if not multiplayer.is_server():
		return
	var until := Time.get_ticks_msec() / 1000.0 + duration
	target.revealed_until = maxf(target.revealed_until, until)
	Events.reveal_changed.emit()
	if Net.online and multiplayer.is_server():
		Net.send_reveal(team, target.slot, duration)


func apply_remote_reveal(_team: int, target_slot: int, duration: float) -> void:
	var p := pawn_by_slot(target_slot)
	if p != null:
		p.revealed_until = maxf(p.revealed_until, Time.get_ticks_msec() / 1000.0 + duration)
		Events.reveal_changed.emit()


## How many contacts a recon pulse found. `found` is the authority's own tally of the paints
## it just granted, so the number a caster reads is the paint it really owns. Offline the
## caster is local; online the tally is sent home to the machine that owns the pawn.
func report_pulse_contacts(pawn: Pawn, found: int) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	if not multiplayer.is_server():
		return
	if pawn.is_controlled_here() or not Net.online:
		Events.hud_toast.emit("Recon pulse: %d contacts" % found)
		return
	Net.send_pulse_contacts(pawn.slot, found)


func apply_remote_pulse_contacts(slot: int, found: int) -> void:
	var p := pawn_by_slot(slot)
	if p == null or not p.is_controlled_here():
		return
	Events.hud_toast.emit("Recon pulse: %d contacts" % found)


# --- combat -----------------------------------------------------------------

## The ray a bullet follows. A teammate in the way does not stop a shot: the ray re-casts
## past every friendly body it meets (that body is excluded from the next cast) until it
## reaches world geometry, a barrier or an enemy. Support weapons are the exception - a
## teammate is exactly what they are aimed at - so they keep the first friendly hit.
##
## Returns the hit dictionary, or an empty one when the shot reaches nothing.
func trace_shot(space: PhysicsDirectSpaceState3D, shooter: Pawn, origin: Vector3, dir: Vector3, length: float) -> Dictionary:
	var dirn := dir.normalized()
	var end := origin + dirn * length
	var exclude: Array[RID] = [shooter.get_rid()]
	var from := origin
	var pass_friendlies: bool = shooter.stats == null or not shooter.stats.is_healing()
	# One cast per body that could be in the line: a team is four, so this runs out of
	# friendlies long before it runs out of casts.
	for i in 16:
		var q := PhysicsRayQueryParameters3D.create(from, end, Kit.AIM_MASK, exclude)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return hit
		var collider: Variant = hit.get("collider")
		# A carried shield lets its own side's fire straight through: the shooter's rounds
		# pass the pane, an enemy's stop on it.
		if collider != null and collider.has_method("passes_for") and bool(collider.call("passes_for", shooter)):
			exclude.append((collider as CollisionObject3D).get_rid())
			from = hit["position"]
			continue
		if pass_friendlies and collider is Pawn and (collider as Pawn).team == shooter.team:
			exclude.append((collider as Pawn).get_rid())
			from = hit["position"]
			continue
		return hit
	return {}


func request_shot(shooter: Pawn, origin: Vector3, dir: Vector3, blight: bool = false) -> void:
	if shooter == null or not shooter.is_alive:
		return
	if Net.online and not multiplayer.is_server():
		Net.send_shot(shooter.slot, origin, dir, blight)
		return
	_resolve_shot(shooter, origin, dir, blight)


func resolve_remote_shot(slot: int, origin: Vector3, dir: Vector3, sender_peer: int, blight: bool = false) -> void:
	# Deploy freeze and the round's aftermath are not live: a shot sent then changes
	# nothing. Only the client blocks it, so the check has to be here as well.
	if phase != Phase.LIVE:
		return
	var p := pawn_by_slot(slot)
	if p == null or not p.is_alive:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	if origin.distance_to(p.get_eye_position()) > 3.0:
		return
	# The magazine lives on the firing peer, so the authority cannot read it. It keeps its
	# own fire budget instead: a client that fires a dry weapon is refused here.
	if not _take_shot_budget(p):
		return
	_resolve_shot(p, origin, dir, blight)


## Spends one round from a pawn's fire budget. The bucket holds a full magazine and refills at
## the weapon's own cycle rate, so a fair client does not notice it: it cannot fire faster than
## the gun, and a reload is longer than the time it takes to earn a magazine back.
func _take_shot_budget(pawn: Pawn) -> bool:
	if pawn == null or pawn.stats == null:
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var cap := _shot_capacity(pawn)
	var entry: Dictionary = _shot_budget.get(pawn.slot, {"rounds": cap, "at": now})
	var rounds := minf(cap, float(entry["rounds"]) + (now - float(entry["at"])) * _shot_rate(pawn))
	if rounds < 1.0:
		_shot_budget[pawn.slot] = {"rounds": rounds, "at": now}
		return false
	_shot_budget[pawn.slot] = {"rounds": rounds - 1.0, "at": now}
	return true


## A full magazine, counted in pellets: one trigger pull asks for one shot per pellet.
func _shot_capacity(pawn: Pawn) -> float:
	if pawn == null or pawn.stats == null:
		return 1.0
	return float(maxi(1, pawn.stats.mag_size)) * float(maxi(1, pawn.stats.pellets))


## Pellets per second the weapon's own cycle allows.
func _shot_rate(pawn: Pawn) -> float:
	if pawn == null or pawn.stats == null:
		return 0.0
	var cycle := maxf(0.02, pawn.stats.fps_cooldown())
	return float(maxi(1, pawn.stats.pellets)) / cycle * SHOT_BUDGET_SLACK


func _resolve_shot(shooter: Pawn, origin: Vector3, dir: Vector3, blight: bool = false) -> void:
	var space := world.get_world_3d().direct_space_state
	var hit := trace_shot(space, shooter, origin, dir, 160.0)
	if hit.is_empty():
		return
	var collider: Variant = hit.get("collider")
	var pos: Vector3 = hit.get("position")
	var healing: bool = shooter.stats != null and shooter.stats.is_healing()
	# A deflection pane throws the round back at whoever fired it, then the bullet is gone.
	# Its health, like a mobile shield's, is spent by the same hit.
	if collider != null and collider.has_method("deflect_shot"):
		collider.call("deflect_shot", shooter, pos)
		return
	# A blighted round stains whatever it landed on, wall or body alike.
	if blight:
		_spawn_blight_zone(shooter, pos)
	if collider is Pawn:
		var victim := collider as Pawn
		if not victim.is_alive:
			return
		if victim.team == shooter.team:
			if healing:
				_apply_heal_shot(shooter, victim, origin.distance_to(pos), pos)
			return
		if healing:
			# Support weapons are inert against enemies: the shot lands and does nothing.
			Audio.play_3d("impact", pos, -8.0)
			return
		var dist := origin.distance_to(pos)
		var headshot := victim.is_head_hit(pos)
		var headshot_mult := shooter.stats.headshot_mult
		var damage_mult := 1.0
		if shooter.ultimate != null:
			headshot_mult += shooter.ultimate.headshot_bonus()
			damage_mult = shooter.ultimate.damage_multiplier()
		damage_mult *= shooter.damage_multiplier()
		var dmg := shooter.stats.damage_at(dist) * (headshot_mult if headshot else 1.0) * damage_mult
		var applied := _apply_damage(shooter, victim, dmg, headshot, pos)
		# The kill signal has already fired inside take_damage, so liveness is the answer.
		_report_hit(shooter, victim, pos, applied, headshot, not victim.is_alive)
	elif healing:
		# A support weapon only ever mends pawns; props and walls just take the hit.
		Audio.play_3d("impact", pos, -8.0)
	elif collider != null and collider.has_method("take_damage"):
		collider.take_damage(shooter.stats.damage_at(origin.distance_to(pos)))
		Audio.play_3d("impact", pos, -8.0)
	else:
		Audio.play_3d("impact", pos, -12.0)


## A support weapon's hit on a teammate. The heal takes the weapon's range falloff,
## feeds the healer's ultimate meter the way damage does, and is broadcast so every
## client shows the same health on the patient.
func _apply_heal_shot(healer: Pawn, target: Pawn, dist: float, pos: Vector3) -> void:
	if healer == null or target == null or not target.is_alive or healer.stats == null:
		return
	var healed := target.heal(healer.stats.heal_at(dist))
	if healed <= 0.0:
		return
	AbilityFx.spawn_ring(target, pos, 0.7, HEAL_COLOR)
	Audio.play_3d("ability_buff", pos, -13.0)
	if healer.ultimate != null:
		healer.ultimate.add_damage(healed)
	if healer.is_local:
		Events.local_hit_confirmed.emit(false, false)
	if target.is_local:
		Events.hud_toast.emit("+%d HEAL" % int(healed))
	if Net.online and multiplayer.is_server():
		Net.send_heal(target.slot, healed)


## The index of one of a pawn's ability slots by its kind, or -1 when it carries none.
func _gadget_index(pawn: Pawn, kind: String) -> int:
	if pawn == null or pawn.abilities == null:
		return -1
	for i in pawn.abilities.slots.size():
		var g: GadgetDef = pawn.abilities.slot(i)
		if g != null and g.kind == kind:
			return i
	return -1


## A trusted cast's damage (the host's own pawn, a bot). `cause` is only needed when the cast
## crosses the network, where the authority re-derives the number from the definitions.
func request_damage(attacker: Pawn, target: Pawn, amount: float, headshot: bool, cause: String = "") -> void:
	if attacker == null or target == null:
		return
	if Net.online and not multiplayer.is_server():
		Net.send_direct(attacker.slot, target.slot, headshot, cause)
		return
	_apply_damage(attacker, target, amount, headshot, target.get_chest_position())


func resolve_remote_direct(attacker_slot: int, target_slot: int, headshot: bool, cause: String, sender_peer: int) -> void:
	if phase != Phase.LIVE:
		return
	var a := pawn_by_slot(attacker_slot)
	var t := pawn_by_slot(target_slot)
	if a == null or t == null or not t.is_alive:
		return
	if sender_peer != 1 and a.peer_id != sender_peer:
		return
	if a.team == t.team:
		return
	var amount := _remote_direct_damage(a, t, cause)
	if amount < 0.0:
		return
	_apply_damage(a, t, amount, headshot, t.get_chest_position())


## What a client's ability hit is worth, read from the attacker's own definitions: the number
## the client sent is not trusted. Returns -1 when the cause is unknown, not equipped, out of
## reach or not ready, so a modified client can neither pick its own number, hit through a
## wall, nor repeat a spent ability.
##
## A deflection is deliberately not in this list. The authority resolves it where the round
## actually lands (`_resolve_shot` -> `ShieldBody.deflect_shot` -> `request_damage`, the
## trusted local path), so a client never needs to send one, and accepting the cause here
## would let any client apply the victim's own weapon damage with no pane and no shot.
func _remote_direct_damage(attacker: Pawn, target: Pawn, cause: String) -> float:
	if attacker.abilities == null:
		return -1.0
	if cause == "knife":
		var index := _gadget_index(attacker, "knife")
		if index < 0:
			return -1.0
		var g: GadgetDef = attacker.abilities.slot(index)
		if not _knife_reaches(attacker, target, g):
			return -1.0
		if not attacker.abilities.try_consume(index):
			return -1.0
		# The knife marks for the squad: the authority applies the reveal the thrower
		# predicted, so every teammate sees the body it landed on.
		target.marked_until = Time.get_ticks_msec() / 1000.0 + g.duration
		reveal_enemy(attacker.team, target, g.duration)
		return g.power
	return -1.0


## Whether a knife request could be a real throw: the target inside the gadget's reach and the
## first body on the eye-to-chest line. The client traced this ray to decide who it hit; the
## authority traces it again, so a wall or a teammate in the way is not optional.
func _knife_reaches(attacker: Pawn, target: Pawn, g: GadgetDef) -> bool:
	if world == null:
		return false
	var from := attacker.get_eye_position()
	var to := target.get_chest_position()
	if from.distance_to(to) > maxf(1.0, g.radius) + 0.5:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, to, Kit.AIM_MASK, [attacker.get_rid()])
	var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.get("collider") == target


func request_aoe(attacker: Pawn, center: Vector3, radius: float, damage: float, cause: String = "") -> void:
	if attacker == null:
		return
	if Net.online and not multiplayer.is_server():
		Net.send_aoe(attacker.slot, center, cause)
		return
	_resolve_aoe(attacker, center, radius, damage)


func resolve_remote_aoe(slot: int, center: Vector3, cause: String, sender_peer: int) -> void:
	if phase != Phase.LIVE:
		return
	var a := pawn_by_slot(slot)
	if a == null or a.abilities == null:
		return
	if sender_peer != 1 and a.peer_id != sender_peer:
		return
	# The only ability a client resolves through this RPC is the Shock Slam, and a slam is
	# centred on its caster. The radius and damage come from the definition, and a centre
	# anywhere else is a request the server cannot place.
	if cause != "slam":
		return
	# A centre the server cannot attribute is refused before the slot is spent, so a bad
	# request cannot cost a fair caster the ability.
	if center.distance_to(a.global_position) > 2.0:
		return
	var index := _gadget_index(a, "slam")
	if index < 0 or not a.abilities.try_consume(index):
		return
	var g: GadgetDef = a.abilities.slot(index)
	_resolve_aoe(a, a.global_position, g.radius, g.power)


func _resolve_aoe(attacker: Pawn, center: Vector3, radius: float, damage: float) -> void:
	for p in all_pawns():
		if p.team == attacker.team or not p.is_alive:
			continue
		var d: float = p.global_position.distance_to(center)
		if d > radius:
			continue
		var falloff := lerpf(1.0, 0.45, clampf(d / maxf(0.1, radius), 0.0, 1.0))
		var push_dir: Vector3 = (p.global_position - center)
		push_dir.y = 0.0
		if push_dir.length() < 0.1:
			push_dir = Vector3.FORWARD
		p.velocity += push_dir.normalized() * 7.0 + Vector3.UP * 2.0
		_apply_damage(attacker, p, damage * falloff, false, p.get_chest_position())


func _apply_damage(attacker: Pawn, victim: Pawn, amount: float, headshot: bool, hit_pos: Vector3) -> float:
	if victim == null or not victim.is_alive:
		return 0.0
	var applied := victim.take_damage(amount, attacker, headshot, hit_pos)
	# Mirror what the body took, not what was asked for: the victim's copy applies the same
	# number against the same armour pool, so the two health bars end on the same value.
	if applied > 0.0 and multiplayer.is_server() and Net.online:
		Net.send_hurt(victim.slot, applied, headshot, hit_pos)
	return applied


## Shot confirmation for the player who fired: the hitmarker and the floating damage number
## read from one scheme (white body, yellow headshot, red kill). A client resolves its shots
## on the host, so the host sends the confirmation back rather than the client guessing.
func _report_hit(shooter: Pawn, victim: Pawn, pos: Vector3, amount: float, headshot: bool, killed: bool) -> void:
	if shooter == null or amount <= 0.0:
		return
	if shooter.is_local:
		Events.local_hit_confirmed.emit(headshot, killed)
		DamageNumber.spawn(pos, amount, headshot, killed, _number_side(victim))
	elif Net.online and multiplayer.is_server():
		Net.send_hit_confirm(shooter.peer_id, pos, amount, headshot, killed)


## The direction a damage number steps away from the impact: the victim's own right, so it
## lands beside the body rather than over the crosshair or the name plate above its head.
func _number_side(victim: Pawn) -> Vector3:
	if victim != null:
		return victim.global_transform.basis.x.normalized()
	if local_pawn != null and local_pawn.camera != null:
		return local_pawn.camera.global_transform.basis.x.normalized()
	return Vector3.RIGHT


func apply_remote_hit_confirm(pos: Vector3, amount: float, headshot: bool, killed: bool) -> void:
	if multiplayer.is_server():
		return
	Events.local_hit_confirmed.emit(headshot, killed)
	# The shooter is this client, so its own camera gives the lateral direction.
	var side := Vector3.ZERO
	if local_pawn != null and local_pawn.camera != null:
		side = local_pawn.camera.global_transform.basis.x.normalized()
	DamageNumber.spawn(pos, amount, headshot, killed, side)


func apply_remote_hurt(slot: int, amount: float, headshot: bool, from_pos: Vector3 = Vector3.ZERO) -> void:
	if multiplayer.is_server():
		return
	var p := pawn_by_slot(slot)
	if p != null and p.is_alive:
		# The attacker's pawn is not replicated, so the impact point travels with the hurt:
		# it is what the victim's damage marker points at.
		p.take_damage(amount, null, headshot, from_pos)


func apply_remote_heal(slot: int, amount: float) -> void:
	if multiplayer.is_server():
		return
	var p := pawn_by_slot(slot)
	if p == null or not p.is_alive:
		return
	var healed := p.heal(amount)
	if healed <= 0.0:
		return
	# The med beam heals several times a second; only a real chunk earns a ring.
	if healed >= 4.0:
		AbilityFx.spawn_ring(p, p.global_position, 1.1, HealthPickup.COLOR)
	if p.is_local:
		Events.hud_toast.emit("+%d HEALTH" % int(healed))


func on_pawn_died(pawn: Pawn, killer: Pawn, cause: String) -> void:
	var weapon_name := killer.stats.display_name if killer != null and killer.stats != null else cause
	Events.kill_feed.emit(killer.display_name if killer != null else "The Foundry", pawn.display_name, weapon_name, false)
	_feed_log.append({ "killer": killer.display_name if killer != null else "—", "victim": pawn.display_name, "weapon": weapon_name })
	if _feed_log.size() > 8:
		_feed_log.pop_front()
	# Only the authority announces a kill here. A client shooter gets its own confirmation
	# through `_hit_confirm`, which already carries killed=true; emitting on the client too
	# would double the marker for the shot that ended the target.
	if killer != null and killer == local_pawn and multiplayer.is_server():
		Events.local_hit_confirmed.emit(false, true)
	if pawn.is_local:
		enter_spectate()
	if multiplayer.is_server():
		if Net.online:
			Net.send_kill(pawn.slot, killer.slot if killer != null else -1, cause)
		_check_elimination()


func apply_remote_kill(victim_slot: int, killer_slot: int, cause: String) -> void:
	var victim := pawn_by_slot(victim_slot)
	if victim == null or not victim.is_alive:
		return
	var killer := pawn_by_slot(killer_slot) if killer_slot >= 0 else null
	victim.die(killer, cause)


func resolve_remote_mark(slot: int, target_slot: int, duration: float, sender_peer: int) -> void:
	if phase != Phase.LIVE:
		return
	var a := pawn_by_slot(slot)
	var t := pawn_by_slot(target_slot)
	if a == null or t == null:
		return
	if sender_peer != 1 and a.peer_id != sender_peer:
		return
	t.marked_until = Time.get_ticks_msec() / 1000.0 + duration
	reveal_enemy(a.team, t, duration)


# --- pings ------------------------------------------------------------------

## The one path a callout takes: it is stored, mirrored to every peer and handed to the
## placing team's director, which is what lets the squad answer it. A bot calls this on the
## authority; a player's middle click arrives through `Pings.request_ping`.
func place_ping(team: int, slot: int, placer: String, pos: Vector3, enemy_slot: int, broadcast: bool) -> bool:
	if phase != Phase.LIVE and phase != Phase.FREEZE:
		return false
	if not Pings.place(team, slot, placer, pos, enemy_slot):
		return false
	if broadcast and Net.online and multiplayer.is_server():
		Net.send_ping_applied(team, slot, placer, pos, enemy_slot)
	return true


## Whether a callout points somewhere its placer could reach. A living player calls from
## their own eyes. A dead one has none, so any living teammate's view counts — the spectate
## camera rides one of them — and a squad with nobody standing has no view to call from.
func ping_in_reach(p: Pawn, pos: Vector3) -> bool:
	if p.is_alive:
		return pos.distance_to(p.get_eye_position()) <= Pings.MAX_RANGE
	for mate in pawns_of(p.team):
		if mate.is_alive and pos.distance_to(mate.get_eye_position()) <= Pings.MAX_RANGE:
			return true
	return false


## A callout a client sent. The authority checks that the ping is the sender's own pawn's,
## that it points within reach, and that an enemy callout names an enemy. A dead player is
## still on comms, so their call is taken too (`ping_in_reach`).
func resolve_remote_ping(sender_peer: int, slot: int, pos: Vector3, enemy_slot: int) -> void:
	var p := pawn_by_slot(slot)
	if p == null:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	if not ping_in_reach(p, pos):
		return
	if enemy_slot >= 0:
		var target := pawn_by_slot(enemy_slot)
		if target == null or not target.is_alive or target.team == p.team:
			enemy_slot = -1
	place_ping(p.team, p.slot, p.display_name, pos, enemy_slot, true)


## Every callout lands on its own team's blackboard here, which is what turns a marker into
## something the squad can act on (`SquadDirector.has_ping`). Only the authority runs the
## directors, so only it needs the order.
func _on_ping_placed(team: int, pos: Vector3, placer_slot: int, _placer_name: String, enemy_slot: int) -> void:
	if not multiplayer.is_server() or not has_match():
		return
	director_for(team).note_ping(pos, enemy_slot, placer_slot)


# --- ultimates and weapon swaps ---------------------------------------------

func _tick_ultimates(delta: float) -> void:
	for p in all_pawns():
		if p.is_alive and p.ultimate != null:
			p.ultimate.add_time(delta)


func request_ultimate(attacker: Pawn) -> void:
	if attacker == null or attacker.ultimate == null:
		return
	if Net.online and not multiplayer.is_server():
		if not attacker.ultimate.is_ready():
			return
		# Predict the spend and the visual locally; damage still resolves on the server.
		attacker.ultimate.spend_local()
		attacker.ultimate.execute(false, true)
		Net.send_ult(attacker.slot, attacker.ultimate.def.id)
		return
	resolve_ultimate(attacker)


func resolve_ultimate(attacker: Pawn) -> bool:
	if attacker == null or not attacker.is_alive or phase != Phase.LIVE:
		return false
	if attacker.ultimate == null or not attacker.ultimate.try_consume():
		return false
	attacker.ultimate.execute(true, true)
	if Net.online and multiplayer.is_server():
		Net.send_ult_used(attacker.slot, attacker.ultimate.def.id)
	return true


func resolve_remote_ultimate(sender_peer: int, slot: int, ult_id: String) -> void:
	var p := pawn_by_slot(slot)
	if p == null or not p.is_alive:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	if p.loadout == null or p.loadout.ultimate_id != ult_id:
		return
	resolve_ultimate(p)


func apply_remote_ult(slot: int, ult_id: String) -> void:
	if multiplayer.is_server():
		return
	var p := pawn_by_slot(slot)
	if p == null or p == local_pawn or p.ultimate == null or p.ultimate.def == null:
		return
	if p.ultimate.def.id != ult_id:
		return
	# Visuals only: the server already resolved damage and reveals.
	p.ultimate.execute(false, false)


func resolve_remote_weapon(sender_peer: int, slot: int, index: int) -> void:
	var p := pawn_by_slot(slot)
	if p == null or not p.is_alive or index < 0 or index > 1:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	if p.equip(index) and Net.online:
		Net.send_weapon_applied(slot, index)


func apply_remote_weapon(slot: int, index: int) -> void:
	var p := pawn_by_slot(slot)
	if p != null:
		p.equip(index)


func request_rail(attacker: Pawn, origin: Vector3, dir: Vector3, length: float, damage: float) -> void:
	if attacker == null or world == null:
		return
	_resolve_rail(attacker, origin, dir, length, damage)


## A piercing shot: every enemy whose chest lies close to the ray takes damage,
## with the nearest wall ending the line. Resolved only on the server.
func _resolve_rail(attacker: Pawn, origin: Vector3, dir: Vector3, length: float, damage: float) -> void:
	var forward := dir.normalized()
	var end := origin + forward * length
	var space := world.get_world_3d().direct_space_state
	var wall := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, end, Kit.WORLD_LAYER))
	if not wall.is_empty():
		end = wall["position"]
	var segment := end - origin
	var seg_len := segment.length()
	if seg_len < 0.1:
		return
	var flat := segment / seg_len
	for p in all_pawns():
		if p.team == attacker.team or not p.is_alive:
			continue
		var chest: Vector3 = p.get_chest_position()
		var t: float = (chest - origin).dot(flat)
		if t < 0.0 or t > seg_len:
			continue
		var closest: Vector3 = origin + flat * t
		if closest.distance_to(chest) > 0.8:
			continue
		var falloff := lerpf(1.0, 0.7, clampf(t / seg_len, 0.0, 1.0))
		_apply_damage(attacker, p, damage * falloff, false, chest)


# --- class abilities --------------------------------------------------------

## Spawns one routed ability prop and, on the authority, mirrors it to every peer. The
## caster never builds its own copy: the broadcast is the single source of the object, so
## a shield cannot exist twice on one screen.
func spawn_ability_fx(pawn: Pawn, kind: String, center: Vector3, radius: float, duration: float, power: float, health: float, broadcast: bool) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	AbilityFx.spawn_kind(kind, pawn, center, radius, duration, power, health)
	if broadcast and Net.online and multiplayer.is_server():
		Net.send_ability_fx(pawn.slot, kind, center, radius, duration, power, health)


func apply_remote_ability_fx(slot: int, kind: String, center: Vector3, radius: float, duration: float, power: float, health: float) -> void:
	var p := pawn_by_slot(slot)
	if p != null:
		spawn_ability_fx(p, kind, center, radius, duration, power, health, false)


## Client-side entry for a routed cast. Offline and hosting run it straight away; a client
## predicts its own slot spend and body state, then asks the authority for the world props.
func request_ability(attacker: Pawn, index: int, origin: Vector3, dir: Vector3, dest: Vector3) -> bool:
	if attacker == null or attacker.abilities == null or not attacker.is_alive:
		return false
	if Net.online and not multiplayer.is_server():
		if not attacker.abilities.spend_local(index):
			return false
		attacker.abilities.execute(index, false, true, dest)
		Net.send_ability(attacker.slot, index, origin, dir, dest)
		return true
	return resolve_ability(attacker, index, origin, dir, dest)


func resolve_ability(attacker: Pawn, index: int, origin: Vector3, dir: Vector3, dest: Vector3) -> bool:
	if attacker == null or attacker.abilities == null or not attacker.is_alive:
		return false
	if not attacker.abilities.try_consume(index):
		return false
	var g: GadgetDef = attacker.abilities.slot(index)
	if g != null and g.kind == "blink":
		_resolve_blink(attacker, origin, dest, g.power)
	attacker.abilities.execute(index, true, attacker.is_controlled_here(), dest)
	return true


func resolve_remote_ability(sender_peer: int, slot: int, index: int, origin: Vector3, dir: Vector3, dest: Vector3) -> void:
	if not multiplayer.is_server():
		return
	if phase != Phase.LIVE:
		return
	var p := pawn_by_slot(slot)
	if p == null or not p.is_alive:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	if origin.distance_to(p.get_eye_position()) > 3.0:
		return
	if dest.distance_to(p.global_position) > 9.0:
		return
	resolve_ability(p, index, origin, dir, dest)


# --- shield constructs -------------------------------------------------------

## A shield pane reached zero health. Its ability closes here on the authority and the
## close is broadcast so every peer's mirror goes down and the owner's slot starts its
## cooldown at the same moment.
func shield_construct_broken(pawn: Pawn, kind: String, pos: Vector3) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	if pawn.abilities != null:
		pawn.abilities.close_shield(kind)
	AbilityFx.spawn_ring(pawn, pos, 1.1, Color(0.85, 0.55, 1.0))
	Audio.play_3d("ability_pulse", pos, -2.0)
	if pawn.is_local:
		Events.hud_toast.emit("Shield broken")
	if Net.online and multiplayer.is_server():
		Net.send_shield_closed(pawn.slot, kind)


## The return leg of a deflected round. Drawn on every peer, because the shooter needs to
## see the round come back at them, not just lose health to it.
func apply_deflect_fx(slot: int, from: Vector3, to: Vector3) -> void:
	var p := pawn_by_slot(slot)
	if p == null:
		return
	AbilityFx.spawn_beam(p, from, to, DEFLECT_BEAM, 0.06)
	Audio.play_3d("ability_pulse", from, -4.0)


## A pane threw a round home: draw it here and, on the authority, mirror it to the peers
## so its owner's machine shows the same return.
func shield_reflected(pawn: Pawn, from: Vector3, to: Vector3) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	apply_deflect_fx(pawn.slot, from, to)
	if Net.online and multiplayer.is_server():
		Net.send_deflect_fx(pawn.slot, from, to)


## Takes a live shield down early on this peer and asks the authority to take the mirror
## down everywhere else. The ability itself has already started its cooldown.
func request_shield_close(pawn: Pawn, kind: String) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	_free_shield_props(pawn, kind)
	if not Net.online:
		return
	if multiplayer.is_server():
		Net.send_shield_closed(pawn.slot, kind)
	else:
		Net.send_shield_close(pawn.slot, kind)


func resolve_remote_shield_close(sender_peer: int, slot: int, kind: String) -> void:
	if not multiplayer.is_server():
		return
	var p := pawn_by_slot(slot)
	if p == null:
		return
	if sender_peer != 1 and p.peer_id != sender_peer:
		return
	_free_shield_props(p, kind)
	if p.abilities != null:
		p.abilities.close_shield(kind)
	Net.send_shield_closed(slot, kind)


## The authority's word that a shield is down: drop the mirrored pane and, for the player
## who owns it, release the slot the same way a local close would.
func apply_remote_shield_closed(slot: int, kind: String) -> void:
	var p := pawn_by_slot(slot)
	if p == null:
		return
	_free_shield_props(p, kind)
	if p.abilities != null and p.is_controlled_here() and p.abilities.has_active(kind):
		# A close this peer did not predict is the authority breaking the shield.
		if p.is_local:
			Events.hud_toast.emit("Shield broken")
		p.abilities.close_shield(kind)


## Frees the shield panes one pawn raised for a kind. Every peer owns one copy of each
## pane, so each peer calls this for itself.
func _free_shield_props(pawn: Pawn, kind: String) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	for raw in get_tree().get_nodes_in_group("shot_shield"):
		var body := raw as AbilityFx.ShieldBody
		if body == null or not is_instance_valid(body) or body.is_queued_for_deletion():
			continue
		if body.owner_pawn == pawn and body.kind == kind:
			body.close()


# --- contact barrier ---------------------------------------------------------

## A Contact Barrier stopped a round. The wall stands on the authority, but a joining player's
## HUD counts down the timer it predicted, so the credit is sent home to that copy. The host is
## the authority and has already taken its own cut where the wall was hit.
func barrier_soaked(pawn: Pawn, index: int, absorbed: float) -> void:
	if pawn == null or not is_instance_valid(pawn) or absorbed <= 0.0:
		return
	if not Net.online or not multiplayer.is_server() or pawn.is_controlled_here():
		return
	Net.send_barrier_soaked(pawn.slot, index, absorbed)


## A Contact Barrier's wall broke under fire. Every peer drops its mirror, so nobody keeps
## walking into a wall the authority has already taken down.
func barrier_broken(pawn: Pawn) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	_free_barrier_props(pawn)
	if Net.online and multiplayer.is_server():
		Net.send_barrier_gone(pawn.slot)


func apply_remote_barrier_gone(slot: int) -> void:
	var p := pawn_by_slot(slot)
	if p != null:
		_free_barrier_props(p)


func apply_remote_barrier_soaked(slot: int, index: int, absorbed: float) -> void:
	var p := pawn_by_slot(slot)
	if p != null and p.abilities != null:
		p.abilities.credit_barrier(absorbed, index)


## Frees the Contact Barrier walls one pawn raised. Every peer owns a mirror of the same wall,
## so each peer clears its own; an ultimate's panels carry no owner and stay untouched.
func _free_barrier_props(pawn: Pawn) -> void:
	if pawn == null or not is_instance_valid(pawn):
		return
	for raw in get_tree().get_nodes_in_group("barrier"):
		var body := raw as AbilityFx.BarrierBody
		if body == null or not is_instance_valid(body) or body.is_queued_for_deletion():
			continue
		if body.owner_pawn == pawn:
			body.queue_free()


## Static Blink's corridor: every enemy whose chest lies close to the travelled line takes
## the hit, once, in the order they stood in it.
func _resolve_blink(attacker: Pawn, from: Vector3, to: Vector3, damage: float) -> void:
	var segment := to - from
	segment.y = 0.0
	var length := segment.length()
	if length < 0.2:
		return
	var flat := segment / length
	for raw in all_pawns():
		var p := raw as Pawn
		if p.team == attacker.team or not p.is_alive:
			continue
		var chest := p.get_chest_position()
		var t := (chest - from).dot(flat)
		if t < 0.0 or t > length:
			continue
		var closest := from + flat * t
		closest.y = chest.y
		if closest.distance_to(chest) > Abilities.BLINK_CORRIDOR:
			continue
		_apply_damage(attacker, p, damage, false, chest)
	AbilityFx.spawn_beam(attacker, from, to, Color(0.6, 0.85, 1.0), 0.12)


## One tick of a blight pool. The per-victim timestamp keeps overlapping pools from
## stacking into a damage hose.
func request_zone_tick(attacker: Pawn, center: Vector3, radius: float, damage: float) -> void:
	if attacker == null:
		return
	if Net.online and not multiplayer.is_server():
		return
	var now := Time.get_ticks_msec() / 1000.0
	for raw in all_pawns():
		var p := raw as Pawn
		if p.team == attacker.team or not p.is_alive:
			continue
		if p.global_position.distance_to(center) > radius:
			continue
		if now < p.blight_tick_until:
			continue
		p.blight_tick_until = now + 0.5
		_apply_damage(attacker, p, damage, false, p.get_chest_position())


## Heals are authoritative: the beam asks, the server mends, every peer is told.
func request_heal(healer: Pawn, target: Pawn, amount: float) -> void:
	if healer == null or target == null or amount <= 0.0:
		return
	if Net.online and not multiplayer.is_server():
		Net.send_heal_direct(healer.slot, target.slot, amount)
		return
	_apply_heal_amount(healer, target, amount)


## A heal a client asked for. The amount is the healer's own prediction, so it is capped and
## charged against that healer's budget: a real beam can sustain about 55 hp/s, and nothing a
## client sends can beat that or farm its ultimate meter faster than the beam allows.
func resolve_remote_heal_direct(healer_slot: int, target_slot: int, amount: float, sender_peer: int) -> void:
	if not multiplayer.is_server():
		return
	if phase != Phase.LIVE:
		return
	var h := pawn_by_slot(healer_slot)
	var t := pawn_by_slot(target_slot)
	if h == null or t == null:
		return
	if sender_peer != 1 and h.peer_id != sender_peer:
		return
	if h.global_position.distance_to(t.global_position) > 30.0:
		return
	var wanted := clampf(amount, 0.0, HEAL_BUDGET_BURST)
	if not _take_heal_credit(h.slot, wanted):
		return
	_apply_heal_amount(h, t, wanted)


## Spends from a healer's healing credit. The bucket starts full, refills at the design's own
## throughput and never holds more than one burst, so a burst heal such as a Quick Med still
## lands while a spam loop is cut to the honest rate.
func _take_heal_credit(slot: int, amount: float) -> bool:
	if amount <= 0.0:
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var entry: Dictionary = _heal_credit.get(slot, {"credit": HEAL_BUDGET_BURST, "at": now})
	var credit := minf(HEAL_BUDGET_BURST, float(entry["credit"]) + (now - float(entry["at"])) * HEAL_BUDGET_RATE)
	if credit + 0.001 < amount:
		_heal_credit[slot] = {"credit": credit, "at": now}
		return false
	_heal_credit[slot] = {"credit": credit - amount, "at": now}
	return true


func _apply_heal_amount(healer: Pawn, target: Pawn, amount: float) -> void:
	if healer == null or target == null or not target.is_alive:
		return
	if target.team != healer.team:
		return
	var healed := target.heal(amount)
	if healed <= 0.0:
		return
	if healer.ultimate != null:
		healer.ultimate.add_damage(healed)
	# No toast here: the med beam mends four times a second and would flood the feed.
	if Net.online and multiplayer.is_server():
		Net.send_heal(target.slot, healed)


## Temporary armour the authority grants (Adrenaline, a supply pod). It is granted here and
## mirrored to every peer, never predicted by the caster: the pool that absorbs the next hit
## is the same pool everywhere, so a client cannot die with its bar still showing health.
func grant_bonus(pawn: Pawn, amount: float, duration: float) -> void:
	if pawn == null or not is_instance_valid(pawn) or not pawn.is_alive or amount <= 0.0:
		return
	pawn.health.add_bonus(amount, duration)
	if Net.online and multiplayer.is_server():
		Net.send_bonus(pawn.slot, amount, duration)


## A resupply the authority granted (the supply pod): a body it fed has a full fire budget
## again, exactly as the fair client's own copy has a full reserve. Nothing is mirrored: ammo
## is drawn only on the shooter's screen, so there is nothing for another peer to show.
func grant_ammo(pawn: Pawn) -> void:
	if pawn == null or not is_instance_valid(pawn) or not pawn.is_alive:
		return
	_shot_budget[pawn.slot] = {"rounds": _shot_capacity(pawn), "at": Time.get_ticks_msec() / 1000.0}


func apply_remote_bonus(slot: int, amount: float, duration: float) -> void:
	if multiplayer.is_server():
		return
	var p := pawn_by_slot(slot)
	if p != null and p.is_alive:
		p.health.add_bonus(amount, duration)


## Mirrors a channelled beam segment on every viewer. Short segments at a few hertz read
## as one continuous beam because each fades for longer than the gap between them.
func apply_remote_beam(slot: int, from: Vector3, to: Vector3) -> void:
	var p := pawn_by_slot(slot)
	if p != null:
		AbilityFx.spawn_beam(p, from, to, Color(0.35, 1.0, 0.7), 0.05)


func _spawn_blight_zone(attacker: Pawn, pos: Vector3) -> void:
	if attacker == null or attacker.abilities == null:
		return
	var g: GadgetDef = attacker.abilities.blight_def()
	if g == null:
		return
	spawn_ability_fx(attacker, "blight", pos, g.radius, g.duration, g.amount, 0.0, true)


# --- spectating -------------------------------------------------------------

func enter_spectate() -> void:
	_ensure_spectator()
	Events.hud_toast.emit("Eliminated — spectating squad")


func _ensure_spectator() -> void:
	if world == null:
		return
	if spectator == null or not is_instance_valid(spectator):
		spectator = Camera3D.new()
		spectator.name = "SpectatorCamera"
		spectator.fov = Settings.fov_base
		spectator.far = 300.0
		world.add_child(spectator)
	spectate_target = _next_spectate_target()
	if local_pawn != null:
		local_pawn.set_camera_active(false)
	spectator.current = true
	Settings.release_mouse()


func _next_spectate_target() -> Pawn:
	var candidates: Array = []
	for p in all_pawns():
		if p.is_alive and (local_pawn == null or p.team == local_pawn.team) and not p.is_local:
			candidates.append(p)
	if candidates.is_empty():
		for p in all_pawns():
			if p.is_alive:
				candidates.append(p)
	if candidates.is_empty():
		return null
	var idx := 0
	if spectate_target != null:
		idx = (candidates.find(spectate_target) + 1) % candidates.size()
	return candidates[idx]


func cycle_spectate() -> void:
	if spectator == null:
		return
	spectate_target = _next_spectate_target()


func _update_spectator(delta: float) -> void:
	if spectator == null or not is_instance_valid(spectator) or not spectator.current:
		return
	if spectate_target == null or not is_instance_valid(spectate_target) or not spectate_target.is_alive:
		spectate_target = _next_spectate_target()
	if spectate_target == null:
		return
	var eye := spectate_target.get_eye_position()
	var back := -spectate_target.get_aim_direction() * 3.2 + Vector3.UP * 0.7
	var desired := eye + back
	spectator.global_position = spectator.global_position.lerp(desired, clampf(delta * 6.0, 0.0, 1.0))
	var look_at_point := eye + spectate_target.get_aim_direction() * 14.0
	if spectator.global_position.distance_to(look_at_point) > 0.5:
		spectator.look_at(look_at_point, Vector3.UP)


# --- health pickups ----------------------------------------------------------

func health_pickups() -> Array:
	if map != null and is_instance_valid(map):
		return map.health_pickups()
	return []


func reset_health_pickups() -> void:
	for pack in health_pickups():
		pack.set_available(true)


func _health_pickup(index: int) -> HealthPickup:
	for pack in health_pickups():
		if pack.index == index:
			return pack
	return null


func _public_pickups() -> Array:
	var out: Array = []
	for pack in health_pickups():
		out.append(pack.available)
	return out


func _pawn_for_peer(peer: int) -> Pawn:
	for p in all_pawns():
		if p.peer_id == peer and not p.is_bot:
			return p
	return null


## Server-only: a client found a pack under its pawn. Validate ownership and
## proximity against the server copy, then consume it authoritatively.
func resolve_health_pickup(index: int, sender_peer: int) -> void:
	if not multiplayer.is_server():
		return
	var pack := _health_pickup(index)
	if pack == null or not pack.available:
		return
	var p := _pawn_for_peer(sender_peer)
	if p == null or not p.is_alive:
		return
	if p.global_position.distance_to(pack.global_position) > HealthPickup.PICK_RANGE:
		return
	pack.consume(p)


# --- network glue -----------------------------------------------------------

func _public_roster() -> Array:
	var out: Array = []
	for entry in roster:
		var p := pawn_by_slot(int(entry["slot"]))
		var stats := slot_stats(int(entry["slot"]))
		out.append({
			"ult": p.ultimate.charge_ratio() if p != null and p.ultimate != null else 0.0,
			"slot": int(entry["slot"]),
			"team": int(entry["team"]),
			"peer_id": int(entry.get("pending_peer", 0)) if int(entry.get("pending_peer", 0)) != 0 else int(entry["peer_id"]),
			"is_bot": bool(entry["is_bot"]) and int(entry.get("pending_peer", 0)) == 0,
			"name": str(entry["name"]),
			"class_id": str(entry.get("class_id", "ranger")),
			"kills": int(stats["kills"]),
			"deaths": int(stats["deaths"]),
			"damage": float(stats["damage"]),
		})
	return out


func push_match_state() -> void:
	if not Net.online or not multiplayer.is_server():
		return
	Net.send_match_state({
		"phase": phase,
		"map": map_id,
		"time": phase_time,
		"round": round_index,
		"scores": scores.duplicate(),
		"winner": last_round_winner,
		"reason": last_round_reason,
		"match_winner": match_winner,
		"history": round_history.duplicate(true),
		"roster": _public_roster(),
		"pickups": _public_pickups(),
	})


func apply_remote_state(state: Dictionary) -> void:
	phase = int(state.get("phase", Phase.LOADOUT))
	phase_time = float(state.get("time", 0.0))
	round_index = int(state.get("round", 0))
	scores = (state.get("scores", [0, 0]) as Array).duplicate()
	last_round_winner = int(state.get("winner", -1))
	last_round_reason = str(state.get("reason", ""))
	match_winner = int(state.get("match_winner", -1))
	round_history = (state.get("history", []) as Array).duplicate(true)
	var remote_map := str(state.get("map", map_id))
	roster.clear()
	_synced_stats.clear()
	for r in state.get("roster", []):
		roster.append({
			"slot": int(r.get("slot", 0)),
			"team": int(r.get("team", 0)),
			"peer_id": int(r.get("peer_id", 1)),
			"is_bot": bool(r.get("is_bot", true)),
			"pending_peer": 0,
			"name": str(r.get("name", "Operator")),
			"class_id": str(r.get("class_id", "ranger")),
			"loadout": Db.default_loadout(str(r.get("class_id", "ranger"))),
			"pending_loadout": null,
		})
		_synced_stats[int(r.get("slot", 0))] = {
			"kills": int(r.get("kills", 0)),
			"deaths": int(r.get("deaths", 0)),
			"damage": float(r.get("damage", 0.0)),
		}
		var synced := pawn_by_slot(int(r.get("slot", 0)))
		if synced != null and synced.ultimate != null:
			synced.ultimate.sync_charge(float(r.get("ult", 0.0)), round_index)
	var pickup_states: Array = state.get("pickups", [])
	var packs := health_pickups()
	for i in mini(pickup_states.size(), packs.size()):
		(packs[i] as HealthPickup).set_available(bool(pickup_states[i]))
	if mode == null:
		mode = Db.mode("elimination")
	# A client follows the host's arena. Only safe in LOADOUT: the spawn payload for a round
	# is built after this state, so the world is rebuilt before any pawn lands on it.
	if Net.online and not multiplayer.is_server() and follows_map(remote_map, phase):
		map_id = remote_map
		Events.map_requested.emit(remote_map)
	# The host's state is the client's only phase source, so its camera and its HUD have to
	# hear about the change here. They used to sit after the return in `follows_map`, which
	# no code could reach.
	Events.phase_changed.emit(phase, phase_time)
	_update_cameras()


## Whether a client should rebuild its world for the host's arena: a different, shipped map,
## received before the round's spawn payload. Split out so the rule is testable without a peer.
func follows_map(remote_map: String, at_phase: int) -> bool:
	if remote_map == "" or remote_map == map_id:
		return false
	if at_phase != Phase.LOADOUT:
		return false
	var entry := MapCatalog.get_map(remote_map)
	return not entry.is_empty() and str(entry.get("status", "")) == "shipped"


func apply_remote_spawns(payload: Array) -> void:
	_instantiate_payload(payload)


func apply_remote_despawn() -> void:
	_despawn_all()


func apply_remote_pawn_state(slot: int, pos: Vector3, yaw: float, pitch: float) -> void:
	var p := pawn_by_slot(slot)
	if p == null or p.is_controlled_here():
		return
	p.apply_net_state(pos, yaw, pitch)


func recent_kills() -> Array:
	return _feed_log.duplicate()
