extends Node
## Two-process handshake test, run as a scene so autoloads resolve.
##   godot --headless --path . res://tests/net_smoke.tscn -- --server
##   godot --headless --path . res://tests/net_smoke.tscn -- --client
## Prints NET_OK / NET_FAIL and exits non-zero on failure.

const PORT := 7788

var _is_server := false


func _ready() -> void:
	await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	_is_server = "--server" in args
	var host := Node3D.new()
	add_child(host)
	var map := Foundry.new()
	host.add_child(map)
	map.build()
	var pawns := Node3D.new()
	host.add_child(pawns)
	var effects := Node3D.new()
	host.add_child(effects)
	Game.attach_world(host, pawns, effects, map)

	if _is_server:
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

	# Stage 1: handshake + roster sync. Stage 2: the round actually starts and the
	# remote peer owns a live pawn, which is real gameplay sync rather than a ping.
	var handshaked := false
	var deadline := Time.get_ticks_msec() / 1000.0 + 40.0
	while Time.get_ticks_msec() / 1000.0 < deadline:
		await get_tree().process_frame
		if _is_server:
			if not handshaked and multiplayer.get_peers().size() > 0 and _has_remote_human():
				handshaked = true
				print("SERVER_SAW_CLIENT peers=%d roster=%d" % [multiplayer.get_peers().size(), Game.roster.size()])
				# Nobody is at a keyboard in a headless test, so the host deploys the round.
				Game.request_deploy(Game.local_loadout)
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.pawns.size() >= 8:
				print("SERVER_LIVE phase=%s pawns=%d round=%d" % [Game.phase_name(), Game.pawns.size(), Game.round_index])
				await _hold_live(1.2)
				_finish(true)
				return
		else:
			if not handshaked and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED and Game.roster.size() > 0:
				handshaked = true
				print("CLIENT_SYNCED roster=%d phase=%s" % [Game.roster.size(), Game.phase_name()])
			elif handshaked and Game.phase == Game.Phase.LIVE and Game.local_pawn != null and Game.local_pawn.is_alive:
				print("CLIENT_LIVE phase=%s pawns=%d local_hp=%d team=%d" % [Game.phase_name(), Game.pawns.size(), int(Game.local_pawn.health.hp), int(Game.local_pawn.team)])
				await _hold_live(1.2)
				_finish(true)
				return
	_fail("timed out (server=%s, handshaked=%s, phase=%s, peers=%d, roster=%d, pawns=%d)" % [str(_is_server), str(handshaked), Game.phase_name(), multiplayer.get_peers().size(), Game.roster.size(), Game.pawns.size()])


## Let the live round tick for a moment so any per-frame sync error shows up in the log.
func _hold_live(seconds: float) -> void:
	var until := Time.get_ticks_msec() / 1000.0 + seconds
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame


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
