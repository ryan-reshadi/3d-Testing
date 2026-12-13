extends Node
## Transport + the only RPC surface in the project.
## Keeping every @rpc in one script means Godot's RPC checksum can never diverge
## between builds, and the trust model is auditable in one place.
##
## Trust model (documented in docs/multiplayer.md):
##   - match flow, damage, kills and ability AoE: server authoritative
##   - each client simulates its own pawn and reports state; server sanity-checks
##   - ability *effects* cast locally, but their damage/marks go through the server

signal status(text: String)
signal joined_server()

const DEFAULT_PORT := 7777
const MAX_CLIENTS := 8

var online: bool = false
var hosting: bool = false


func start_offline() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	online = false
	hosting = true


func host(port: int = DEFAULT_PORT) -> int:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_CLIENTS)
	if err != OK:
		status.emit("Host failed: %s" % error_string(err))
		return err
	multiplayer.multiplayer_peer = peer
	online = true
	hosting = true
	status.emit("Hosting on port %d" % port)
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
	if not multiplayer.peer_disconnected.is_connected(_on_peer_disconnected):
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	return OK


func join(address: String, port: int = DEFAULT_PORT) -> int:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, port)
	if err != OK:
		status.emit("Join failed: %s" % error_string(err))
		return err
	multiplayer.multiplayer_peer = peer
	online = true
	hosting = false
	status.emit("Connecting to %s:%d" % [address, port])
	if not multiplayer.connected_to_server.is_connected(_on_connected):
		multiplayer.connected_to_server.connect(_on_connected)
	if not multiplayer.connection_failed.is_connected(_on_connection_failed):
		multiplayer.connection_failed.connect(_on_connection_failed)
	if not multiplayer.server_disconnected.is_connected(_on_server_disconnected):
		multiplayer.server_disconnected.connect(_on_server_disconnected)
	return OK


func leave() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	online = false
	hosting = true


func is_server() -> bool:
	return multiplayer.is_server()


func _on_connected() -> void:
	status.emit("Connected")
	joined_server.emit()
	_register.rpc_id(1, Game.local_loadout.to_dict(), Game.local_player_name)


func _on_connection_failed() -> void:
	status.emit("Connection failed")
	Game.leave_to_menu("Connection failed")


func _on_server_disconnected() -> void:
	status.emit("Host closed the match")
	Game.leave_to_menu("Host closed the match")


func _on_peer_connected(id: int) -> void:
	status.emit("Peer %d connected" % id)
	Game.push_match_state()


func _on_peer_disconnected(id: int) -> void:
	status.emit("Peer %d left" % id)
	Game.on_peer_left(id)


# --- RPCs -------------------------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func _register(loadout_dict: Dictionary, player_name: String) -> void:
	if not multiplayer.is_server():
		return
	Game.register_remote_player(multiplayer.get_remote_sender_id(), loadout_dict, player_name)


@rpc("any_peer", "call_remote", "reliable")
func _loadout(loadout_dict: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	Game.register_remote_loadout(multiplayer.get_remote_sender_id(), loadout_dict)


@rpc("any_peer", "call_remote", "reliable")
func _shot(slot: int, origin: Vector3, dir: Vector3, blight: bool = false) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_shot(slot, origin, dir, multiplayer.get_remote_sender_id(), blight)


## A client's ability hit. The request names the cause, not a magnitude: the authority reads
## the radius and damage from the attacker's own definitions, so a modified client cannot
## pick its own number or cast an ability it does not carry.
@rpc("any_peer", "call_remote", "reliable")
func _aoe(slot: int, center: Vector3, cause: String) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_aoe(slot, center, cause, multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _direct(attacker_slot: int, target_slot: int, headshot: bool, cause: String) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_direct(attacker_slot, target_slot, headshot, cause, multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _mark(slot: int, target_slot: int, duration: float) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_mark(slot, target_slot, duration, multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _weapon(slot: int, index: int) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_weapon(multiplayer.get_remote_sender_id(), slot, index)


@rpc("authority", "call_remote", "reliable")
func _weapon_applied(slot: int, index: int) -> void:
	Game.apply_remote_weapon(slot, index)


@rpc("any_peer", "call_remote", "reliable")
func _ult(slot: int, ult_id: String) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_ultimate(multiplayer.get_remote_sender_id(), slot, ult_id)


@rpc("authority", "call_remote", "reliable")
func _ult_used(slot: int, ult_id: String) -> void:
	Game.apply_remote_ult(slot, ult_id)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _state(slot: int, pos: Vector3, yaw: float, pitch: float) -> void:
	Game.apply_remote_pawn_state(slot, pos, yaw, pitch)
	if multiplayer.is_server():
		var sender := multiplayer.get_remote_sender_id()
		for id in multiplayer.get_peers():
			if id != sender:
				_state.rpc_id(id, slot, pos, yaw, pitch)


@rpc("authority", "call_remote", "reliable")
func _match_state(state: Dictionary) -> void:
	Game.apply_remote_state(state)


@rpc("authority", "call_remote", "reliable")
func _spawns(payload: Array) -> void:
	Game.apply_remote_spawns(payload)


@rpc("authority", "call_remote", "reliable")
func _despawn() -> void:
	Game.apply_remote_despawn()


@rpc("authority", "call_remote", "reliable")
func _hurt(slot: int, amount: float, headshot: bool, from_pos: Vector3) -> void:
	Game.apply_remote_hurt(slot, amount, headshot, from_pos)


@rpc("authority", "call_remote", "reliable")
func _hit_confirm(pos: Vector3, amount: float, headshot: bool, killed: bool) -> void:
	Game.apply_remote_hit_confirm(pos, amount, headshot, killed)


@rpc("authority", "call_remote", "reliable")
func _heal(slot: int, amount: float) -> void:
	Game.apply_remote_heal(slot, amount)


## Temporary armour the authority granted (Adrenaline, a supply pod). It is never predicted:
## every peer reads the same pool, so a client's health bar matches the server's hp.
@rpc("authority", "call_remote", "reliable")
func _bonus(slot: int, amount: float, duration: float) -> void:
	Game.apply_remote_bonus(slot, amount, duration)


@rpc("any_peer", "call_remote", "reliable")
func _health_pickup(index: int) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_health_pickup(index, multiplayer.get_remote_sender_id())


@rpc("authority", "call_remote", "reliable")
func _kill(victim_slot: int, killer_slot: int, cause: String) -> void:
	Game.apply_remote_kill(victim_slot, killer_slot, cause)


@rpc("authority", "call_remote", "reliable")
func _reveal(team: int, target_slot: int, duration: float) -> void:
	Game.apply_remote_reveal(team, target_slot, duration)


## A recon pulse's tally, counted by the authority from the paints it made. The caster shows
## the number it is given; it never sends one of its own.
@rpc("authority", "call_remote", "reliable")
func _pulse_contacts(slot: int, found: int) -> void:
	Game.apply_remote_pulse_contacts(slot, found)


## A squad callout, and the authority's version of it. The two-step is the same as marking:
## a client asks, the server decides, and everyone sees the callout the server placed.
@rpc("any_peer", "call_remote", "reliable")
func _ping(slot: int, pos: Vector3, enemy_slot: int) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_ping(multiplayer.get_remote_sender_id(), slot, pos, enemy_slot)


@rpc("authority", "call_remote", "reliable")
func _ping_applied(team: int, slot: int, placer: String, pos: Vector3, enemy_slot: int) -> void:
	Pings.apply(team, slot, placer, pos, enemy_slot)


@rpc("any_peer", "call_remote", "reliable")
func _ability(slot: int, index: int, origin: Vector3, dir: Vector3, dest: Vector3) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_ability(multiplayer.get_remote_sender_id(), slot, index, origin, dir, dest)


@rpc("authority", "call_remote", "reliable")
func _ability_fx(slot: int, kind: String, center: Vector3, radius: float, duration: float, power: float, health: float) -> void:
	Game.apply_remote_ability_fx(slot, kind, center, radius, duration, power, health)


@rpc("any_peer", "call_remote", "reliable")
func _shield_close(slot: int, kind: String) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_shield_close(multiplayer.get_remote_sender_id(), slot, kind)


@rpc("authority", "call_remote", "reliable")
func _shield_closed(slot: int, kind: String) -> void:
	Game.apply_remote_shield_closed(slot, kind)


## A Contact Barrier absorbed a round. The wall is the authority's, but the timer it pays back
## is the one the caster predicted for itself.
@rpc("authority", "call_remote", "reliable")
func _barrier_soaked(slot: int, index: int, absorbed: float) -> void:
	Game.apply_remote_barrier_soaked(slot, index, absorbed)


## A Contact Barrier's wall broke: every peer drops its mirror of it.
@rpc("authority", "call_remote", "reliable")
func _barrier_gone(slot: int) -> void:
	Game.apply_remote_barrier_gone(slot)


## A deflected round's return leg, drawn on every peer. Infrequent and brief, but the
## shooter has to see what hit them, so it is reliable rather than a lost beam.
@rpc("authority", "call_remote", "reliable")
func _deflect_fx(slot: int, from: Vector3, to: Vector3) -> void:
	Game.apply_deflect_fx(slot, from, to)


@rpc("any_peer", "call_remote", "reliable")
func _heal_direct(healer_slot: int, target_slot: int, amount: float) -> void:
	if not multiplayer.is_server():
		return
	Game.resolve_remote_heal_direct(healer_slot, target_slot, amount, multiplayer.get_remote_sender_id())


## A channelled beam segment. Small and frequent, so it is sent unreliably and relayed by
## the host the same way pawn state is.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _beam(slot: int, from: Vector3, to: Vector3) -> void:
	Game.apply_remote_beam(slot, from, to)
	if multiplayer.is_server():
		var sender := multiplayer.get_remote_sender_id()
		for id in multiplayer.get_peers():
			if id != sender:
				_beam.rpc_id(id, slot, from, to)


# --- senders ----------------------------------------------------------------

func send_match_state(state: Dictionary) -> void:
	if online and multiplayer.is_server():
		_match_state.rpc(state)


func send_spawns(payload: Array) -> void:
	if online and multiplayer.is_server():
		_spawns.rpc(payload)


func send_despawn() -> void:
	if online and multiplayer.is_server():
		_despawn.rpc()


## `from_pos` is where the shot landed, so the client that took it can point its damage
## marker at the shooter instead of flashing a blind vignette.
func send_hurt(slot: int, amount: float, headshot: bool, from_pos: Vector3 = Vector3.ZERO) -> void:
	if online and multiplayer.is_server():
		_hurt.rpc(slot, amount, headshot, from_pos)


## The shooter's own hit feedback, back to the client that fired it.
func send_hit_confirm(peer_id: int, pos: Vector3, amount: float, headshot: bool, killed: bool) -> void:
	if online and multiplayer.is_server() and peer_id > 1:
		_hit_confirm.rpc_id(peer_id, pos, amount, headshot, killed)


func send_heal(slot: int, amount: float) -> void:
	if online and multiplayer.is_server():
		_heal.rpc(slot, amount)


func send_bonus(slot: int, amount: float, duration: float) -> void:
	if online and multiplayer.is_server():
		_bonus.rpc(slot, amount, duration)


func send_health_pickup(index: int) -> void:
	if online and not multiplayer.is_server():
		_health_pickup.rpc_id(1, index)


func send_kill(victim_slot: int, killer_slot: int, cause: String) -> void:
	if online and multiplayer.is_server():
		_kill.rpc(victim_slot, killer_slot, cause)


func send_reveal(team: int, target_slot: int, duration: float) -> void:
	if online and multiplayer.is_server():
		_reveal.rpc(team, target_slot, duration)


func send_pulse_contacts(slot: int, found: int) -> void:
	if online and multiplayer.is_server():
		_pulse_contacts.rpc(slot, found)


func send_ping(slot: int, pos: Vector3, enemy_slot: int) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_ping(slot, pos, enemy_slot)
	else:
		_ping.rpc_id(1, slot, pos, enemy_slot)


func send_ping_applied(team: int, slot: int, placer: String, pos: Vector3, enemy_slot: int) -> void:
	if online and multiplayer.is_server():
		_ping_applied.rpc(team, slot, placer, pos, enemy_slot)


func send_shot(slot: int, origin: Vector3, dir: Vector3, blight: bool = false) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_shot(slot, origin, dir, blight)
	else:
		_shot.rpc_id(1, slot, origin, dir, blight)


func send_ability(slot: int, index: int, origin: Vector3, dir: Vector3, dest: Vector3) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_ability(slot, index, origin, dir, dest)
	else:
		_ability.rpc_id(1, slot, index, origin, dir, dest)


func send_ability_fx(slot: int, kind: String, center: Vector3, radius: float, duration: float, power: float, health: float) -> void:
	if online and multiplayer.is_server():
		_ability_fx.rpc(slot, kind, center, radius, duration, power, health)


## A client lowering its own shield: ask the host to take the pane down there too.
func send_shield_close(slot: int, kind: String) -> void:
	if online and not multiplayer.is_server():
		_shield_close.rpc_id(1, slot, kind)


## The host's confirmation that a shield closed (broken, timed out or lowered early).
func send_shield_closed(slot: int, kind: String) -> void:
	if online and multiplayer.is_server():
		_shield_closed.rpc(slot, kind)


## The cooldown a Contact Barrier earned back, on its way to the player who cast it.
func send_barrier_soaked(slot: int, index: int, absorbed: float) -> void:
	if online and multiplayer.is_server():
		_barrier_soaked.rpc(slot, index, absorbed)


func send_barrier_gone(slot: int) -> void:
	if online and multiplayer.is_server():
		_barrier_gone.rpc(slot)


func send_deflect_fx(slot: int, from: Vector3, to: Vector3) -> void:
	if online and multiplayer.is_server():
		_deflect_fx.rpc(slot, from, to)


func send_heal_direct(healer_slot: int, target_slot: int, amount: float) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_heal_direct(healer_slot, target_slot, amount)
	else:
		_heal_direct.rpc_id(1, healer_slot, target_slot, amount)


func send_beam(slot: int, from: Vector3, to: Vector3) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_beam(slot, from, to)
	else:
		_beam.rpc_id(1, slot, from, to)


func send_aoe(slot: int, center: Vector3, cause: String) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_aoe(slot, center, cause)
	else:
		_aoe.rpc_id(1, slot, center, cause)


func send_direct(attacker_slot: int, target_slot: int, headshot: bool, cause: String) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_direct(attacker_slot, target_slot, headshot, cause)
	else:
		_direct.rpc_id(1, attacker_slot, target_slot, headshot, cause)


func send_mark(slot: int, target_slot: int, duration: float) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_mark(slot, target_slot, duration)
	else:
		_mark.rpc_id(1, slot, target_slot, duration)


func send_state(slot: int, pos: Vector3, yaw: float, pitch: float) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_state.rpc(slot, pos, yaw, pitch)
	else:
		_state.rpc_id(1, slot, pos, yaw, pitch)


func send_loadout(loadout_dict: Dictionary) -> void:
	if online and not multiplayer.is_server():
		_loadout.rpc_id(1, loadout_dict)


func send_weapon(slot: int, index: int) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_weapon(slot, index)
	else:
		_weapon.rpc_id(1, slot, index)


func send_weapon_applied(slot: int, index: int) -> void:
	if online and multiplayer.is_server():
		_weapon_applied.rpc(slot, index)


func send_ult(slot: int, ult_id: String) -> void:
	if not online:
		return
	if multiplayer.is_server():
		_ult(slot, ult_id)
	else:
		_ult.rpc_id(1, slot, ult_id)


func send_ult_used(slot: int, ult_id: String) -> void:
	if online and multiplayer.is_server():
		_ult_used.rpc(slot, ult_id)
