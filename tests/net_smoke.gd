extends Node
## Two-process handshake and health-pickup test, run as a scene so autoloads resolve.
##   godot --headless --path . res://tests/net_smoke.tscn -- --server
##   godot --headless --path . res://tests/net_smoke.tscn -- --client
## Prints NET_OK / NET_FAIL and exits non-zero on failure.

const PORT := 7788
const PICKUP_DAMAGE := 20.0

var _is_server := false
var _map: Foundry
## Weapon index each pawn was spawned with, recorded on the server as the pawns appear.
## The client starts asking for its swap as soon as it is live, so "started on the
## primary" cannot be read back later: the request can land first and make the check
## fail on timing rather than on behaviour.
var _spawn_index: Dictionary = {}


func _ready() -> void:
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	# The report stage ends a match and awards XP, so a smoke run gets a scratch profile.
	Profile.use_scratch("user://profile_net_smoke.json")
	_is_server = "--server" in args
	var host := Node3D.new()
	add_child(host)
	_map = Foundry.new()
	host.add_child(_map)
	_map.build()
	if not _check_pack_nodes():
		return
	var pawns := Node3D.new()
	host.add_child(pawns)
	var effects := Node3D.new()
	host.add_child(effects)
	Game.attach_world(host, pawns, effects, _map)

	if _is_server:
		Events.pawn_spawned.connect(_on_pawn_spawned)
		var err := Game.host_match(PORT)
		if err != OK:
			_fail("host failed: %s" % error_string(err))
			return
		print("SERVER_READY")
	else:
		var err := Game.join_match("127.0.0.1", PORT)
		if err != OK:
			_fail("join failed: %s" % error_string(err))
			return
		print("CLIENT_CONNECTING")

	if not await _reach_live(45.0):
		return

	if _is_server:
		if not await _server_ping_flow():
			return
		await _server_pickup_flow()
	else:
		if not await _client_ping_flow():
			return
		await _client_pickup_flow()


## The map must have built every pack node, with its procedural visual, on both
## processes: this is the only check that the pickup scene is buildable.
func _check_pack_nodes() -> bool:
	var packs := _map.health_pickups()
	var expected := Foundry.health_pickup_positions().size()
	if packs.size() != expected:
		_fail("built %d health packs, expected %d" % [packs.size(), expected])
		return false
	for i in packs.size():
		var pack := packs[i] as HealthPickup
		if pack == null or not pack.is_inside_tree():
			_fail("health pack %d is not a live node" % i)
			return false
		var visual := pack.get_node_or_null("Visual")
		if visual == null or visual.get_child_count() < 3:
			_fail("health pack %d visual did not build" % i)
			return false
	print("PACK_NODE_OK role=%s count=%d" % ["server" if _is_server else "client", packs.size()])
	return true


func _reach_live(timeout: float) -> bool:
	var handshaked := false
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if _is_server:
			if not handshaked and multiplayer.get_peers().size() > 0 and _has_remote_human():
				handshaked = true
				print("SERVER_SAW_CLIENT peers=%d roster=%d" % [multiplayer.get_peers().size(), Game.roster.size()])
				# Nobody is at a keyboard in a headless test, so the host deploys the round.
				Game.request_deploy(Game.local_loadout)
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.pawns.size() >= 8:
				print("SERVER_LIVE phase=%s pawns=%d round=%d" % [Game.phase_name(), Game.pawns.size(), Game.round_index])
				return true
		else:
			if not handshaked and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and Game.roster.size() > 0:
				handshaked = true
				print("CLIENT_SYNCED roster=%d phase=%s" % [Game.roster.size(), Game.phase_name()])
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.local_pawn != null and Game.local_pawn.is_alive:
				print("CLIENT_LIVE phase=%s pawns=%d local_hp=%d team=%d" % [Game.phase_name(), Game.pawns.size(), int(Game.local_pawn.health.hp), int(Game.local_pawn.team)])
				return true
	_fail("timed out (server=%s, handshaked=%s, phase=%s, peers=%d, roster=%d, pawns=%d)" % [str(_is_server), str(handshaked), Game.phase_name(), multiplayer.get_peers().size(), Game.roster.size(), Game.pawns.size()])
	return false


# --- server side -------------------------------------------------------------

func _on_pawn_spawned(p: Pawn) -> void:
	_spawn_index[p.slot] = p.active_weapon_index

func _server_pickup_flow() -> void:
	_freeze_bots()
	var victim := _remote_human_pawn()
	if victim == null:
		_fail("no remote human pawn on the server")
		return
	if not await _server_weapon_flow(victim):
		return
	if not await _server_ability_flow():
		return
	var pack := _pack(0)
	if pack == null:
		_fail("pack 0 missing on the server")
		return
	if not pack.available:
		_fail("pack 0 was not available at the start")
		return

	_hurt(victim, PICKUP_DAMAGE)
	var start_hp := victim.health.hp
	var expected := minf(HealthPickup.HEAL_AMOUNT, victim.health.max_hp - start_hp)
	print("SERVER_PICKUP_DAMAGED slot=%d hp=%.1f max=%.1f expected=%.1f" % [victim.slot, start_hp, victim.health.max_hp, expected])

	if not await _wait_until(func() -> bool: return not pack.available, 15.0):
		_fail("the client's pickup request never consumed pack 0")
		return
	var healed := victim.health.hp - start_hp
	if not is_equal_approx(healed, expected):
		_fail("server healed %.1f, expected %.1f" % [healed, expected])
		return
	print("SERVER_PICKUP_CONSUMED pack=0 hp=%.1f healed=%.1f expected=%.1f pack_heal=%.1f available=false" % [victim.health.hp, healed, expected, HealthPickup.HEAL_AMOUNT])

	# The client is still standing on the spent pack. Damage it again after the
	# heal has landed; a second pickup would show up as extra health here.
	await _wait(1.0)
	_hurt(victim, PICKUP_DAMAGE)
	var second_hp := victim.health.hp
	await _wait(1.5)
	if not is_equal_approx(victim.health.hp, second_hp):
		_fail("server health changed while the pack was unavailable (%.1f -> %.1f)" % [second_hp, victim.health.hp])
		return
	if pack.available:
		_fail("pack 0 respawned before its cooldown elapsed")
		return
	print("SERVER_PICKUP_NO_DOUBLE hp=%.1f available=false" % victim.health.hp)

	if not await _wait_until(func() -> bool: return pack.available, HealthPickup.RESPAWN_TIME + 10.0):
		_fail("pack 0 never respawned on the server")
		return
	if not is_equal_approx(victim.health.hp, second_hp):
		_fail("server health changed while waiting for the respawn")
		return
	print("SERVER_PICKUP_RESPAWNED pack=0 available=true hp=%.1f" % victim.health.hp)

	var pack1 := _pack(1)
	if pack1 == null or not pack1.available:
		_fail("pack 1 is not available for the range check")
		return
	var hp_before := victim.health.hp
	await _wait(2.5)
	if not is_equal_approx(victim.health.hp, hp_before):
		_fail("an out-of-range pickup changed server health")
		return
	if not pack1.available:
		_fail("an out-of-range pickup consumed pack 1")
		return
	print("SERVER_PICKUP_REJECTED pack=1 hp=%.1f available=true" % victim.health.hp)
	print("SERVER_PICKUP_CHECKS_OK")
	if not await _server_report_flow():
		return
	# Stay up until the client has run its matching range check. The client sees the match
	# torn down the moment the host leaves and frees every pawn, so quitting first made the
	# client read a freed pawn from inside its own assertions (a load-dependent script error).
	await _wait(3.0)
	_finish(true)


# --- client side -------------------------------------------------------------

func _client_pickup_flow() -> void:
	var pawn := Game.local_pawn
	if pawn == null:
		_fail("client has no local pawn at LIVE")
		return
	if not await _client_weapon_flow(pawn):
		return
	if not await _client_ability_flow(pawn):
		return
	var pack := _pack(0)
	if pack == null:
		_fail("pack 0 missing on the client")
		return

	if not await _wait_until(func() -> bool: return pawn.health.hp < pawn.health.max_hp - 0.5, 10.0):
		_fail("client never received the server's damage")
		return
	var start_hp := pawn.health.hp
	var expected := minf(HealthPickup.HEAL_AMOUNT, pawn.health.max_hp - start_hp)
	print("CLIENT_PICKUP_APPROACH pack=0 start_hp=%.1f expected=%.1f" % [start_hp, expected])
	pawn.global_position = pack.global_position
	pawn.velocity = Vector3.ZERO

	if not await _wait_until(func() -> bool: return pawn.health.hp > start_hp + 0.5, 15.0):
		_fail("client health never rose after overlapping pack 0")
		return
	if not await _wait_until(func() -> bool: return not pack.available, 5.0):
		_fail("client still shows pack 0 available after the heal")
		return
	var healed := pawn.health.hp - start_hp
	if not is_equal_approx(healed, expected):
		_fail("client healed %.1f, expected %.1f" % [healed, expected])
		return
	print("CLIENT_PICKUP_HEAL pack=0 start_hp=%.1f hp=%.1f healed=%.1f expected=%.1f pack_heal=%.1f available=false" % [start_hp, pawn.health.hp, healed, expected, HealthPickup.HEAL_AMOUNT])

	var hp_after := pawn.health.hp
	if not await _wait_until(func() -> bool: return not is_instance_valid(pawn) or pawn.health.hp < hp_after - 0.5, 6.0):
		_fail("client never received the second damage")
		return
	var second_hp := pawn.health.hp
	await _wait(1.5)
	if not is_equal_approx(pawn.health.hp, second_hp):
		_fail("client was healed twice by the same pack (%.1f -> %.1f)" % [second_hp, pawn.health.hp])
		return
	print("CLIENT_PICKUP_NO_DOUBLE hp=%.1f available=false" % pawn.health.hp)

	# Step off so the respawned pack is not immediately re-used by this pawn.
	pawn.global_position = Vector3(0.0, 0.0, 20.0)
	pawn.velocity = Vector3.ZERO
	if not await _wait_until(func() -> bool: return pack.available, HealthPickup.RESPAWN_TIME + 10.0):
		_fail("client never saw pack 0 respawn")
		return
	print("CLIENT_PICKUP_AVAILABLE pack=0 available=true hp=%.1f" % pawn.health.hp)

	var pack1 := _pack(1)
	if pack1 == null or not pack1.available:
		_fail("pack 1 is not available for the range check")
		return
	var hp_before := pawn.health.hp
	for i in 8:
		Net.send_health_pickup(1)
		await _wait(0.25)
	if not is_equal_approx(pawn.health.hp, hp_before):
		_fail("an out-of-range pickup healed the client")
		return
	if not pack1.available:
		_fail("an out-of-range pickup consumed pack 1")
		return
	print("CLIENT_PICKUP_REJECTED pack=1 hp=%.1f available=true" % pawn.health.hp)
	print("CLIENT_PICKUP_CHECKS_OK")
	if not await _client_report_flow():
		return
	# Stay connected until the server has run its matching range assertion.
	await _wait(2.0)
	_finish(true)


# --- match report ------------------------------------------------------------

## The guest's report can only come from the host. This stage banks one round, ends the
## match, and leaves both processes to assert the same totals: the host on its own
## `slot_stats`, the client on what `apply_remote_state` stored.
func _server_report_flow() -> bool:
	var remote := _remote_human_pawn()
	if remote == null:
		_fail("no remote human pawn for the match report stage")
		return false
	# One banked round plus the round in progress, so the totals prove both halves.
	Game.match_stats[remote.slot] = {"kills": 1, "deaths": 0, "damage": 100.0}
	remote.kills = 2
	remote.deaths = 1
	remote.damage_dealt = 200.0
	Game.scores = [4, 1]
	Game.round_history = [{"round": 1, "winner": 0, "reason": "team eliminated"}]
	Game._end_match(0)
	var stats := Game.slot_stats(remote.slot)
	if int(stats["kills"]) != 3 or not is_equal_approx(float(stats["damage"]), 300.0):
		_fail("the host's match totals do not add the banked round (%s)" % str(stats))
		return false
	print("SERVER_REPORT_ENDED scores=%s history=%d remote_kills=%d remote_damage=%d" % [
		str(Game.scores), Game.round_history.size(), int(stats["kills"]), int(stats["damage"]),
	])
	await _wait(6.0)
	return true


func _client_report_flow() -> bool:
	if not await _wait_until(func() -> bool: return Game.phase == Game.Phase.MATCH_END, 12.0):
		_fail("the client never saw MATCH_END (phase=%s)" % Game.phase_name())
		return false
	if Game.scores.size() != 2 or int(Game.scores[0]) != 4 or int(Game.scores[1]) != 1:
		_fail("the scoreline did not cross the wire (%s)" % str(Game.scores))
		return false
	if Game.round_history.size() != 1:
		_fail("the round history did not cross the wire (%s)" % str(Game.round_history))
		return false
	var first: Dictionary = Game.round_history[0]
	if int(first.get("winner", -1)) != 0 or str(first.get("reason", "")) == "":
		_fail("the round history lost its winner or reason (%s)" % str(first))
		return false
	var pawn := Game.local_pawn
	if pawn == null:
		_fail("the client has no pawn for its report line")
		return false
	var mine := Game.slot_stats(pawn.slot)
	if int(mine["kills"]) != 3 or int(mine["deaths"]) != 1 or not is_equal_approx(float(mine["damage"]), 300.0):
		_fail("the client's match total is not the host's (%s)" % str(mine))
		return false
	print("CLIENT_REPORT_STATS slot=%d kills=%d deaths=%d damage=%d history=%d" % [
		pawn.slot, int(mine["kills"]), int(mine["deaths"]), int(mine["damage"]), Game.round_history.size(),
	])
	print("CLIENT_REPORT_CHECKS_OK")
	return true


# --- weapon swap -------------------------------------------------------------

## A swap is only real if it crosses the wire: the server has to accept the owner's
## request, move its own copy of the pawn, and rebroadcast so every client agrees.
func _server_weapon_flow(victim: Pawn) -> bool:
	var start_index: int = int(_spawn_index.get(victim.slot, 0))
	if start_index != 0:
		_fail("the remote pawn did not start on its primary (index=%d)" % start_index)
		return false
	if victim.weapons.size() < 2:
		_fail("the remote pawn carries only %d weapon(s)" % victim.weapons.size())
		return false
	if not await _wait_until(func() -> bool: return victim.active_weapon_index == 1, 30.0):
		_fail("the client's weapon swap never reached the server")
		return false
	if victim.stats != victim.stats_secondary:
		_fail("the server did not switch the pawn's active stats to the secondary")
		return false
	var secondary_ammo := victim.weapon.ammo
	print("SERVER_WEAPON_SWAPPED slot=%d index=1 ammo=%d" % [victim.slot, secondary_ammo])

	# Ownership: a peer that does not control this pawn cannot move it.
	Game.resolve_remote_weapon(9999, victim.slot, 0)
	if victim.active_weapon_index != 1 or victim.stats != victim.stats_secondary:
		_fail("a swap from a peer that does not own the pawn was applied")
		return false
	# Range: the server refuses an index the loadout does not have.
	Game.resolve_remote_weapon(victim.peer_id, victim.slot, 7)
	if victim.active_weapon_index != 1:
		_fail("an out-of-range weapon index was applied")
		return false
	print("SERVER_WEAPON_REJECTED peer=9999 index=1 out_of_range=7")
	return true


func _client_weapon_flow(pawn: Pawn) -> bool:
	if pawn.active_weapon_index != 0:
		_fail("the local pawn did not start on its primary (index=%d)" % pawn.active_weapon_index)
		return false
	# The client predits locally in play; here nothing is drawn until the server's
	# rebroadcast lands, so a settled index proves the round trip. Retried because the
	# request can arrive while the host has not finished deploying.
	print("CLIENT_WEAPON_REQUEST slot=%d index=1" % pawn.slot)
	for attempt in 40:
		Net.send_weapon(pawn.slot, 1)
		if await _wait_until(func() -> bool: return pawn.active_weapon_index == 1, 0.5):
			if pawn.stats != pawn.stats_secondary:
				_fail("the client's active stats did not follow the confirmed swap")
				return false
			print("CLIENT_WEAPON_APPLIED slot=%d index=1 attempt=%d" % [pawn.slot, attempt + 1])
			return true
	_fail("the server never confirmed the weapon swap")
	return false


# --- remote ability trust ----------------------------------------------------

## The prisoner's dilemma the old `_direct` RPC left open: a client could send the deflection
## cause with no pane and no shot and have the authority price it as damage. The client now
## sends it repeatedly, and nothing may change on the server: the authority resolves a real
## deflection where the round lands, never from a request.
func _server_ability_flow() -> bool:
	var before: Dictionary = {}
	for p in Game.all_pawns():
		before[p.slot] = p.health.total()
	await _wait(3.0)
	for slot in before.keys():
		var p := Game.pawn_by_slot(int(slot))
		if p == null or not p.is_alive:
			continue
		if not is_equal_approx(p.health.total(), float(before[slot])):
			_fail("a forged deflection changed slot %d (%.1f -> %.1f)" % [
				int(slot), float(before[slot]), p.health.total()])
			return false
	print("SERVER_FORGED_DEFLECT_REFUSED pawns=%d" % before.size())
	return true


func _client_ability_flow(pawn: Pawn) -> bool:
	var foe := _pick_pawn(1 - pawn.team)
	if foe == null:
		_fail("no enemy pawn for the forged-deflection stage")
		return false
	# Repeated, so at least one request lands after the host's snapshot even when the two
	# processes reach LIVE a little apart.
	for i in 7:
		Net.send_direct(pawn.slot, foe.slot, false, "deflect")
		await _wait(0.3)
	print("CLIENT_FORGED_DEFLECT_SENT target=%d" % foe.slot)
	return true


# --- pings -------------------------------------------------------------------

## A callout is team communication, and a live match is the only place the real path can
## be checked: on the client the marker arrives through `Net._ping_applied`, so what has
## to be asserted is what the client spawned and drew, not what the host sent. The host
## waits for the client's own callout to cross the wire, then places one for each squad.
func _server_ping_flow() -> bool:
	_freeze_bots()
	var caller := _remote_human_pawn()
	if caller == null:
		_fail("no remote human pawn for the ping stage")
		return false
	var own_team := caller.team
	var mate := _pick_pawn(own_team, caller.slot)
	var foe := _pick_pawn(1 - own_team)
	if mate == null or foe == null:
		_fail("a squad has no pawn to call from (own=%d mate=%s foe=%s)" % [own_team, str(mate), str(foe)])
		return false
	if not await _wait_until(func() -> bool: return _ping_of_slot(own_team, caller.slot) != null, 30.0):
		_fail("the client's own callout never reached the host")
		return false
	print("SERVER_PING_CLIENT_CALLOUT team=%d slot=%d" % [own_team, caller.slot])
	if not await _place_callout(own_team, mate):
		_fail("the host could not place a teammate callout")
		return false
	if not await _place_callout(1 - own_team, foe):
		_fail("the host could not place an enemy callout")
		return false
	print("SERVER_PING_PLACED own_team=%d mate=%s enemy_team=%d enemy=%s" % [
		own_team, mate.display_name, 1 - own_team, foe.display_name])
	# Give the client time to receive both broadcasts and run a frame of marker sync.
	await _wait(4.0)
	print("SERVER_PING_CHECKS_OK")
	return true


## Places one callout for `team` from `placer`, moving to another patch of ground if the
## squad already has a marker there (the dedupe rule is shared, not bypassed).
func _place_callout(team: int, placer: Pawn) -> bool:
	var base := placer.global_position
	for i in 10:
		var angle := float(i) * 0.7
		var at := base + Vector3(cos(angle), 0.0, sin(angle)) * (8.0 + float(i) * 4.0)
		if Game.place_ping(team, placer.slot, placer.display_name, at, -1, true):
			return true
		await get_tree().process_frame
	return false


## The client's half: it asks for a callout of its own through the real request path, then
## asserts on the markers the apply RPC actually created. A callout from its own squad is
## on screen and announced; one from the other squad is in the store but never drawn and
## never announced.
func _client_ping_flow() -> bool:
	var pawn := Game.local_pawn
	if pawn == null or not pawn.is_alive:
		_fail("client has no live pawn for the ping stage")
		return false
	var own_team := pawn.team
	if not await _send_own_callout(pawn):
		return false
	print("CLIENT_PING_OWN_CALLOUT team=%d slot=%d" % [own_team, pawn.slot])
	if not await _wait_until(func() -> bool: return _mate_ping(pawn) != null and _enemy_ping(pawn) != null, 30.0):
		_fail("the host's callouts never arrived (mate=%s enemy=%s)" % [str(_mate_ping(pawn)), str(_enemy_ping(pawn))])
		return false
	# A frame of the marker sync, so the visibility read is the drawn state.
	await _wait(0.5)
	var own := _ping_of_slot(own_team, pawn.slot)
	var mate := _mate_ping(pawn)
	var foe := _enemy_ping(pawn)
	if not _check_ping(foe != null, "the enemy callout never reached the client store"):
		return false
	print("CLIENT_PING_STORE own_team=%d total=%d own=%d mate=%d enemy=%d" % [
		own_team, Pings.items.size(), int(own != null), int(mate != null), int(foe != null)])
	if not _check_ping(own != null and own.marker != null and own.marker.visible,
		"the client's own callout is not drawn"):
		return false
	if not _check_ping(mate != null and mate.marker != null and mate.marker.visible,
		"a teammate's callout is not drawn"):
		return false
	print("CLIENT_PING_MATE_VISIBLE team=%d placer=%s" % [mate.team, mate.placer])
	if not _check_ping(foe.marker != null and not foe.marker.visible,
		"the enemy callout's world marker is visible on the client"):
		return false
	print("CLIENT_PING_ENEMY_HIDDEN team=%d placer=%s marker_visible=false" % [foe.team, foe.placer])
	if not _check_ping(Pings.shown_to_local(own) and Pings.shown_to_local(mate) and not Pings.shown_to_local(foe),
		"the viewer-team filter does not agree with the markers"):
		return false
	# The HUD feed: only this squad's callouts, and no announcement of the other squad's.
	var seen := 0
	var foreign := 0
	for ping in Pings.visible_for(own_team):
		seen += 1
		if ping.team != own_team:
			foreign += 1
	if not _check_ping(seen > 0 and foreign == 0,
		"the HUD feed carries %d foreign callout(s)" % foreign):
		return false
	var hud_script: GDScript = load("res://ui/hud.gd")
	if not _check_ping(not hud_script.announces_ping(foe.team, foe.slot, pawn),
		"the HUD announced the enemy squad's callout"):
		return false
	if not _check_ping(hud_script.announces_ping(mate.team, mate.slot, pawn),
		"the HUD did not announce a teammate's callout"):
		return false
	print("CLIENT_PING_HUD feed=%d foreign=0 mate_announced=true enemy_announced=false" % seen)
	print("CLIENT_PING_CHECKS_OK")
	return true


## The client places its own callout the way a player does: it asks, the host decides and
## every peer receives the host's version. Retried on new ground while the squad's dedupe
## rule refuses one patch or the request has not landed yet.
func _send_own_callout(pawn: Pawn) -> bool:
	for attempt in 30:
		var angle := float(attempt) * 0.7
		var at := pawn.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 15.0
		Net.send_ping(pawn.slot, at, -1)
		if await _wait_until(func() -> bool: return _ping_of_slot(pawn.team, pawn.slot) != null, 0.5):
			return true
	_fail("the client's own callout never came back from the host")
	return false


## One assertion of the ping stage. A failure ends the process with the reason, the way
## every other assertion in this harness does.
func _check_ping(ok: bool, what: String) -> bool:
	if not ok:
		_fail(what)
	return ok


func _ping_of_slot(team: int, slot: int) -> Pings.Ping:
	for i in range(Pings.items.size() - 1, -1, -1):
		var ping: Pings.Ping = Pings.items[i]
		if ping.team == team and ping.slot == slot:
			return ping
	return null


func _mate_ping(pawn: Pawn) -> Pings.Ping:
	for i in range(Pings.items.size() - 1, -1, -1):
		var ping: Pings.Ping = Pings.items[i]
		if ping.team == pawn.team and ping.slot != pawn.slot:
			return ping
	return null


func _enemy_ping(pawn: Pawn) -> Pings.Ping:
	for i in range(Pings.items.size() - 1, -1, -1):
		var ping: Pings.Ping = Pings.items[i]
		if ping.team != pawn.team:
			return ping
	return null


# --- helpers -----------------------------------------------------------------

## Bots are server-controlled and would otherwise consume packs or kill the
## stationary test pawn. Freeze their intents for the pickup stages.
func _freeze_bots() -> void:
	for p in Game.all_pawns():
		if p.is_bot:
			p.intent = IntentSource.new()
			p.velocity = Vector3.ZERO
	print("SERVER_BOTS_FROZEN")


func _remote_human_pawn() -> Pawn:
	for p in Game.all_pawns():
		if not p.is_bot and p.peer_id != multiplayer.get_unique_id():
			return p
	return null


## A live body on `team` to call from, preferring one that is alive and skipping `exclude`.
func _pick_pawn(team: int, exclude: int = -1) -> Pawn:
	var fallback: Pawn = null
	for p in Game.all_pawns():
		if p.team != team or p.slot == exclude:
			continue
		if p.is_alive:
			return p
		if fallback == null:
			fallback = p
	return fallback



func _pack(index: int) -> HealthPickup:
	var packs := Game.health_pickups()
	if index < 0 or index >= packs.size():
		return null
	return packs[index] as HealthPickup


func _hurt(pawn: Pawn, amount: float) -> void:
	pawn.take_damage(amount, null)
	Net.send_hurt(pawn.slot, amount, false)


## The pickup flow needs the same pawns for about forty seconds; a round timeout would
## rebuild the world underneath it, so the host holds its clock away from zero.
func _hold_round() -> void:
	if _is_server and Game.is_live():
		Game.phase_time = maxf(Game.phase_time, 45.0)


func _wait(seconds: float) -> void:
	var until := Time.get_ticks_msec() / 1000.0 + seconds
	while Time.get_ticks_msec() / 1000.0 < until:
		_hold_round()
		await get_tree().process_frame


func _wait_until(predicate: Callable, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		_hold_round()
		if bool(predicate.call()):
			return true
		await get_tree().process_frame
	return bool(predicate.call())


func _has_remote_human() -> bool:
	for entry in Game.roster:
		if not bool(entry.get("is_bot", true)):
			if int(entry.get("peer_id", 0)) != multiplayer.get_unique_id():
				return true
	return false


func _fail(reason: String) -> void:
	print("NET_FAIL %s" % reason)
	get_tree().quit(1)


func _finish(ok: bool) -> void:
	print("NET_OK" if ok else "NET_FAIL")
	get_tree().quit(0 if ok else 1)
