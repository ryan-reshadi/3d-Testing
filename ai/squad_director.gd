class_name SquadDirector
extends RefCounted
## Team brain. Owns the shared blackboard (contacts, danger, roles, claims) and
## turns individual bots into a squad: someone entries, someone covers, nobody
## double-stacks the same angle.

const ROLE_ENTRY := "entry"
const ROLE_COVER := "cover"
const ROLE_FLANK := "flank"
const ROLE_SUPPORT := "support"

var team: int = 0
var lanes: Array = []                ## Array[Vector3] lane waypoints
var claims: Dictionary = {}          ## slot -> Vector3
var roles: Dictionary = {}           ## slot -> String
var contacts: Dictionary = {}        ## enemy slot -> { "pos": Vector3, "time": float }
var team_alive: int = 0
var enemy_alive: int = 0
var push_until: float = 0.0
var push_point := Vector3.ZERO
var suppress_until: float = 0.0
var suppress_point := Vector3.ZERO
## Simulated seconds, advanced by the delta Game hands to tick(). Contacts, push and
## suppress windows all live on this clock. It used to be Time.get_ticks_msec() with
## the delta added to the throttle stamp, which let the stamp run past the wall clock
## under a fixed-fps run; the guard then rejected every later tick, roles and claims
## were never assigned, and every bot froze at its spawn as a default 'support'.
var clock: float = 0.0
var coordinator_slot: int = -1

var _rng := RandomNumberGenerator.new()


func setup(p_team: int, p_lanes: Array) -> void:
	team = p_team
	lanes = p_lanes.duplicate()
	_rng.seed = 9001 + p_team


func now() -> float:
	return clock


func report_contact(enemy: Pawn, pos: Vector3) -> void:
	if enemy == null:
		return
	contacts[enemy.slot] = { "pos": pos, "time": now() }
	if coordinator_slot < 0:
		coordinator_slot = enemy.slot


func hear_noise(pos: Vector3, _radius: float, source_team: int) -> void:
	if source_team == team:
		return
	contacts[-999] = { "pos": pos, "time": now() * 0.9 }


func tick(delta: float, team_pawns: Array, enemies: Array) -> void:
	clock += delta
	team_alive = 0
	for p in team_pawns:
		if p.is_alive:
			team_alive += 1
	enemy_alive = 0
	for e in enemies:
		if e.is_alive:
			enemy_alive += 1

	var stamp := clock

	# Prune stale contacts.
	for key in contacts.keys():
		if stamp - float(contacts[key]["time"]) > 8.0:
			contacts.erase(key)

	_assign_roles(team_pawns, enemies, stamp)
	_update_push(stamp)


func _assign_roles(team_pawns: Array, enemies: Array, stamp: float) -> void:
	var living: Array = []
	for p in team_pawns:
		if p.is_alive and p.is_bot:
			living.append(p)
	if living.is_empty():
		return

	var focus := _focus_point(stamp)
	living.sort_custom(func(a: Pawn, b: Pawn) -> bool:
		return a.global_position.distance_to(focus) < b.global_position.distance_to(focus)
	)

	# Closest bot entries; second covers; third flanks; the rest support.
	var order := [ROLE_ENTRY, ROLE_COVER, ROLE_FLANK, ROLE_SUPPORT]
	for i in living.size():
		var bot: Pawn = living[i]
		roles[bot.slot] = order[mini(i, order.size() - 1)]
		claims[bot.slot] = _claim_point(roles[bot.slot], bot, focus, living)


func _focus_point(stamp: float) -> Vector3:
	var best := Vector3.ZERO
	var best_time := -999.0
	for key in contacts.keys():
		var c: Dictionary = contacts[key]
		if float(c["time"]) > best_time:
			best_time = float(c["time"])
			best = c["pos"]
	if best_time < stamp - 6.0 and not lanes.is_empty():
		return lanes[0]
	return best


func _claim_point(role: String, bot: Pawn, focus: Vector3, living: Array) -> Vector3:
	# Each role pushes from a different side of the last known contact.
	var offset := Vector3.ZERO
	match role:
		ROLE_ENTRY:
			offset = Vector3(0, 0, 0)
		ROLE_COVER:
			offset = Vector3(-6.0 if team == 0 else 6.0, 0, 2.0)
		ROLE_FLANK:
			offset = Vector3(9.0, 0, -5.0)
		ROLE_SUPPORT:
			offset = Vector3(-9.0, 0, 6.0)
	var point := focus + offset
	if lanes.size() > 0 and (focus - Vector3.ZERO).length() < 0.5:
		var idx: int = bot.slot % lanes.size()
		point = lanes[idx]

	# Claim separation: never hand two bots the same metre of floor.
	for other in living:
		if other == bot:
			continue
		if claims.has(other.slot) and (claims[other.slot] as Vector3).distance_to(point) < 2.0:
			point += Vector3(3.0 * (1 if bot.slot % 2 == 0 else -1), 0, 2.0)
	return point


func _update_push(stamp: float) -> void:
	var best := Vector3.ZERO
	var best_time := -999.0
	for key in contacts.keys():
		var c: Dictionary = contacts[key]
		if float(c["time"]) > best_time:
			best_time = float(c["time"])
			best = c["pos"]
	if best_time < stamp - 5.0:
		return
	# Push when even or ahead, or when a teammate is laying down suppression.
	if team_alive >= enemy_alive or stamp < suppress_until:
		push_point = best
		push_until = stamp + 3.5


func role_for(slot: int) -> String:
	return str(roles.get(slot, ROLE_SUPPORT))


func claim_for(slot: int) -> Vector3:
	return claims.get(slot, Vector3.ZERO)


func contact_point() -> Vector3:
	var best := Vector3.ZERO
	var best_time := -999.0
	for key in contacts.keys():
		var c: Dictionary = contacts[key]
		if float(c["time"]) > best_time:
			best_time = float(c["time"])
			best = c["pos"]
	return best


func has_recent_contact(seconds: float = 4.0) -> bool:
	var stamp := now()
	for key in contacts.keys():
		if stamp - float(contacts[key]["time"]) <= seconds:
			return true
	return false


func is_pushing() -> bool:
	return now() < push_until


func should_push(slot: int) -> bool:
	var role := role_for(slot)
	if not is_pushing() and not has_recent_contact(3.0):
		return role == ROLE_ENTRY
	return role == ROLE_ENTRY or role == ROLE_FLANK


func should_suppress(slot: int) -> bool:
	return role_for(slot) == ROLE_COVER and is_pushing()


func should_hold(slot: int) -> bool:
	var role := role_for(slot)
	return role == ROLE_SUPPORT or role == ROLE_COVER


func begin_suppression(pos: Vector3, seconds: float) -> void:
	suppress_point = pos
	suppress_until = now() + seconds


func squad_has_advantage() -> bool:
	return team_alive > enemy_alive


func last_alive() -> bool:
	return team_alive <= 1
