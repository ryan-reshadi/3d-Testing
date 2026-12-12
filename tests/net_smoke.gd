extends Node
## Two-process handshake, combat and health-pickup test, run as a scene so autoloads resolve.
##   godot --headless --path . res://tests/net_smoke.tscn -- --server
##   godot --headless --path . res://tests/net_smoke.tscn -- --client
## Prints NET_OK / NET_FAIL and exits non-zero on failure.

const PORT := 7788
const PICKUP_DAMAGE := 20.0
## How many trigger pulls the honest client fires in the shot stage, and from how far.
const SHOT_PULLS := 3
const SHOT_RANGE := 6.0
## How long the paint a forged reveal asks for would last if the client could grant it.
const REVEAL_SECONDS := 30.0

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
	# The combat stage fires the knife and casts Adrenaline from the real client. A class
	# carries only two of its ability pool, so both processes play a ranger with exactly those
	# two equipped, which leaves the client's slots as [Adrenaline, knife, Quick Med].
	Game.local_loadout = Db.default_loadout("ranger")
	Game.local_loadout.ability_ids = ["adrenaline", "knife"]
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
	if not await _server_combat_flow():
		return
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
	if not await _client_combat_flow(pawn):
		return
	if not await _client_report_flow():
		return
	# Stay connected until the server has run its matching range assertion.
	await _wait(2.0)
	_finish(true)


# --- knife and Adrenaline over the wire --------------------------------------

## The two remote combat paths, driven by the real client. A hit names its cause and the
## authority prices it from the attacker's definitions; a temporary armour buff is granted by
## the authority and mirrored. Both peers assert the same numbers, so the paths are proven
## over the wire and not only inside one process.
func _server_combat_flow() -> bool:
	var attacker := _remote_human_pawn()
	if attacker == null:
		_fail("no remote human pawn for the combat stage")
		return false
	var knife: GadgetDef = Db.gadget("knife")
	var adrenaline: GadgetDef = Db.gadget("adrenaline")
	if knife == null or adrenaline == null:
		_fail("the knife or the Adrenaline definition is missing")
		return false
	var before: Dictionary = {}
	for p in Game.all_pawns():
		if p.team != attacker.team:
			before[p.slot] = p.health.total()

	# The client asks for a knife hit; the number the authority takes must be the gadget's.
	if not await _wait_until(func() -> bool: return _dropped_slot(before) >= 0, 45.0):
		_fail("the client's knife never landed on the server")
		return false
	var hit_slot := _dropped_slot(before)
	var victim := Game.pawn_by_slot(hit_slot)
	if victim == null:
		_fail("the knife hit a slot with no pawn (slot=%d)" % hit_slot)
		return false
	var dealt := float(before[hit_slot]) - victim.health.total()
	var want := minf(knife.power, float(before[hit_slot]))
	if absf(dealt - want) > 0.5:
		_fail("the server took %.1f from a knife, expected %.1f" % [dealt, want])
		return false
	# One body only: a knife is a single ray, so a second victim would be a bad request.
	for slot in before.keys():
		var p := Game.pawn_by_slot(int(slot))
		if p != null and int(slot) != hit_slot and float(before[slot]) - p.health.total() > 0.5:
			_fail("a second body (slot %d) lost health to one knife" % int(slot))
			return false
	if not victim.is_marked():
		_fail("the authority did not mark the body its knife hit")
		return false
	var knife_index := _ability_index(attacker, "knife")
	if knife_index < 0 or attacker.abilities.cooldown_left(knife_index) <= 0.0:
		_fail("the authority did not spend the attacker's knife slot")
		return false
	print("SERVER_KNIFE_HIT attacker=%d target=%d dealt=%.1f expected=%.1f marked=true cooldown=%.1f" % [
		attacker.slot, hit_slot, dealt, want, attacker.abilities.cooldown_left(knife_index),
	])

	# Adrenaline: the server grants the pool and mirrors it, so both bars read the same.
	if not await _wait_until(func() -> bool: return attacker.health.bonus > 0.5, 45.0):
		_fail("the client's Adrenaline never reached the server")
		return false
	var want_bonus := minf(adrenaline.power, attacker.health.bonus_cap)
	if not is_equal_approx(attacker.health.bonus, want_bonus):
		_fail("server armour is %.1f, expected %.1f" % [attacker.health.bonus, want_bonus])
		return false
	print("SERVER_ADRENALINE_GRANTED slot=%d bonus=%.1f expected=%.1f hp=%.1f" % [
		attacker.slot, attacker.health.bonus, want_bonus, attacker.health.hp,
	])
	if not await _server_shot_flow():
		return false
	print("SERVER_COMBAT_CHECKS_OK")
	return true


## The honest client's bullets. A fair trigger pull must land the weapon's own damage: the
## authority keeps a fire budget instead of a magazine, so a budget that refused a real shot
## would show up here as missing health. The client fires SHOT_PULLS rolls at one enemy.
func _server_shot_flow() -> bool:
	var attacker := _remote_human_pawn()
	if attacker == null:
		_fail("no remote human pawn for the shot stage")
		return false
	if attacker.stats == null:
		_fail("the shooting pawn has no active weapon on the server")
		return false
	var before: Dictionary = {}
	for p in Game.all_pawns():
		if p.team != attacker.team:
			before[p.slot] = p.health.total()
	if not await _wait_until(func() -> bool: return _dropped_slot(before) >= 0, 45.0):
		_fail("the client's shots never landed on the server")
		return false
	var hit_slot := _dropped_slot(before)
	var victim := Game.pawn_by_slot(hit_slot)
	if victim == null:
		_fail("a shot hit a slot with no pawn (slot=%d)" % hit_slot)
		return false
	# The weapon is a one-pellet gun inside its flat range, so each pull is worth its damage.
	var each := attacker.stats.damage_at(attacker.get_eye_position().distance_to(victim.get_chest_position()))
	var want := each * float(SHOT_PULLS)
	# Wait for the whole burst before reading the total: the pulls arrive a few frames apart.
	await _wait_until(func() -> bool: return float(before[hit_slot]) - victim.health.total() >= want - 0.5, 30.0)
	var dealt := float(before[hit_slot]) - victim.health.total()
	if dealt < want - 0.5:
		_fail("the server took %.1f from %d shots, expected %.1f (a shot was refused)" % [dealt, SHOT_PULLS, want])
		return false
	# A headshot is worth more, so the ceiling allows for one; extra shots are still refused.
	var ceiling := want * maxf(1.0, attacker.stats.headshot_mult) + 0.5
	if dealt > ceiling:
		_fail("the server took %.1f from %d shots, more than %.1f" % [dealt, SHOT_PULLS, ceiling])
		return false
	for slot in before.keys():
		var p := Game.pawn_by_slot(int(slot))
		if p != null and int(slot) != hit_slot and float(before[slot]) - p.health.total() > 0.5:
			_fail("a second body (slot %d) lost health to shots aimed at one enemy" % int(slot))
			return false
	if not victim.is_alive:
		_fail("the client's shots killed a body the stage still has to read")
		return false
	print("SERVER_SHOTS_LANDED attacker=%d target=%d pulls=%d dealt=%.1f expected=%.1f hp=%.1f" % [
		attacker.slot, hit_slot, SHOT_PULLS, dealt, want, victim.health.hp,
	])
	return true


func _client_combat_flow(pawn: Pawn) -> bool:
	var foe := _pick_alive(1 - pawn.team)
	if foe == null:
		_fail("no live enemy pawn for the combat stage")
		return false
	var knife_index := _ability_index(pawn, "knife")
	var adrenaline_index := _ability_index(pawn, "adrenaline")
	if knife_index < 0 or adrenaline_index < 0:
		_fail("the client's kit has no knife or no Adrenaline (knife=%d adrenaline=%d)" % [knife_index, adrenaline_index])
		return false
	var knife: GadgetDef = pawn.abilities.slot(knife_index)
	var adrenaline: GadgetDef = pawn.abilities.slot(adrenaline_index)
	print("CLIENT_COMBAT_KIT class=%s knife=%d adrenaline=%d target=%d" % [
		pawn.loadout.class_id, knife_index, adrenaline_index, foe.slot,
	])
	if not await _throw_knife_at(pawn, foe, knife_index, knife):
		return false
	if not await _cast_adrenaline(pawn, adrenaline_index, adrenaline):
		return false
	if not await _shoot_at(pawn, foe):
		return false
	if not await _refuse_own_reveal(pawn):
		return false
	print("CLIENT_COMBAT_CHECKS_OK")
	return true


## Throws the kit's knife at `foe` the way a player does: stand on clear ground, face the body,
## use the slot. The client only asks, so what it reads back is the damage the authority
## resolved and mirrored onto its own copy of the target.
func _throw_knife_at(pawn: Pawn, foe: Pawn, index: int, knife: GadgetDef) -> bool:
	var before := foe.health.total()
	for attempt in 6:
		if not await _stand_for_knife(pawn, foe):
			continue
		# A throw that hits nothing still spends the slot on this peer, so hand it back for
		# the next try. A miss is never sent: only a real ray hit becomes a damage request.
		pawn.abilities.cooldowns[index] = 0.0
		if not pawn.abilities.use(index):
			continue
		if await _wait_until(func() -> bool: return foe.health.total() < before - 0.5, 4.0):
			var dealt := before - foe.health.total()
			var want := minf(knife.power, before)
			if absf(dealt - want) > 0.5:
				_fail("the client's mirror took %.1f from the knife, expected %.1f" % [dealt, want])
				return false
			print("CLIENT_KNIFE_HIT slot=%d target=%d dealt=%.1f expected=%.1f hp=%.1f" % [
				pawn.slot, foe.slot, dealt, want, foe.health.hp,
			])
			# The mark's paint is granted by the host with the hit and mirrored. This peer
			# cannot reveal anything itself, so a painted body here came over the wire.
			if not await _wait_until(func() -> bool: return foe.is_revealed_to(pawn.team), 3.0):
				_fail("the authority's knife paint never reached the client")
				return false
			print("CLIENT_KNIFE_PAINTED target=%d painted=true" % foe.slot)
			return true
	_fail("the client's knife never damaged the target on its own mirror")
	return false


## Fires the kit's gun at `foe` the way a player does: stand on clear ground, aim at the chest,
## pull the trigger. Nothing is predicted here, so the drop this peer reads after each pull is
## the damage the authority resolved and mirrored. The host keeps a fire budget instead of a
## magazine, so a pull it refused would land as a timeout in this loop.
func _shoot_at(pawn: Pawn, foe: Pawn) -> bool:
	var gun := pawn.weapon
	if gun == null or gun.stats == null:
		_fail("the client has no weapon to fire")
		return false
	if not await _stand_for_shots(pawn, foe):
		_fail("the client found no clear line to fire from")
		return false
	var each := gun.stats.damage_at(pawn.get_eye_position().distance_to(foe.get_chest_position()))
	var dealt := 0.0
	for pull in SHOT_PULLS:
		var before := foe.health.total()
		# The stage does not run in real time, so hand the weapon its cycle back first.
		gun.cooldown = 0.0
		gun.try_fire()
		if not await _wait_until(func() -> bool: return foe.health.total() < before - 0.5, 5.0):
			_fail("the authority did not accept shot %d of %d" % [pull + 1, SHOT_PULLS])
			return false
		var hit := before - foe.health.total()
		# One pellet, inside the weapon's flat range: a pull is worth exactly its damage.
		if absf(hit - each) > 0.5:
			_fail("shot %d took %.1f, expected %.1f" % [pull + 1, hit, each])
			return false
		dealt += hit
	await _wait(0.5)
	print("CLIENT_SHOTS_LANDED slot=%d target=%d pulls=%d dealt=%.1f each=%.1f hp=%.1f" % [
		pawn.slot, foe.slot, SHOT_PULLS, dealt, each, foe.health.hp,
	])
	return true


## A paint is information, so only the host grants one. This asks for a reveal the way a
## modified client would, by calling the reveal itself, and asserts it paints nothing.
## Nothing is sent either, so a peer cannot make anyone else see it.
func _refuse_own_reveal(pawn: Pawn) -> bool:
	var cheat: Pawn = null
	for p in Game.all_pawns():
		if p.team != pawn.team and p.is_alive and not p.is_revealed_to(pawn.team):
			cheat = p
			break
	if cheat == null:
		_fail("no unpainted enemy to test the client's own reveal with")
		return false
	Game.reveal_enemy(pawn.team, cheat, REVEAL_SECONDS)
	await get_tree().process_frame
	await get_tree().process_frame
	if cheat.is_revealed_to(pawn.team):
		_fail("a client painted an enemy by itself (slot=%d)" % cheat.slot)
		return false
	print("CLIENT_REVEAL_REFUSED slot=%d target=%d painted=false seconds=%.1f" % [
		pawn.slot, cheat.slot, REVEAL_SECONDS,
	])
	return true


## Walks this pawn onto clear ground at the shot range and aims it at the target's chest. The
## authority traces the shot from the origin this pawn reports, so the move has to cross the
## wire before the trigger is pulled.
func _stand_for_shots(pawn: Pawn, foe: Pawn) -> bool:
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var at := foe.global_position + Vector3(cos(angle), 0.0, sin(angle)) * SHOT_RANGE
		if not _knife_line_clear(pawn, at, foe):
			continue
		pawn.global_position = at
		pawn.velocity = Vector3.ZERO
		var to := foe.get_chest_position() - (at + Vector3.UP * Pawn.EYE_STAND)
		pawn.yaw = atan2(-to.x, -to.z)
		pawn.rotation.y = pawn.yaw
		# The camera hangs off the head, so the pitch the shot follows is the head's.
		pawn.pitch = atan2(to.y, Vector2(to.x, to.z).length())
		if pawn.head != null:
			pawn.head.rotation.x = pawn.pitch
		await get_tree().physics_frame
		await _wait(1.5)
		return true
	return false


## Walks this pawn onto clear ground inside the knife's reach and faces it at the target. The
## authority re-traces the line from the position this pawn reports, so the move has to cross
## the wire before the throw.
func _stand_for_knife(pawn: Pawn, foe: Pawn) -> bool:
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var at := foe.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 4.0
		if not _knife_line_clear(pawn, at, foe):
			continue
		pawn.global_position = at
		pawn.velocity = Vector3.ZERO
		var to := foe.global_position - at
		pawn.yaw = atan2(-to.x, -to.z)
		pawn.pitch = 0.0
		pawn.rotation.y = pawn.yaw
		await get_tree().physics_frame
		# The host interpolates this pawn toward the position it was sent, so give it time to
		# arrive before the knife trace runs from there.
		await _wait(1.2)
		return true
	return false


## A spot that can see the target: no other body on it, and no wall on the eye-to-chest line.
## Traced on the client, which is the same line the throw itself will trace.
func _knife_line_clear(pawn: Pawn, at: Vector3, foe: Pawn) -> bool:
	for p in Game.all_pawns():
		if p == pawn or p == foe:
			continue
		if p.global_position.distance_to(at) < 2.0:
			return false
	var space := pawn.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		at + Vector3.UP * Pawn.EYE_STAND, foe.get_chest_position(), Kit.AIM_MASK, [pawn.get_rid()]
	)
	var hit := space.intersect_ray(q)
	return not hit.is_empty() and hit.get("collider") == foe


## Casts Adrenaline through the real request path and reads the pool the authority mirrored.
## This peer grants nothing itself, so armour that arrives here came over the wire.
func _cast_adrenaline(pawn: Pawn, index: int, g: GadgetDef) -> bool:
	var before := pawn.health.bonus
	if not pawn.abilities.use(index):
		_fail("the client could not cast Adrenaline")
		return false
	if not await _wait_until(func() -> bool: return pawn.health.bonus > before + 0.5, 15.0):
		_fail("the client never received the Adrenaline armour it asked for")
		return false
	var want := minf(g.power, pawn.health.bonus_cap)
	if not is_equal_approx(pawn.health.bonus, want):
		_fail("client armour is %.1f, expected %.1f" % [pawn.health.bonus, want])
		return false
	print("CLIENT_ADRENALINE_MIRRORED slot=%d bonus=%.1f expected=%.1f hp=%.1f" % [
		pawn.slot, pawn.health.bonus, want, pawn.health.hp,
	])
	return true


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



## The index of one of a pawn's ability slots by its kind, or -1 when it carries none.
func _ability_index(pawn: Pawn, kind: String) -> int:
	if pawn == null or pawn.abilities == null:
		return -1
	for i in pawn.abilities.slots.size():
		var g: GadgetDef = pawn.abilities.slot(i)
		if g != null and g.kind == kind:
			return i
	return -1


## The first live body on `team`. A dead pawn is not a knife target.
func _pick_alive(team: int) -> Pawn:
	for p in Game.all_pawns():
		if p.team == team and p.is_alive:
			return p
	return null


## The slot of the one body that lost health since `before`, or -1.
func _dropped_slot(before: Dictionary) -> int:
	for slot in before.keys():
		var p := Game.pawn_by_slot(int(slot))
		if p != null and float(before[slot]) - p.health.total() > 0.5:
			return int(slot)
	return -1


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
