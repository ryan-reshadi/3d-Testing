extends Node
## Two-process proof that a *client* shooter gets hit feedback. Shots fired by a client
## resolve on the host, so the marker and the damage number can only appear if the host's
## confirmation RPC reaches the client that fired and lands on its HUD.
##
##   godot --headless --path . res://tests/net_hit_feedback.tscn -- --server
##   godot --headless --path . res://tests/net_hit_feedback.tscn -- --client
##
## Run both through `bash tests/net_hit_feedback.sh`, which also compares the values the
## host resolved with the text the client displayed. Prints NET_HIT_OK / NET_HIT_FAIL and
## exits non-zero on failure.
##
## Bots are simulated separately by each peer and are not state-synced, so they are pinned
## to their spawn transforms from the deploy freeze on: both copies then agree. The victim
## is never moved — a bot on the host never runs move_and_slide, so moving its node would
## leave its collider behind. Instead the client's own pawn (which is synced) is moved into
## line and fires.

const PORT := 7791
## How far behind the victim the client stands to shoot, inside the victim's spawn bay.
const STAGE_DIST := 3.0

var _is_server := false
var _map: Foundry
var _hud: Control
var _confirms: Array = []
var _server_hits: Array = []
var _target: Pawn
var _shooter: Pawn
var _stage_pos := Vector3.ZERO
var _victim_pos := Vector3.ZERO
var _timeouts := {}
## Spawns this peer applied, by slot. One deploy must add exactly one pawn per slot: a second
## payload would despawn the round and re-create every pawn, so this counts payloads applied.
var _spawn_by_slot := {}
var _spawn_total := 0


func _ready() -> void:
	await get_tree().process_frame
	_is_server = "--server" in OS.get_cmdline_user_args()
	var host := Node3D.new()
	add_child(host)
	_map = Foundry.new()
	host.add_child(_map)
	_map.build()
	var pawns := Node3D.new()
	host.add_child(pawns)
	var effects := Node3D.new()
	host.add_child(effects)
	Game.attach_world(host, pawns, effects, _map)

	Events.pawn_spawned.connect(_on_pawn_spawned)
	Net.status.connect(_on_net_status)
	# A peer leaving mid-run would turn the client's pawn into a bot, which could shoot the
	# staged victim on its own and pass this test while proving nothing: fail loudly instead.
	multiplayer.peer_disconnected.connect(func(id: int) -> void: print("NET_HIT_DROP %s peer=%d" % [
		"server" if _is_server else "client", id]))
	multiplayer.server_disconnected.connect(func() -> void: print("NET_HIT_HOSTGONE %s" % ("server" if _is_server else "client")))
	if _is_server:
		var err := Game.host_match(PORT)
		if err != OK:
			_fail("host failed: %s" % error_string(err))
			return
		print("NET_HIT_SERVER_READY")
	else:
		var err := Game.join_match("127.0.0.1", PORT)
		if err != OK:
			_fail("join failed: %s" % error_string(err))
			return
		print("NET_HIT_CLIENT_CONNECTING")

	if not await _reach_live(45.0):
		return
	if not await _verify_single_spawn():
		return
	if _is_server:
		await _server_flow()
	else:
		await _client_flow()


## Both peers wait for a live round. The host deploys as soon as the client is on the
## roster, exactly as `tests/net_smoke.gd` does: nobody is at a keyboard here.
func _on_net_status(text: String) -> void:
	print("NET_STATUS %s %s" % ["server" if _is_server else "client", text])


func _on_pawn_spawned(pawn: Node) -> void:
	var p := pawn as Pawn
	if p == null:
		return
	_spawn_total += 1
	_spawn_by_slot[p.slot] = int(_spawn_by_slot.get(p.slot, 0)) + 1


## Proves a deploy produced one spawn payload per peer: one pawn per slot, ownership and
## health as the roster describes them, and no further payload afterwards (which would reset
## the effects root under a live round and wipe a damage number or marker).
func _verify_single_spawn() -> bool:
	var who := "server" if _is_server else "client"
	var per_slot: Array = []
	var doubled := 0
	for slot in _spawn_by_slot.keys():
		per_slot.append("%d:%d" % [slot, int(_spawn_by_slot[slot])])
		if int(_spawn_by_slot[slot]) != 1:
			doubled += 1
	per_slot.sort()
	var mismatched := 0
	for p in Game.all_pawns():
		var entry: Dictionary = {}
		for e in Game.roster:
			if int(e["slot"]) == p.slot:
				entry = e
				break
		if entry.is_empty():
			mismatched += 1
			continue
		if bool(entry["is_bot"]) != p.is_bot or int(entry["peer_id"]) != p.peer_id:
			mismatched += 1
		if p.health == null or p.health.total() <= 0.0:
			mismatched += 1
	print("NET_HIT_SPAWNS %s total=%d slots=%d pawns=%d per_slot=%s" % [
		who, _spawn_total, _spawn_by_slot.size(), Game.pawns.size(), ",".join(per_slot)
	])
	print("NET_HIT_SPAWN_STATE %s pawns=%d mismatched=%d" % [who, Game.pawns.size(), mismatched])
	# Anything that resets the effects root has to free this sentinel.
	var sentinel := Label3D.new()
	sentinel.text = "spawn-sentinel"
	Game.effects_root.add_child(sentinel)
	var before := _spawn_total
	await _wait(1.0)
	var survived := is_instance_valid(sentinel) and sentinel.is_inside_tree()
	var late := _spawn_total - before
	if is_instance_valid(sentinel):
		sentinel.queue_free()
	await get_tree().process_frame
	print("NET_HIT_SPAWN_SENTINEL %s survived=%s late_spawns=%d" % [who, str(survived), late])
	if doubled != 0 or mismatched != 0 or not survived or late != 0 or _spawn_total != Game.pawns.size():
		_fail("deploy applied %d extra spawn payload(s) (per_slot=%s), %d ownership/health mismatches, sentinel survived=%s, late spawns=%d, spawns=%d pawns=%d" % [
			doubled, ",".join(per_slot), mismatched, str(survived), late, _spawn_total, Game.pawns.size()
		])
		return false
	print("NET_HIT_SPAWN_OK %s" % who)
	return true


func _reach_live(timeout: float) -> bool:
	var handshaked := false
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		# Pinned from the deploy freeze on, so neither peer's bots take a step and the two
		# simulations of a spawn point agree.
		_freeze_bots()
		if _is_server:
			# Two peers on one machine stall against each other; ENet's default peer timeout is
			# short enough to drop a live client during a stall, which reads as a disconnect the
			# client never sees. A test pair can afford to wait longer than a real session.
			for id in multiplayer.get_peers():
				if not _timeouts.has(id):
					var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
					var pp := enet.get_peer(id) if enet != null else null
					if pp != null:
						# (timeout factor, minimum, maximum) in ms; must be ascending.
						pp.set_timeout(64, 60000, 120000)
						_timeouts[id] = true
						print("NET_HIT_SERVER_TIMEOUT peer=%d" % id)
			if not handshaked and multiplayer.get_peers().size() > 0 and _has_remote_human():
				handshaked = true
				print("NET_HIT_SERVER_SAW_CLIENT peers=%d" % multiplayer.get_peers().size())
				Game.request_deploy(Game.local_loadout)
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.pawns.size() >= 8:
				print("NET_HIT_SERVER_LIVE pawns=%d" % Game.pawns.size())
				return true
		else:
			if not handshaked and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and Game.roster.size() > 0:
				handshaked = true
				print("NET_HIT_CLIENT_SYNCED roster=%d" % Game.roster.size())
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.local_pawn != null and Game.local_pawn.is_alive:
				print("NET_HIT_CLIENT_LIVE pawns=%d" % Game.pawns.size())
				return true
	_fail("timed out reaching LIVE (server=%s, phase=%s, peers=%d, roster=%d, pawns=%d)" % [
		str(_is_server), Game.phase_name(), multiplayer.get_peers().size(), Game.roster.size(), Game.pawns.size()
	])
	return false


# --- shared staging ----------------------------------------------------------

## The enemy bot both peers agree on: the lowest slot on the other team. Chosen by roster
## rule, not by position, because each peer simulates its own bots.
func _stage_slot(shooter: Pawn) -> int:
	var best := -1
	for raw in Game.enemies_of(shooter.team):
		var p := raw as Pawn
		if p == null or not p.is_bot:
			continue
		if best < 0 or p.slot < best:
			best = p.slot
	return best


## Pins every bot of this peer. Bots have no network state of their own, so each process
## runs its own copy; an unpinned one would walk off the spawn mark and shoot the mark.
func _freeze_bots() -> void:
	for p in Game.all_pawns():
		if not p.is_bot or not p.is_alive:
			continue
		p.intent = IntentSource.new()
		p.velocity = Vector3.ZERO
		# A frozen bot can still creep: pinning the staged victim to the spawn transform both
		# peers agree on keeps its collider under the line the client aims along. The zero move
		# resyncs the physics body to the node, without which the collider would stay behind.
		if p == _target and p.global_position.distance_to(_victim_pos) > 0.001:
			p.global_position = _victim_pos
			p.move_and_collide(Vector3.ZERO)


## Stands the client's own pawn behind the victim, inside the victim's spawn bay, where the
## line to its chest is clear. This pawn is authoritative on the client, so its transform
## replicates to the host through the state channel.
func _move_shooter_into_line(shooter: Pawn, victim: Pawn) -> void:
	var back := victim.global_transform.basis.z
	back.y = 0.0
	if back.length() < 0.1:
		back = Vector3.BACK
	back = back.normalized()
	shooter.global_position = victim.global_position + back * STAGE_DIST
	shooter.velocity = Vector3.ZERO
	var dir := victim.get_chest_position() - shooter.get_eye_position()
	shooter.yaw = atan2(-dir.x, -dir.z)
	shooter.rotation.y = shooter.yaw
	shooter.force_update_transform()


# --- server: watch what it resolves for the client's shots --------------------

func _server_flow() -> void:
	_freeze_bots()
	var shooter := _remote_human_pawn()
	if shooter == null:
		_fail("no remote human pawn on the host")
		return
	_shooter = shooter
	var slot := _stage_slot(shooter)
	if slot < 0:
		_fail("no bot on the client's enemy team to shoot")
		return
	var victim := Game.pawn_by_slot(slot)
	if victim == null:
		_fail("the host has no pawn in slot %d" % slot)
		return
	_target = victim
	_victim_pos = victim.global_position
	print("NET_HIT_SERVER_STAGED slot=%d victim_at=%s shooter_slot=%d shooter_peer=%d bot=%s" % [
		slot, str(victim.global_position), shooter.slot, shooter.peer_id, str(shooter.is_bot)
	])
	# A bot that has not run move_and_slide since spawn can have its collider somewhere other
	# than its node. One zero-length move syncs the collider to the node, so the shot the
	# client aims at the node actually meets the body the host resolves against.
	victim.move_and_collide(Vector3.ZERO)

	Events.pawn_damaged.connect(_on_server_damage)
	# Watch the client's pawn while waiting: if the host turns it into a bot, the bot would
	# be the one shooting and the whole check would be measuring the wrong shooter.
	var last_bot := shooter.is_bot
	var last_peer := shooter.peer_id
	var until := Time.get_ticks_msec() / 1000.0 + 45.0
	
	while Time.get_ticks_msec() / 1000.0 < until and _server_hits.size() < 3:
		if shooter.is_bot != last_bot or shooter.peer_id != last_peer:
			print("NET_HIT_SERVER_SHIFT slot=%d bot %s -> %s peer %d -> %d" % [
				shooter.slot, str(last_bot), str(shooter.is_bot), last_peer, shooter.peer_id
			])
			last_bot = shooter.is_bot
			last_peer = shooter.peer_id
		await _wait(0.1)
	if _server_hits.size() < 3:
		_fail("the host resolved %d client shots, expected 3" % _server_hits.size())
		return
	print("NET_HIT_SERVER_DONE hits=%d" % _server_hits.size())
	await _wait(3.0)
	_finish(true)


## Every hit the host resolves for the client's shot lands here first; the values it prints
## are the ones the client must display.
func _on_server_damage(victim: Node, amount: float, headshot: bool) -> void:
	if victim != _target:
		return
	var killed := not (_target as Pawn).is_alive
	var attacker: Pawn = (_target as Pawn).health.last_attacker as Pawn
	_server_hits.append([int(round(amount)), headshot, killed])
	print("SERVER_HIT %d dmg=%d head=%d killed=%d attacker_slot=%d peer=%d" % [
		_server_hits.size(), int(round(amount)), int(headshot), int(killed),
		-1 if attacker == null else attacker.slot, -1 if attacker == null else attacker.peer_id
	])
	# The client's own pawn, still under client control: a bot that took the pawn over after a
	# disconnect would also be able to shoot this victim, and would prove nothing.
	if attacker == null or attacker != _shooter or attacker.is_bot:
		_fail("the staged victim was damaged by %s, not by the client's pawn" % ("nobody" if attacker == null else "%s (bot=%s)" % [attacker.display_name, str(attacker.is_bot)]))
		return
	# Leave the third shot a body that the next hit ends, so the red marker is exercised.
	if _server_hits.size() == 2:
		_target.health.hp = 5.0
		print("NET_HIT_SERVER_WEAKENED hp=5")


# --- client: fire, then read its own HUD -------------------------------------

func _client_flow() -> void:
	var pawn := Game.local_pawn
	if pawn == null:
		_fail("client has no local pawn")
		return
	_shooter = pawn
	_freeze_bots()
	var slot := _stage_slot(pawn)
	var victim := Game.pawn_by_slot(slot)
	if victim == null:
		_fail("the client has no pawn in slot %d" % slot)
		return
	_target = victim
	_victim_pos = victim.global_position
	_move_shooter_into_line(pawn, victim)
	_stage_pos = pawn.global_position
	print("CLIENT_STAGED slot=%d shooter=%s victim=%s dist=%.2f unique=%d peer=%d bot=%s conn=%d" % [
		slot, str(pawn.global_position), str(victim.global_position),
		pawn.get_eye_position().distance_to(victim.get_chest_position()),
		multiplayer.get_unique_id(), pawn.peer_id, str(pawn.is_bot),
		multiplayer.multiplayer_peer.get_connection_status()
	])
	# Let the host's copy of this pawn catch up: the host resolves from its own copy, and
	# it also refuses a shot whose origin is more than 3 m from that copy. The position is
	# re-asserted every frame while waiting, so the state stream keeps carrying the final
	# spot instead of one packet the server may have lerped away from.
	var settle := Time.get_ticks_msec() / 1000.0 + 3.0
	while Time.get_ticks_msec() / 1000.0 < settle:
		_freeze_bots()
		pawn.global_position = _stage_pos
		await get_tree().process_frame

	# The shipping HUD, so the check is what a player would see, not a mock.
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = load("res://ui/hud.gd").new()
	layer.add_child(_hud)
	await get_tree().process_frame

	var sink := func(headshot: bool, killed: bool) -> void:
		_confirms.append([headshot, killed])
	Events.local_hit_confirmed.connect(sink)

	if not await _fire_and_read(pawn, victim, 0, false):
		return
	if not await _fire_and_read(pawn, victim, 1, true):
		return
	if not await _fire_and_read(pawn, victim, 2, false):
		return
	if not await _check_miss(pawn):
		return

	print("NET_HIT_CLIENT_DONE confirms=%d" % _confirms.size())
	await _wait(3.0)
	_finish(true)


## One shot, then exactly one confirmation and one number read off the client's HUD.
func _fire_and_read(pawn: Pawn, victim: Pawn, index: int, head: bool) -> bool:
	var before := _confirms.size()
	var aim := victim.get_head_position() + Vector3.UP * 0.04 if head else victim.get_chest_position()
	print("CLIENT_FIRE %d alive=%s phase=%s online=%s peers=%s dist=%.2f" % [
		index + 1, str(pawn.is_alive), Game.phase_name(), str(Net.online),
		str(multiplayer.get_peers()), pawn.get_eye_position().distance_to(aim)
	])
	Game.request_shot(pawn, pawn.get_eye_position(), (aim - pawn.get_eye_position()).normalized())
	if not await _wait_until(func() -> bool: return _confirms.size() > before, 8.0):
		_fail("shot %d never came back confirmed (no marker on the client)" % (index + 1))
		return false
	# Read at once: the marker lives 0.32 s and the number is already fading, so a reading
	# taken after the duplicate window would measure an expired marker and a half-tone text.
	var flags: Array = _confirms[_confirms.size() - 1]
	# The marker lives 0.32 s, so it is read before anything else is measured.
	var marker_timer := float(_hud._hitmarker) if _hud != null else 0.0
	var marker_head := bool(_hud._hitmarker_head) if _hud != null else false
	var marker_kill := bool(_hud._hitmarker_kill) if _hud != null else false
	# The number is spawned by the same handler that emits the confirmation, and it lives under
	# a second, so its lifetime is watched frame by frame rather than sampled at one instant:
	# the numbers this shot spawned are counted by instance, which also catches a duplicate.
	var seen := {}
	var text := ""
	var tint := Color(0, 0, 0, 0)
	var watch := Time.get_ticks_msec() + 900
	while Time.get_ticks_msec() < watch:
		var root: Node = Game.effects_root
		if root != null:
			for child in root.get_children():
				if child is Label3D:
					seen[child.get_instance_id()] = true
					if text == "":
						text = (child as Label3D).text
						tint = (child as Label3D).modulate
		await get_tree().process_frame
	var found := seen.size() == 1
	var settled := _confirms.size()
	# A duplicate host-side confirmation would land within a frame or two of the first.
	await _wait(0.6)
	if _confirms.size() != settled:
		_fail("shot %d confirmed %d times, expected once" % [index + 1, _confirms.size() - before])
		return false
	if not found:
		_fail("shot %d left %d damage numbers on the client, expected 1" % [index + 1, seen.size()])
		return false
	var want := DamageNumber.color_for(bool(flags[0]), bool(flags[1]))
	print("CLIENT_HIT %d text=%d head=%d killed=%d colour=%s" % [
		index + 1, int(text), int(bool(flags[0])), int(bool(flags[1])), str(tint)
	])
	if int(text) <= 0:
		_fail("shot %d number does not state damage (%s)" % [index + 1, text])
		return false
	# Hue only: alpha is the fade, and the text is a fraction into it by now.
	if not Color(tint.r, tint.g, tint.b).is_equal_approx(want):
		_fail("shot %d number colour %s, expected %s" % [index + 1, str(tint), str(want)])
		return false
	if marker_timer <= 0.0:
		_fail("shot %d drew no hitmarker on the client's HUD" % (index + 1))
		return false
	print("CLIENT_MARKER %d head=%d kill=%d timer=%.2f" % [index + 1, int(marker_head), int(marker_kill), marker_timer])
	if marker_kill != bool(flags[1]):
		_fail("shot %d marker kill flag does not match the confirmation" % (index + 1))
		return false
	if marker_head != (bool(flags[0]) and not bool(flags[1])):
		_fail("shot %d marker head flag does not match the confirmation" % (index + 1))
		return false
	# Clear of the marker before the next shot, so each one is measured on its own.
	await _wait(1.0)
	return true


## A shot that hits nothing must leave no marker and no number behind.
func _check_miss(pawn: Pawn) -> bool:
	if float(_hud._hitmarker) > 0.0:
		_fail("a marker was still live before the miss test")
		return false
	var before := _confirms.size()
	var numbers_before := _number_count()
	Game.request_shot(pawn, pawn.get_eye_position(), Vector3.UP)
	await _wait(1.5)
	if _confirms.size() != before:
		_fail("a missed shot was confirmed on the client")
		return false
	if float(_hud._hitmarker) > 0.0:
		_fail("a missed shot drew a hitmarker")
		return false
	if _number_count() != numbers_before:
		_fail("a missed shot drew a damage number")
		return false
	print("CLIENT_MISS clean=1 confirms=%d" % _confirms.size())
	return true


# --- helpers -----------------------------------------------------------------

func _number_count() -> int:
	var n := 0
	var root: Node = Game.effects_root
	if root == null:
		return 0
	for child in root.get_children():
		if child is Label3D:
			n += 1
	return n


func _remote_human_pawn() -> Pawn:
	for p in Game.all_pawns():
		if not p.is_bot and p.peer_id != multiplayer.get_unique_id():
			return p
	return null


## A human other than this peer is on the roster: true before any pawn exists.
func _has_remote_human() -> bool:
	for entry in Game.roster:
		if not bool(entry.get("is_bot", true)) and int(entry.get("peer_id", 0)) != multiplayer.get_unique_id():
			return true
	return false


func _wait(seconds: float) -> bool:
	# Bots stay pinned for every wait: the client parks in the enemy spawn bay, and a bot
	# that woke up there would kill the shooter before its first shot left the barrel.
	var until := Time.get_ticks_msec() / 1000.0 + seconds
	while Time.get_ticks_msec() / 1000.0 < until:
		if _is_server and Game.is_live():
			Game.phase_time = maxf(Game.phase_time, 45.0)
		_freeze_bots()
		await get_tree().process_frame
	return true


func _wait_until(predicate: Callable, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		if bool(predicate.call()):
			return true
		if _is_server and Game.is_live():
			Game.phase_time = maxf(Game.phase_time, 45.0)
		_freeze_bots()
		await get_tree().process_frame
	return bool(predicate.call())


func _fail(reason: String) -> void:
	print("NET_HIT_FAIL %s" % reason)
	print("NET_HIT_STATE %s peers=%s conn=%d online=%s phase=%s pawn=%s alive=%s" % [
		"server" if _is_server else "client", str(multiplayer.get_peers()),
		multiplayer.multiplayer_peer.get_connection_status(), str(Net.online), Game.phase_name(),
		"none" if Game.local_pawn == null else str(Game.local_pawn.slot),
		"-" if Game.local_pawn == null else str(Game.local_pawn.is_alive)
	])
	get_tree().quit(1)


func _finish(ok: bool) -> void:
	print("NET_HIT_OK" if ok else "NET_HIT_FAIL")
	# Leave on our own terms: a process left running to its frame cap is killed by the
	# script's timeout, which exits non-zero and dumps shutdown noise into the log.
	get_tree().quit(0 if ok else 1)
