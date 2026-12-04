class_name SquadDirector
extends RefCounted
## Team brain. Owns the shared blackboard (contacts, danger, roles, claims, the plan) and
## turns four bots into a squad: one of each role for the whole round, two elements that
## move together, and a push that waits for the flank instead of everyone hunting alone.

const ROLE_ENTRY := "entry"
const ROLE_COVER := "cover"
const ROLE_FLANK := "flank"
const ROLE_SUPPORT := "support"

## Roles in the order a squad fills them. A team that can only fill three covers the first
## three, so an entry, a cover and a flank always exist before a support does.
const ROLE_ORDER := [ROLE_ENTRY, ROLE_COVER, ROLE_FLANK, ROLE_SUPPORT]

## Role -> the operator classes that fill it, best first. Roles are pinned to operators: a
## bot's class is its job for the whole round, so the squad cannot swap jobs every tick.
const ROLE_CLASSES := {
	ROLE_ENTRY: ["vanguard"],
	ROLE_COVER: ["sentinel", "vanguard"],
	ROLE_FLANK: ["ranger"],
	ROLE_SUPPORT: ["support", "warden"],
}

## Class -> the role it plays. Warden and Support are both sustain operators: the support
## role prefers the healer and falls back to the warden when the healer is already taken.
const CLASS_ROLES := {
	"vanguard": ROLE_ENTRY,
	"sentinel": ROLE_COVER,
	"ranger": ROLE_FLANK,
	"support": ROLE_SUPPORT,
	"warden": ROLE_SUPPORT,
}

## The pair of roles that advance together: entry and flank are the assault, cover and
## support are the firebase that makes the assault possible.
const ELEMENT_ASSAULT := "assault"
const ELEMENT_FIREBASE := "firebase"

const PLAN_STAGE := "stage"
const PLAN_PROBE := "probe"
const PLAN_ASSEMBLE := "assemble"
const PLAN_EXECUTE := "execute"
const PLAN_CONSOLIDATE := "consolidate"
const PLAN_RESET := "reset"

## How long the flank gets to look on its own before the squad forms up.
const PROBE_TIME := 1.6
## How long the squad takes to form before the entry is allowed through, and how close the
## flank has to be to its station to skip the rest of it.
const ASSEMBLE_TIME := 2.5
const ASSEMBLE_RADIUS := 12.0
## How long one push runs before the squad has to re-form.
const EXECUTE_TIME := 6.0
const CONSOLIDATE_TIME := 3.0
## How long a beaten squad holds before it is willing to plan another push.
const RESET_TIME := 4.0
## Seconds left on the round clock at which a team that is ahead stops hunting the last
## enemy and lets the clock win the round. Long enough to be a real decision, short enough
## that the leader still fights for the round instead of parking on the scoreline.
const CLOCK_HOLD := 25.0
## How long a contact stays actionable for the plan. A probe plus an assembly takes about
## four seconds, so the window has to outlast that; at four it expired the moment the
## squad was finally ready to move.
const PLAN_CONTACT_WINDOW := 6.0

## How long a squad answers a callout: the marker is on screen for longer (Pings.LIFE), but
## the order to move on it expires with this, so a ping never becomes a standing objective.
const PING_WINDOW := 5.0

## How far a role looks for a piece of cover to station at.
const COVER_SEARCH := 16.0
## Ring sampling, for maps that ship no authored cover spots.
const RING_STEPS := 8
const RING_DISTANCES := [2.0, 4.0, 6.0]

var team: int = 0
var lanes: Array = []                ## Array[Vector3] lane waypoints
var claims: Dictionary = {}          ## slot -> Vector3 the bot stations on
var roles: Dictionary = {}           ## slot -> String, pinned to the operator's class
var contacts: Dictionary = {}        ## enemy slot -> { "pos": Vector3, "time": float }
var team_alive: int = 0
var enemy_alive: int = 0
var push_until: float = 0.0
## The live callout, if the squad has one: the point it names, the enemy it names (-1 for
## ground), the slot that placed it and when the order lapses. One shared callout, newest
## wins — a squad acting on three pings at once is a squad that agrees on nothing.
var ping_point := Vector3.ZERO
var ping_slot: int = -1
var ping_by: int = -1
var ping_until: float = 0.0
var push_point := Vector3.ZERO
var suppress_until: float = 0.0
var suppress_point := Vector3.ZERO
## The squad's plan for the next few seconds. Everything the bots do about pushing,
## covering and falling back reads from this one value, so the F3 overlay can explain it.
var plan: String = PLAN_STAGE
var plan_since: float = 0.0
## Simulated seconds, advanced by the delta Game hands to tick(). Contacts, push and
## suppress windows all live on this clock. It used to be Time.get_ticks_msec() with
## the delta added to the throttle stamp, which let the stamp run past the wall clock
## under a fixed-fps run; the guard then rejected every later tick, roles and claims
## were never assigned, and every bot froze at its spawn as a default 'support'.
var clock: float = 0.0
var coordinator_slot: int = -1

var _role_signature: String = ""
## slot -> class id the role was assigned for, so a survivor keeps its job when a teammate
## dies and a player who switches operator still gets a new one.
var _role_classes: Dictionary = {}
var _claim_base := Vector3.ZERO
## The last place the squad actually fought. It outlives the contact that reported it, so a
## squad that is ahead can go and clear where the survivors are instead of holding the
## middle and letting them sit on their angle until the clock runs out.
var _objective := Vector3.ZERO
var _cover_cache: Array = []
var _cover_map: Node = null


func setup(p_team: int, p_lanes: Array) -> void:
	team = p_team
	lanes = p_lanes.duplicate()
	claims.clear()
	roles.clear()
	_role_classes.clear()
	_role_signature = ""
	_claim_base = Vector3.ZERO
	_objective = Vector3.ZERO
	forget_ping()


func now() -> float:
	return clock


# --- callouts ----------------------------------------------------------------

## A teammate (or a bot calling a contact) put something on the blackboard. It is an order
## for a few seconds and nothing more: which bot answers, and whether anyone does, is the
## individual brain's call (`BotBrain.answers_ping`).
func note_ping(pos: Vector3, enemy_slot: int, placer_slot: int) -> void:
	ping_point = pos
	ping_slot = enemy_slot
	ping_by = placer_slot
	ping_until = now() + PING_WINDOW


func has_ping() -> bool:
	return now() < ping_until and ping_point != Vector3.ZERO


## True while the live callout came from this slot. The support leans toward the body doing
## the calling, so the squad's eyes stay in the fight.
func ping_from(slot: int) -> bool:
	return has_ping() and ping_by == slot


## The point the squad was told about, following the body it names while that body lives.
func ping_target() -> Vector3:
	if ping_slot >= 0:
		var enemy := Game.pawn_by_slot(ping_slot)
		if enemy != null and is_instance_valid(enemy) and enemy.is_alive:
			return enemy.global_position
	return ping_point


func forget_ping() -> void:
	ping_point = Vector3.ZERO
	ping_slot = -1
	ping_by = -1
	ping_until = 0.0


# --- roles -------------------------------------------------------------------

static func role_for_class(class_id: String) -> String:
	return str(CLASS_ROLES.get(class_id, ROLE_SUPPORT))


## The first class that fills `role` and is not already on the squad, so a four-operator
## team never carries two of the same operator.
static func class_for_role(role: String, taken: Array = []) -> String:
	var list: Array = ROLE_CLASSES.get(role, [])
	for cid in list:
		if not taken.has(str(cid)):
			return str(cid)
	if not list.is_empty():
		return str(list[0])
	return "ranger"


func role_for(slot: int) -> String:
	return str(roles.get(slot, ROLE_SUPPORT))


func element_for(role: String) -> String:
	return ELEMENT_ASSAULT if role == ROLE_ENTRY or role == ROLE_FLANK else ELEMENT_FIREBASE


# --- blackboard --------------------------------------------------------------

func report_contact(enemy: Pawn, pos: Vector3) -> void:
	if enemy == null:
		return
	contacts[enemy.slot] = { "pos": pos, "time": now() }
	_objective = pos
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

	var living: Array = []
	for p in team_pawns:
		if p.is_alive:
			living.append(p)
	_refresh_roles(living)
	_update_plan(stamp)
	_update_claims(living, stamp)


## Roles come from the operator, once per pawn set. Recomputing them every tick was what
## made a bot an ENTRY on one tick and a SUPPORT on the next: its waypoint reset with the
## role, so it never settled on a station and never finished a move.
##
## A survivor also keeps the role it already had when a teammate dies, and only a new
## operator (a join, or a player switching class) gets assigned. Re-deriving every role from
## scratch on each death made the pair swap jobs mid-fight and lose the angle it was holding.
func _refresh_roles(living: Array) -> void:
	var ordered: Array = living.duplicate()
	ordered.sort_custom(func(a: Pawn, b: Pawn) -> bool: return a.slot < b.slot)
	var sig := ""
	for p in ordered:
		sig += "%d:%s," % [p.slot, p.class_def.id if p.class_def != null else "?"]
	if sig == _role_signature:
		return
	_role_signature = sig

	var kept: Dictionary = {}
	var kept_classes: Dictionary = {}
	var taken: Array = []
	# Pass one: a living slot whose operator has not changed keeps its role.
	for p in ordered:
		var cid: String = p.class_def.id if p.class_def != null else "ranger"
		if str(_role_classes.get(p.slot, "")) != cid:
			continue
		var held := str(roles.get(p.slot, ""))
		if held == "" or taken.has(held):
			continue
		kept[p.slot] = held
		kept_classes[p.slot] = cid
		taken.append(held)
	# Pass two: everyone new takes its operator's role, or the first role nobody holds.
	for p in ordered:
		if kept.has(p.slot):
			continue
		var cid: String = p.class_def.id if p.class_def != null else "ranger"
		var role := role_for_class(cid)
		# Two operators of the same class (a player and a bot, or two humans) still make a
		# squad: the later slot takes the first role nobody holds yet.
		if taken.has(role):
			for candidate in ROLE_ORDER:
				if not taken.has(str(candidate)):
					role = str(candidate)
					break
		taken.append(role)
		kept[p.slot] = role
		kept_classes[p.slot] = cid
	roles = kept
	_role_classes = kept_classes


# --- plan --------------------------------------------------------------------

## One decision per tick, in this order: a beaten squad holds, a winning clock holds, and
## only an even fight that has formed up is allowed to push.
func _update_plan(stamp: float) -> void:
	var fresh := has_recent_contact(PLAN_CONTACT_WINDOW)
	var elapsed := stamp - plan_since
	if team_alive == 0:
		_set_plan(PLAN_RESET, stamp)
		return
	# Only the side that is behind digs in. A squad that is ahead keeps the initiative: it
	# was the other way round at first, and both teams went to ground after one exchange,
	# so seven rounds in a row ended on the clock with nobody pushing anybody.
	var behind := enemy_alive > team_alive
	var ahead := team_alive > enemy_alive
	# Dig in when the exchange is actually being lost, not merely when both squads are
	# hurt: health does not regenerate, so an absolute health gate kept two equal, wounded
	# squads in cover until the clock. The comparison is against the enemy's health.
	var hp_ratio := _team_health_ratio()
	if behind or (hp_ratio < 0.4 and _enemy_health_ratio() > hp_ratio + 0.15):
		_set_plan(PLAN_RESET, stamp)
		return
	if _clock_favours_hold():
		if plan != PLAN_CONSOLIDATE:
			_set_plan(PLAN_CONSOLIDATE, stamp)
		return
	match plan:
		PLAN_RESET:
			# Health does not regenerate, so a health gate here could never be met and a
			# hurt squad would sit out the rest of the round.
			if elapsed >= RESET_TIME and not behind:
				_set_plan(PLAN_STAGE, stamp)
		PLAN_STAGE:
			if fresh:
				_set_plan(PLAN_PROBE, stamp)
		PLAN_PROBE:
			if not fresh:
				_set_plan(PLAN_CONSOLIDATE, stamp)
			elif elapsed >= PROBE_TIME or _flank_in_position():
				_set_plan(PLAN_ASSEMBLE, stamp)
		PLAN_ASSEMBLE:
			if not fresh:
				_set_plan(PLAN_CONSOLIDATE, stamp)
			elif elapsed >= ASSEMBLE_TIME or _flank_in_position():
				_set_plan(PLAN_EXECUTE, stamp)
		PLAN_EXECUTE:
			# A push runs on the contact the squad committed to: it does not stop the moment
			# the enemy breaks line, or the entry would halt in the open it just crossed.
			if elapsed >= EXECUTE_TIME:
				_set_plan(PLAN_ASSEMBLE, stamp)
		PLAN_CONSOLIDATE:
			if elapsed >= CONSOLIDATE_TIME:
				_set_plan(PLAN_STAGE, stamp)


func _set_plan(next: String, stamp: float) -> void:
	if plan == next:
		return
	plan = next
	plan_since = stamp
	if next == PLAN_EXECUTE:
		push_point = contact_point()
		push_until = stamp + EXECUTE_TIME
	else:
		push_until = 0.0


## True when the flank has reached the station it will attack from, which is the signal
## that cuts the assembly short.
func _flank_in_position() -> bool:
	for p in Game.pawns_of(team):
		if not p.is_alive or role_for(p.slot) != ROLE_FLANK:
			continue
		var claim := claim_for(p.slot)
		if claim == Vector3.ZERO:
			return false
		return p.global_position.distance_to(claim) <= ASSEMBLE_RADIUS
	return true


## A led round is won by holding the ground the squad has, not by chasing the last enemy
## across the map and giving an angle back.
func _clock_favours_hold() -> bool:
	# Only a live round has a clock to protect: `time_left()` during the deploy freeze is
	# the freeze countdown, which made every squad start the round in CONSOLIDATE.
	if not Game.has_match() or Game.phase != Game.Phase.LIVE:
		return false
	if Game.time_left() > CLOCK_HOLD:
		return false
	if enemy_alive > team_alive:
		return false
	# Protecting a lead means actually having one. Once both squads heal back to full, level
	# health is not a lead: holding on it put both sides in cover for the last half minute
	# and the round died on the clock with nobody to score it.
	if team_alive > enemy_alive:
		return true
	return _team_health_ratio() > _enemy_health_ratio() + 0.1


func _team_health_ratio() -> float:
	var hp := 0.0
	var max_hp := 0.0
	for p in Game.pawns_of(team):
		if not p.is_alive:
			continue
		hp += p.health.total()
		max_hp += p.health.max_hp
	return hp / maxf(1.0, max_hp)


func _enemy_health_ratio() -> float:
	var hp := 0.0
	var max_hp := 0.0
	for p in Game.enemies_of(team):
		if not p.is_alive:
			continue
		hp += p.health.total()
		max_hp += p.health.max_hp
	return hp / maxf(1.0, max_hp)


func plan_phase() -> String:
	return plan


func is_executing() -> bool:
	return plan == PLAN_EXECUTE and now() < push_until


func is_pushing() -> bool:
	return now() < push_until


func should_push(slot: int) -> bool:
	if not is_executing():
		return false
	var role := role_for(slot)
	return role == ROLE_ENTRY or role == ROLE_FLANK


func should_suppress(slot: int) -> bool:
	if role_for(slot) != ROLE_COVER:
		return false
	return plan == PLAN_ASSEMBLE or plan == PLAN_EXECUTE


func should_hold(slot: int) -> bool:
	var role := role_for(slot)
	return role == ROLE_SUPPORT or role == ROLE_COVER


func squad_has_advantage() -> bool:
	return team_alive > enemy_alive


func last_alive() -> bool:
	return team_alive <= 1


## How many bodies the squad has in the fight around a point: positive is a local
## advantage, negative is a bot that has walked into two or more enemies alone.
func local_advantage(pos: Vector3, radius: float = 14.0) -> int:
	var score := 0
	for e in Game.enemies_of(team):
		if e.is_alive and e.global_position.distance_to(pos) <= radius:
			score -= 1
	for m in Game.pawns_of(team):
		if m.is_alive and m.global_position.distance_to(pos) <= radius:
			score += 1
	return score


## The enemy the squad should be shooting: the worst wound among the live contacts, so two
## bots do not chase two different targets while a third walks out of cover unopposed.
func focus_target() -> Pawn:
	var best: Pawn = null
	var best_ratio := 2.0
	for key in contacts.keys():
		if int(key) < 0:
			continue
		var p := Game.pawn_by_slot(int(key))
		if p == null or not p.is_alive or p.team == team:
			continue
		if p.health.ratio() < best_ratio:
			best_ratio = p.health.ratio()
			best = p
	return best


# --- stations ----------------------------------------------------------------

## Claims are rebuilt from the squad's own approach axis, so both teams get a cover on
## their left, a flank on their right and a support behind the entry. The old fixed
## world offsets put one team's flank on the wrong side of the map every round.
func _update_claims(living: Array, stamp: float) -> void:
	if living.is_empty():
		claims.clear()
		_claim_base = Vector3.ZERO
		return
	var base := _focus_point(stamp)
	var dirty := _claim_base.distance_to(base) >= 2.5
	if not dirty:
		for p in living:
			if not claims.has(p.slot):
				dirty = true
				break
	if not dirty:
		return
	_claim_base = base

	var home := Game.spawn_position_for(team) if Game.has_match() else Vector3.ZERO
	var dir := base - home
	dir.y = 0.0
	if dir.length() < 0.5:
		dir = Vector3(0.0, 0.0, -1.0) if team == 0 else Vector3(0.0, 0.0, 1.0)
	dir = dir.normalized()
	var right := Vector3(-dir.z, 0.0, dir.x)

	claims.clear()
	var ordered: Array = living.duplicate()
	ordered.sort_custom(func(a: Pawn, b: Pawn) -> bool: return a.slot < b.slot)
	for p in ordered:
		var role := role_for(p.slot)
		var fwd := 6.0
		var side := 0.0
		match role:
			ROLE_ENTRY:
				fwd = 6.0
				side = 0.0
			ROLE_FLANK:
				fwd = 11.0
				side = 9.0
			ROLE_SUPPORT:
				# Deeper than the cover bot: the healer works behind the whole squad, not beside
				# the firebase, and its weapon reaches the entry from there.
				fwd = 20.0
				side = -3.0
			ROLE_COVER:
				fwd = 15.0
				side = -8.0
		var point := base - dir * fwd + right * side
		point.y = base.y
		if role == ROLE_COVER:
			# The firebase stations on real cover, not on a point in the open.
			var spot := find_cover(point, base, COVER_SEARCH, [p.global_position])
			if spot != Vector3.ZERO:
				point = spot
		claims[p.slot] = point

	# Claim separation: never hand two bots the same metre of floor.
	var slots: Array = claims.keys()
	slots.sort()
	for i in slots.size():
		for j in range(i + 1, slots.size()):
			var a: Vector3 = claims[slots[i]]
			var b: Vector3 = claims[slots[j]]
			if a.distance_to(b) < 2.5:
				claims[slots[j]] = b + right * 2.5


func claim_for(slot: int) -> Vector3:
	return claims.get(slot, Vector3.ZERO)


## Where the squad should be when it has no contact: eight metres short of the map's
## middle lane, which is out of spawn without giving the centre away.
func anchor() -> Vector3:
	return _stage_point()


func _stage_point() -> Vector3:
	# Ahead on bodies: the objective is the last place the squad fought, not the middle of
	# the map, and once that ground is quiet the squad sweeps the enemy's own side. That is
	# what turns a lead into a finished round instead of a clock timeout and a draw.
	if team_alive > enemy_alive:
		if not has_recent_contact(8.0):
			return Game.spawn_position_for(1 - team)
		if _objective != Vector3.ZERO:
			return _objective
	# Last call: with the clock running down and the squad not behind, go and finish it.
	# A healed squad sitting at full health has nothing to protect, and two of those squads
	# held each other until the clock decided the round.
	if Game.has_match() and Game.phase == Game.Phase.LIVE and Game.time_left() < CLOCK_HOLD \
			and team_alive >= enemy_alive:
		return Game.spawn_position_for(1 - team)
	var goal := Vector3.ZERO
	if lanes.size() > 1:
		goal = lanes[1]
	elif not lanes.is_empty():
		goal = lanes[0]
	if not Game.has_match():
		return goal
	var home := Game.spawn_position_for(team)
	var dir := goal - home
	dir.y = 0.0
	if dir.length() < 0.5:
		return goal
	return goal - dir.normalized() * 8.0


func _focus_point(stamp: float) -> Vector3:
	var best := Vector3.ZERO
	var best_time := -999.0
	for key in contacts.keys():
		var c: Dictionary = contacts[key]
		if float(c["time"]) > best_time:
			best_time = float(c["time"])
			best = c["pos"]
	if best_time < stamp - 6.0:
		return _stage_point()
	return best


# --- cover -------------------------------------------------------------------

## The nearest spot that both breaks the threat's line to a chest and sits near `near`.
## Authored cover spots are exact; a map that ships none gets ring sampling around `near`,
## so the behaviour survives the next map without new data.
func find_cover(near: Vector3, threat: Vector3, max_dist: float = COVER_SEARCH, exclude: Array = []) -> Vector3:
	var space := _space()
	var eye := threat + Vector3.UP * 1.5
	var best := Vector3.ZERO
	var best_dist := 1e9
	for spot in _cover_spots():
		var pos: Vector3 = spot.get("pos", Vector3.ZERO)
		if _excluded(pos, exclude):
			continue
		var d := pos.distance_to(near)
		if d > max_dist or d >= best_dist:
			continue
		if not _blocks(space, eye, pos + Vector3.UP * 1.2):
			continue
		best = pos
		best_dist = d
		if d <= 3.0:
			break
	if best != Vector3.ZERO:
		return best
	if space == null:
		return Vector3.ZERO
	for i in RING_STEPS:
		var angle := TAU * float(i) / float(RING_STEPS)
		var flat := Vector3(cos(angle), 0.0, sin(angle))
		for r in RING_DISTANCES:
			var pos: Vector3 = near + flat * float(r)
			if _excluded(pos, exclude):
				continue
			if not _grounded(space, pos):
				continue
			if not _stand_free(space, pos):
				continue
			if not _blocks(space, eye, pos + Vector3.UP * 1.2):
				continue
			return pos
	return Vector3.ZERO


func _cover_spots() -> Array:
	var map := Game.map
	if map == null or not is_instance_valid(map):
		return []
	if map == _cover_map:
		return _cover_cache
	_cover_map = map
	_cover_cache = map.cover_spots() if map.has_method("cover_spots") else []
	return _cover_cache


func _space() -> PhysicsDirectSpaceState3D:
	if Game.world == null or not is_instance_valid(Game.world):
		return null
	return Game.world.get_world_3d().direct_space_state


func _blocks(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, to, Kit.WORLD_LAYER)
	return not space.intersect_ray(q).is_empty()


func _grounded(space: PhysicsDirectSpaceState3D, pos: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 1.5, pos - Vector3.UP * 3.0, Kit.WORLD_LAYER)
	return not space.intersect_ray(q).is_empty()


## A sampled point inside a crate breaks the line to the threat and is not cover at all,
## so the point has to have room for a body before it can count.
func _stand_free(space: PhysicsDirectSpaceState3D, pos: Vector3) -> bool:
	var probe := CapsuleShape3D.new()
	probe.radius = 0.36
	probe.height = 1.7
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.9)
	query.collision_mask = Kit.MOVE_MASK
	query.margin = 0.01
	return space.intersect_shape(query, 1).is_empty()


func _excluded(pos: Vector3, exclude: Array) -> bool:
	for p in exclude:
		var other: Vector3 = p
		if pos.distance_to(other) < 0.6:
			return true
	return false


# --- suppression -------------------------------------------------------------

func begin_suppression(pos: Vector3, seconds: float) -> void:
	suppress_point = pos
	suppress_until = now() + seconds


## True while a teammate's fire is actually landing near `pos`. Only the operators taking
## the angle off that fire get the tighter aim; the old code halved every bot's error for
## the whole team on one bot's trigger.
func is_suppressing(pos: Vector3, radius: float = 15.0) -> bool:
	return now() < suppress_until and suppress_point.distance_to(pos) <= radius


# --- queries ---------------------------------------------------------------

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
