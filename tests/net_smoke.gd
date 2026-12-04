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
		await _server_pickup_flow()
	else:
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
	# Stay connected until the server has run its matching range assertion.
	await _wait(2.0)
	_finish(true)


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
