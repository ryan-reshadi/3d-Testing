class_name BotBrain
extends RefCounted
## One bot's mind: sense -> decide -> steer -> shoot.
## Deliberately a small state machine plus utility scores, not a behaviour tree,
## so the debug overlay can explain every decision in one line.
##
## Every decision reads the squad's plan (SquadDirector.plan) rather than inventing its
## own: an entry only steps into an angle when the flank is in place and the cover bot is
## suppressing it, and a bot that is being shot at from two sides looks for a wall
## before it looks for another target.

enum State { ADVANCE, ENGAGE, PUSH, HOLD, RETREAT, REGROUP, COVER, SUPPRESS, DISENGAGE }

## Aim jitter: the aim wanders inside this band, in radians of angle at the target, at
## skill 0 and skill 1. It used to be 0.050/0.012 behind a 3/s wander rate, and the
## smoothing filter ate most of the band, so a default bot tracked a player it had just
## spotted almost perfectly and its first burst was usually the last word. The wider band
## and faster wander leave about a degree of wander: bursts still land and the squad still
## trades, but the opening second of a duel is winnable.
const AIM_ERROR_LOW := 0.10
const AIM_ERROR_HIGH := 0.028
## How fast that wander is followed, per second. Too slow and the smoothing filter eats the
## band (that was the old 3.0); too fast and the aim buzzes instead of drifting.
const AIM_WANDER_RATE := 12.0
## Seconds a freshly acquired target is safe from fire, and how fast the view slews onto
## it. Both were 0.55/0.16 and 6.0/13.0, which snapped a bot's aim onto a new contact.
const REACTION_LOW := 0.70
const REACTION_HIGH := 0.24
const SLEW_LOW := 4.5
const SLEW_HIGH := 10.5

## Teammates inside this radius push a bot apart, which is what keeps a pair from wedging
## itself in a doorway. Navigation avoidance cannot do it: the agent's avoidance needs a
## velocity callback this pawn owns, so the flag alone did nothing.
const SEPARATION_RADIUS := 1.6
const SEPARATION_WEIGHT := 0.9
## How far down the navigation path the bot steers: at the next corner it cuts the wall
## between them, at the far goal it clips the doorway on the way.
const LOOKAHEAD := 1.2
## How long a cover spot is trusted before it is looked up again.
const COVER_MEMORY := 2.0
const PEEK_HOLD := 0.8
const PEEK_TIME := 1.2
## The support works from the back of the squad: it stations this far behind the most
## forward teammate, and this far behind the ally it is mending.
const SUPPORT_TRAIL := 12.0
const HEAL_STANDOFF := 12.0
## A healer further than this from its patient is out of position and walks back to the
## rear station instead of pressing on with the assault.
const HEAL_REACH := 18.0
## Sprinting blocks the trigger outright (`Weapon.try_fire` refuses while sprinting), so a
## bot stops sprinting as soon as it has a live enemy inside this range. The old rule kept
## the assault sprinting into the bodies it was supposed to shoot and it arrived with the
## weapon shouldered and silent.
const SPRINT_FIRE_RANGE := 12.0
## A heal-only operator has nobody to shoot with, so an enemy this close is not an
## engagement: it gives ground and takes cover until the contact goes cold. Every weapon a
## Support carries mends, so without this its only options were to hold its station inside
## the enemy's face or to walk up to a body it could never answer.
const SUPPORT_BACKOFF := 22.0

## A bot calls a contact in at most once every this many seconds, and only one the squad has
## not been told about already (Pings refuses the duplicate). A squad that pings everything
## it sees is noise, and noise is worse than silence.
const PING_COOLDOWN := 8.0
## After a call the squad already had, the bot waits this long rather than its full cooldown.
const PING_RETRY := 2.5
## Only a contact this close to the bot is worth a callout.
const PING_RANGE := 45.0
## How far a bot will come to answer someone else's callout, and how far short of the marker
## it stops. The answer is a standoff on the squad's own side of the point: walking onto a
## marker is walking into whatever pre-aimed it.
const PING_ANSWER_RANGE := 45.0
const PING_STANDOFF := 8.0
## A healer leans toward the body that is calling contacts: keeping the squad's eyes alive
## is worth more than mending whoever happens to be nearest.
const HEAL_PING_BONUS := 1.8

var pawn: Pawn
var director: SquadDirector

var state: int = State.ADVANCE
var target: Pawn = null
## A wounded teammate to mend, for a support weapon. Null for every other class.
var patient: Pawn = null
var last_seen := Vector3.ZERO
var last_seen_time := -999.0
var reaction_left: float = 0.0
var waypoint := Vector3.ZERO
var has_waypoint: bool = false
var aim_error := Vector2.ZERO
var skill: float = 0.55
## The cover station this bot is working from, for the overlay and for its own steering.
var cover_goal := Vector3.ZERO
## True on the tick this bot is laying down cover fire.
var suppressing: bool = false

var agent: NavigationAgent3D
var _agent_ready: bool = false
var _burst_left: float = 0.0
var _burst_pause: float = 0.0
var _pause_left: float = 0.0
var _strafe_dir: float = 1.0
var _strafe_timer: float = 0.0
var _ability_cd: float = 0.0
var _ping_cd: float = 0.0
var _stuck_timer: float = 0.0
var _last_pos := Vector3.ZERO
var _crouch_hold: bool = false
var _tick: float = 0.0
var _repathed: bool = false
var _cover_point := Vector3.ZERO
var _cover_valid_until := -1.0
## The support's rear station. It holds its ground and only steps up when the entry has
## pulled clear of it: a station that follows the entry's live position makes the healer
## walk a chase it never wins, which reads as jitter and costs it the heals it is there for.
var _station := Vector3.ZERO
var _peek_timer: float = 0.0
var _peeking: bool = false


func _init(p_pawn: Pawn, p_director: SquadDirector) -> void:
	pawn = p_pawn
	director = p_director
	skill = clampf(Settings.bot_difficulty, 0.05, 1.0)
	aim_error = Vector2(randf_range(-0.02, 0.02), randf_range(-0.02, 0.02))
	_strafe_dir = 1.0 if randf() > 0.5 else -1.0
	waypoint = p_pawn.global_position


func state_name() -> String:
	return ["ADVANCE", "ENGAGE", "PUSH", "HOLD", "RETREAT", "REGROUP", "COVER", "SUPPRESS", "DISENGAGE"][state]


func think(delta: float, out: IntentSource) -> void:
	if pawn == null or not pawn.is_alive:
		return
	if pawn.weapon == null:
		return
	_tick += delta
	_burst_pause = maxf(0.0, _burst_pause - delta)
	_pause_left = maxf(0.0, _pause_left - delta)
	_ability_cd = maxf(0.0, _ability_cd - delta)
	_ping_cd = maxf(0.0, _ping_cd - delta)
	reaction_left = maxf(0.0, reaction_left - delta)

	_ensure_agent()
	_sense(delta)
	_decide(delta)
	_steer(out, delta)
	_aim(out, delta)
	_trigger(out, delta)
	_manage_weapons(out)
	_maybe_use_ultimate(out)


func _ensure_agent() -> void:
	if _agent_ready:
		return
	agent = NavigationAgent3D.new()
	agent.name = "NavAgent"
	agent.path_desired_distance = 0.7
	agent.target_desired_distance = 0.9
	agent.radius = 0.45
	agent.height = 1.7
	# No navigation avoidance: it needs a velocity callback this pawn never feeds, so the
	# flag only promised separation that never happened. `_separation` does the work.
	agent.max_speed = 7.0
	pawn.add_child(agent)
	agent.target_position = pawn.global_position
	_agent_ready = true
	_last_pos = pawn.global_position


func _sense(_delta: float) -> void:
	if target != null and (not is_instance_valid(target) or not target.is_alive):
		target = null

	var best: Pawn = null
	var best_dist := 1e9
	var close: Pawn = null
	var close_dist := 10.0
	for raw_enemy in Game.enemies_of(pawn.team):
		var enemy := raw_enemy as Pawn
		if enemy == null or not enemy.is_alive:
			continue
		var dist: float = pawn.global_position.distance_to(enemy.global_position)
		if dist > 70.0:
			continue
		if not _can_see(enemy):
			continue
		if dist < best_dist:
			best = enemy
			best_dist = dist
		if dist < close_dist:
			close = enemy
			close_dist = dist

	# Focus fire: same target as the rest of the squad unless something is close enough to
	# be a threat on its own.
	if close != null:
		best = close
	else:
		var focus := director.focus_target()
		if focus != null and focus != best and focus.is_alive and _can_see(focus):
			best = focus

	if best != null:
		if best != target:
			reaction_left = lerpf(REACTION_LOW, REACTION_HIGH, skill)
			target = best
		last_seen = best.global_position
		last_seen_time = _tick
		director.report_contact(best, best.global_position)
		_maybe_ping(best)
		# A cover bot that can see an enemy is doing its job: call the suppression window
		# the rest of the squad reads before it steps out.
		if director.role_for(pawn.slot) == SquadDirector.ROLE_COVER:
			director.begin_suppression(best.global_position, 2.5)
	else:
		if target != null and _tick - last_seen_time > 4.0:
			target = null

	# Support weapons cannot hurt anyone, so the bot looks for someone to heal instead
	# of an enemy: the worst wound within reach and line of sight wins.
	patient = _find_patient() if _healer() else null


## True for an operator whose weapon mends allies. A Warden in the support role carries a
## gun, so it still shoots: it just does it from the same rear station. This is the operator
## question, not the weapon question, so a healer keeps reading patients while it has a
## different weapon out.
func _healer() -> bool:
	if pawn.stats != null and pawn.stats.heal > 0.0:
		return true
	return pawn.stats_primary != null and pawn.stats_primary.heal > 0.0


## True when nothing in the kit can hurt anyone: every weapon this operator carries mends.
## Such a bot has no shot to take at all, so `_decide` gives it ground instead of a fight,
## and the fire gate never has to pretend a heal beam is an answer.
func _unarmed() -> bool:
	if pawn.stats_primary == null or pawn.stats_primary.heal <= 0.0:
		return false
	return pawn.stats_secondary == null or pawn.stats_secondary.heal > 0.0


## The unarmed case that needs a decision: no patient to mend and a live threat in reach.
func _unarmed_backing() -> bool:
	if not _unarmed() or patient != null:
		return false
	var threat := _threat_point()
	return threat != Vector3.ZERO and pawn.global_position.distance_to(threat) <= SUPPORT_BACKOFF


func _find_patient() -> Pawn:
	var best: Pawn = null
	var best_score := 0.0
	var eye := pawn.get_eye_position()
	var space := pawn.get_world_3d().direct_space_state
	for raw_mate in Game.pawns_of(pawn.team):
		var mate := raw_mate as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		var missing: float = mate.health.max_hp - mate.health.hp
		if missing < 5.0:
			continue
		var dist: float = pawn.global_position.distance_to(mate.global_position)
		if dist > 30.0:
			continue
		var q := PhysicsRayQueryParameters3D.create(eye, mate.get_chest_position(), Kit.WORLD_LAYER)
		if not space.intersect_ray(q).is_empty():
			continue
		var score := missing / maxf(4.0, dist)
		# The body doing the calling is the body the squad is working off: keeping it
		# standing matters more than mending the nearest scrape.
		if director.ping_from(mate.slot):
			score *= HEAL_PING_BONUS
		if score > best_score:
			best_score = score
			best = mate
	return best


# --- callouts ----------------------------------------------------------------

## Calls a contact in when it is news. `Pings.place` refuses a body or a patch of ground the
## squad already has, so this can be tried every time a bot sees someone: a player holding
## the key, three bots looking at the same enemy and a healer calling a street all collapse
## to one marker, and the cooldown is the only other limiter.
func _maybe_ping(enemy: Pawn) -> void:
	if enemy == null or not enemy.is_alive or _ping_cd > 0.0:
		return
	if pawn.global_position.distance_to(enemy.global_position) > PING_RANGE:
		return
	if Game.place_ping(pawn.team, pawn.slot, pawn.display_name, enemy.global_position, enemy.slot, true):
		_ping_cd = PING_COOLDOWN
	else:
		_ping_cd = PING_RETRY


## Whether this bot is in a position to answer a callout at all. A ping is a nudge, not an
## order: a bot that is fighting, hurt, alone or already committed keeps doing its job, and
## the support stays on the rear line it is supposed to hold.
func answers_ping() -> bool:
	if not director.has_ping():
		return false
	if state != State.ADVANCE and state != State.HOLD:
		return false
	if director.role_for(pawn.slot) == SquadDirector.ROLE_SUPPORT:
		return false
	if pawn.health.ratio() < 0.5 or _under_fire():
		return false
	if director.last_alive() or director.plan_phase() == SquadDirector.PLAN_RESET:
		return false
	if pawn.global_position.distance_to(director.ping_target()) > PING_ANSWER_RANGE:
		return false
	# A contact of the bot's own wins: nobody is told about a street while the bot is
	# already trading shots with someone.
	if target != null and _tick - last_seen_time < 1.0:
		return false
	return true


## Where the squad answers a callout from: a standoff on its own side of the marker, behind
## cover if there is any within reach. Looking from a place the squad already holds beats
## walking onto the marker, which is where the thing that placed it is waiting.
func _ping_approach() -> Vector3:
	var point := director.ping_target()
	var home := Game.spawn_position_for(pawn.team) - point
	home.y = 0.0
	var axis := home.normalized() if home.length() > 0.5 else Vector3.ZERO
	var standoff: Vector3 = point + axis * PING_STANDOFF
	var cover := director.find_cover(standoff, point, 6.0, [pawn.global_position])
	return cover if cover != Vector3.ZERO else standoff


func _can_see(enemy: Pawn) -> bool:
	var eye := pawn.get_eye_position()
	var point := enemy.get_chest_position()
	var to := point - eye
	var dist := to.length()
	if dist > 70.0:
		return false
	var forward := -pawn.global_transform.basis.z
	if dist > 6.0 and forward.dot(to.normalized()) < 0.15 and state != State.ENGAGE:
		return false
	var space := pawn.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(eye, point, Kit.WORLD_LAYER)
	return space.intersect_ray(q).is_empty()


func _decide(_delta: float) -> void:
	var hp := pawn.health.ratio()
	var role := director.role_for(pawn.slot)
	var visible := target != null and _tick - last_seen_time < 0.4
	var contact := director.has_recent_contact(4.0)

	_crouch_hold = false
	suppressing = false

	# 1. Being beaten: break the fight and put a wall between the shooter and the chest.
	if _should_disengage():
		_commit_state(State.DISENGAGE)
		return
	# 2. Wounded with no push to support: take the angle from cover, not from the open.
	if hp < 0.45 and _under_fire() and not director.is_executing():
		_commit_state(State.COVER)
		return
	# 3. A healer that has lost its patient is out of position: walk back to the rear
	# station rather than pressing on with the assault.
	if _healer() and patient != null and pawn.global_position.distance_to(patient.global_position) > HEAL_REACH:
		_commit_state(State.HOLD)
		return
	# 4. A heal-only operator cannot answer the enemy in front of it, so it does not hold
	# its ground there: with nobody to mend it gives ground to cover and stays there until
	# the contact goes cold. Holding the station instead is the Support loitering in the
	# enemy's face that neither side could break.
	if _unarmed_backing():
		_commit_state(State.COVER)
		return
	if visible and hp > 0.3:
		if director.is_executing() and (role == SquadDirector.ROLE_ENTRY or role == SquadDirector.ROLE_FLANK):
			_commit_state(State.PUSH)
		elif role == SquadDirector.ROLE_SUPPORT:
			# The support fights from behind the squad, not in front of it: it keeps the rear
			# station and mends from there instead of closing on the enemy like the assault.
			_commit_state(State.HOLD)
		else:
			_commit_state(State.ENGAGE)
		# A badly hurt operator fights from behind something, but only once it is actually
		# taking fire: dropping into cover at 55% made three of four bots stop contesting
		# the angle, and with no health regeneration a round could stall at 50% each side.
		if hp < 0.4 and _under_fire() and not director.is_executing() and _cover_in_reach():
			_commit_state(State.COVER)
		return
	if contact:
		if role == SquadDirector.ROLE_COVER and director.should_suppress(pawn.slot):
			_commit_state(State.SUPPRESS)
		elif role == SquadDirector.ROLE_SUPPORT and hp < 0.6 and _cover_in_reach():
			_commit_state(State.COVER)
		elif director.is_executing() and (role == SquadDirector.ROLE_ENTRY or role == SquadDirector.ROLE_FLANK):
			_commit_state(State.PUSH)
		else:
			_commit_state(State.HOLD)
			_crouch_hold = true
		return
	# No contact: a lone survivor holds an angle instead of hunting the last enemy.
	if director.last_alive():
		_commit_state(State.HOLD)
		_crouch_hold = true
		return
	_commit_state(State.ADVANCE)


## State changes that also refresh what the state needs: a cover station, or none.
func _commit_state(next_state: int) -> void:
	_set_state(next_state)
	if next_state == State.COVER or next_state == State.DISENGAGE:
		cover_goal = _ensure_cover()
	else:
		cover_goal = Vector3.ZERO


func _set_state(next_state: int) -> void:
	if state != next_state:
		state = next_state
		has_waypoint = false
		_stuck_timer = 0.0
		_repathed = false
		_cover_valid_until = -1.0
		_cover_point = Vector3.ZERO
		_peek_timer = 0.0
		_peeking = false


## Two enemies on top of a bot and no teammate near it is not a duel to win: it is an angle
## to leave. The old retreat only fired on a *visible* target and only ran to the spawn.
func _should_disengage() -> bool:
	var hp := pawn.health.ratio()
	if hp < 0.4 and _under_fire() and not director.last_alive():
		return true
	if director.last_alive():
		return hp < 0.3 and _under_fire()
	return director.local_advantage(pawn.global_position, 14.0) < -1


## Shot at in the last two seconds, whoever fired.
func _under_fire() -> bool:
	if pawn.health == null or pawn.health.last_damage_time < 0.0:
		return false
	var since := Time.get_ticks_msec() / 1000.0 - pawn.health.last_damage_time
	return since >= 0.0 and since <= 2.0


## Where the danger is coming from: the body that shot last while the hits are fresh, then
## the last seen contact, then the squad's contact point.
func _threat_point() -> Vector3:
	if _under_fire() and pawn.health.last_attacker is Pawn:
		var attacker := pawn.health.last_attacker as Pawn
		if is_instance_valid(attacker) and attacker.is_alive:
			return attacker.global_position
	if _tick - last_seen_time < 6.0 and last_seen != Vector3.ZERO:
		return last_seen
	return director.contact_point()


func _ensure_cover() -> Vector3:
	if _cover_valid_until > _tick and _cover_point != Vector3.ZERO:
		return _cover_point
	var spot := director.find_cover(pawn.global_position, _threat_point(), SquadDirector.COVER_SEARCH, [pawn.global_position])
	if spot == Vector3.ZERO:
		# No wall to use: fall back to the role's own station instead of standing still.
		spot = director.claim_for(pawn.slot)
		if spot == Vector3.ZERO:
			spot = pawn.global_position
		# That station is where the squad is supposed to stand, which for an operator that
		# cannot shoot is the enemy's face. Its cover is the backoff point instead.
		if _unarmed_backing():
			spot = _pushed_back(spot)
	_cover_point = spot
	_cover_valid_until = _tick + COVER_MEMORY
	return _cover_point


func _cover_in_reach(max_dist: float = 12.0) -> bool:
	var spot := _ensure_cover()
	return spot != Vector3.ZERO and spot.distance_to(pawn.global_position) <= max_dist


func _preferred_range() -> float:
	var arch := pawn.stats.archetype
	match arch:
		"shotgun":
			return 5.0
		"smg":
			return 9.0
		"pistol":
			return 11.0
		"ar":
			return 17.0
		"arc":
			return 18.0
		"lmg":
			return 20.0
		"dmr":
			return 26.0
		"sniper":
			return 34.0
		"beam":
			return 15.0
		"burst":
			return 9.0
		"dart":
			return 26.0
	return 16.0


func _steer(out: IntentSource, delta: float) -> void:
	if agent == null:
		_ensure_agent()
	var goal := _goal_point()
	if agent != null and (not has_waypoint or goal.distance_to(waypoint) > 2.0):
		waypoint = goal
		has_waypoint = true
		agent.target_position = waypoint

	var dir := _path_direction()
	if dir == Vector3.ZERO:
		var to := waypoint - pawn.global_position
		to.y = 0.0
		if to.length() > 0.1:
			dir = to.normalized()

	if state == State.ENGAGE and target != null:
		# Combat footwork: close to preferred range, then strafe instead of standing still.
		var flat := target.global_position - pawn.global_position
		flat.y = 0.0
		var dist := flat.length()
		var preferred := _preferred_range()
		var forward := flat.normalized()
		var side := Vector3(-forward.z, 0.0, forward.x) * _strafe_dir
		_strafe_timer += delta
		if _strafe_timer > 1.4:
			_strafe_timer = 0.0
			_strafe_dir = -_strafe_dir
			side = -side
		dir = side
		if dist > preferred + 3.0:
			dir += forward * 0.9
		elif dist < preferred - 3.0:
			dir -= forward * 0.9
	elif state == State.COVER and cover_goal != Vector3.ZERO:
		if pawn.global_position.distance_to(cover_goal) > 1.4:
			# Still walking to the wall: path there, do not peek yet.
			_peeking = false
			_crouch_hold = false
		else:
			dir = _peek_step(delta)
	elif state == State.SUPPRESS:
		# Cover fire is fired from the station, not while still sliding into it.
		if pawn.global_position.distance_to(waypoint) < 1.4:
			dir = Vector3.ZERO
	elif state == State.HOLD and pawn.global_position.distance_to(waypoint) < 1.2:
		dir = Vector3.ZERO

	dir += _separation()
	var sharp := _sharp_turn(dir)
	if dir.length() < 0.05:
		out.move_dir = Vector2.ZERO
	else:
		var local := dir.normalized().rotated(Vector3.UP, -pawn.yaw)
		out.move_dir = Vector2(local.x, local.z).normalized()

	# Role speeds: only the assault sprints, and only when the plan says so.
	var role := director.role_for(pawn.slot)
	var wants_sprint := state == State.DISENGAGE or state == State.RETREAT
	if not wants_sprint and role != SquadDirector.ROLE_COVER and role != SquadDirector.ROLE_SUPPORT:
		if state == State.ADVANCE and not director.has_recent_contact(6.0):
			wants_sprint = true
		elif state == State.PUSH and director.is_executing():
			wants_sprint = true
	if sharp or _target_in_sprint_range():
		wants_sprint = false
	out.wish_sprint = wants_sprint
	# Crouch at the station, not on the way to it: a squad that crouch-walks to its own
	# stations crosses the map at 2.6 m/s and loses the round before it arrives.
	var at_station := pawn.global_position.distance_to(waypoint) < 2.5
	out.wish_crouch = (state == State.HOLD or state == State.SUPPRESS) and at_station
	if state == State.COVER:
		out.wish_crouch = _crouch_hold

	# Unstick: re-path first, step aside next, hop only as a last resort.
	if Vector2(pawn.velocity.x, pawn.velocity.z).length() < 0.4 and out.move_dir.length() > 0.1:
		_stuck_timer += delta
		if _stuck_timer > 0.6 and not _repathed:
			_repathed = true
			has_waypoint = false
		if _stuck_timer > 1.6:
			out.wish_jump = true
			_strafe_dir = -_strafe_dir
			_stuck_timer = 0.0
			_repathed = false
	else:
		_stuck_timer = 0.0
		_repathed = false
	if state == State.RETREAT:
		out.wish_jump = false


## Crouch behind the wall, then stand and step out for a window. A bot that only crouches
## is a target that never shoots; one that never crouches is not using the cover at all.
func _peek_step(delta: float) -> Vector3:
	_peek_timer += delta
	if _peek_timer > PEEK_HOLD + PEEK_TIME:
		_peek_timer = 0.0
	_peeking = _peek_timer > PEEK_HOLD
	_crouch_hold = not _peeking
	if not _peeking or target == null:
		return Vector3.ZERO
	var flat := target.global_position - pawn.global_position
	flat.y = 0.0
	if flat.length() < 0.1:
		return Vector3.ZERO
	return Vector3(-flat.z, 0.0, flat.x).normalized() * _strafe_dir * 0.8


## Direction toward the point on the path one lookahead ahead of the bot's *projection*
## onto it. Aiming at the next corner made a bot that had just passed that corner drive
## back toward it, which is why a squad crawled out of its own spawn at a third of a walk.
func _path_direction() -> Vector3:
	if agent == null or not agent.is_inside_tree() or agent.is_navigation_finished():
		return Vector3.ZERO
	var path := agent.get_current_navigation_path()
	if path.size() < 2:
		return Vector3.ZERO
	var pos := pawn.global_position

	# Closest segment to the bot, and where along it the bot actually is.
	var best_i := 0
	var best_t := 0.0
	var best_d := 1e9
	for i in range(path.size() - 1):
		var a: Vector3 = path[i]
		var b: Vector3 = path[i + 1]
		var ab := b - a
		ab.y = 0.0
		var len2 := ab.length_squared()
		var t := 0.0
		if len2 > 0.0001:
			t = clampf((pos - a).dot(ab) / len2, 0.0, 1.0)
		var d := (a + ab * t).distance_to(pos)
		if d < best_d:
			best_d = d
			best_i = i
			best_t = t

	# Walk that lookahead forward along the path.
	var remaining := LOOKAHEAD
	var seg_i := best_i
	var seg_t := best_t
	while seg_i < path.size() - 1:
		var a2: Vector3 = path[seg_i]
		var b2: Vector3 = path[seg_i + 1]
		var seg := b2 - a2
		var seg_len := seg.length()
		if seg_len < 0.001:
			seg_i += 1
			seg_t = 0.0
			continue
		var left := seg_len * (1.0 - seg_t)
		if left >= remaining:
			var target := a2 + seg * (seg_t + remaining / seg_len)
			var to := target - pos
			to.y = 0.0
			return to.normalized() if to.length() > 0.05 else Vector3.ZERO
		remaining -= left
		seg_i += 1
		seg_t = 0.0
	var end_point: Vector3 = path[path.size() - 1]
	var to_end := end_point - pos
	to_end.y = 0.0
	return to_end.normalized() if to_end.length() > 0.05 else Vector3.ZERO


func _sharp_turn(dir: Vector3) -> bool:
	var vel := Vector3(pawn.velocity.x, 0.0, pawn.velocity.z)
	if vel.length() < 1.0 or dir.length() < 0.1:
		return false
	return rad_to_deg(vel.normalized().angle_to(dir.normalized())) > 60.0


## Where the support works from. Every other role holds the claim the director gave it; the
## support stands twelve metres behind the entry's shoulder and mends from there, so the
## squad's healer is never the body that meets the enemy first.
func _hold_station() -> Vector3:
	var claim := director.claim_for(pawn.slot)
	if director.role_for(pawn.slot) != SquadDirector.ROLE_SUPPORT:
		return claim if claim != Vector3.ZERO else pawn.global_position
	var axis := _advance_axis()
	var line := _entry_line()
	if line == Vector3.ZERO:
		return claim if claim != Vector3.ZERO else pawn.global_position
	# Leash: hold the ground already taken, and step up only once the entry has pulled a
	# good distance clear of it.
	if _station == Vector3.ZERO or _behind(_station, line, axis) < 2.0:
		_station = line - axis * SUPPORT_TRAIL
	elif (line - _station).dot(axis) > SUPPORT_TRAIL + 2.0:
		_station = line - axis * SUPPORT_TRAIL
	if patient != null and is_instance_valid(patient) and patient.is_alive:
		# Follow the patient when it has walked out of reach, but only to a spot that is
		# still behind the entry: the healer comes back for the wounded, never forward.
		var heel := patient.global_position - axis * HEAL_STANDOFF
		if _behind(heel, line, axis) >= 2.0 \
				and _station.distance_to(patient.global_position) > HEAL_REACH - 3.0 \
				and heel.distance_to(_station) > 2.0:
			_station = heel
	return _station


## A point moved out along the line it already sits on, until it is a backoff's worth away
## from the threat: the healer gives ground without inventing a station somewhere else.
func _pushed_back(station: Vector3) -> Vector3:
	var threat := _threat_point()
	if threat == Vector3.ZERO:
		return station
	var away := station - threat
	away.y = 0.0
	if away.length() < 0.5:
		away = -_advance_axis()
	var point := threat + away.normalized() * SUPPORT_BACKOFF
	point.y = station.y
	return point


## How far a point sits behind a reference body along the advance axis (positive is behind).
func _behind(point: Vector3, reference: Vector3, axis: Vector3) -> float:
	return (reference - point).dot(axis)


## The entry's shoulder: the line the support works behind. Falls back to the body nearest
## the threat when the entry is down, so the healer still has a line to stand behind.
func _entry_line() -> Vector3:
	for raw_mate in Game.pawns_of(pawn.team):
		var mate := raw_mate as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		if director.role_for(mate.slot) == SquadDirector.ROLE_ENTRY:
			return mate.global_position
	return _front_teammate()


## The axis the squad advances along, home -> enemy spawn: "behind" means "toward home".
func _advance_axis() -> Vector3:
	var axis := Game.spawn_position_for(1 - pawn.team) - Game.spawn_position_for(pawn.team)
	axis.y = 0.0
	if axis.length() < 0.5:
		axis = _threat_point() - pawn.global_position
		axis.y = 0.0
	return axis.normalized() if axis.length() > 0.1 else Vector3(0.0, 0.0, -1.0)


## The living teammate closest to the threat: the line the support stays behind.
func _front_teammate() -> Vector3:
	var threat := _threat_point()
	if threat == Vector3.ZERO:
		return Vector3.ZERO
	var best := Vector3.ZERO
	var best_d := 1e9
	for raw_mate in Game.pawns_of(pawn.team):
		var mate := raw_mate as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		var d: float = mate.global_position.distance_to(threat)
		if d < best_d:
			best_d = d
			best = mate.global_position
	return best


## True while there is an enemy close enough that the sprint would cost shots: running is
## for closing the distance, not for crossing the last few metres of it.
func _target_in_sprint_range() -> bool:
	if target == null or not target.is_alive:
		return false
	return pawn.global_position.distance_to(target.global_position) <= SPRINT_FIRE_RANGE


## Teammates within arm's reach push a bot sideways, which is what stops a pair from
## walking into the same doorway and wedging.
func _separation() -> Vector3:
	var push := Vector3.ZERO
	for raw_mate in Game.pawns_of(pawn.team):
		var mate := raw_mate as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		var away := pawn.global_position - mate.global_position
		away.y = 0.0
		var d := away.length()
		if d < 0.05 or d >= SEPARATION_RADIUS:
			continue
		push += away.normalized() * (1.0 - d / SEPARATION_RADIUS)
	return push * SEPARATION_WEIGHT


func _goal_point() -> Vector3:
	match state:
		State.ENGAGE:
			if target != null:
				var flat := target.global_position - pawn.global_position
				flat.y = 0.0
				var preferred := _preferred_range()
				if flat.length() > preferred + 2.0:
					return target.global_position
				if flat.length() < preferred - 4.0:
					return pawn.global_position + flat.normalized() * 6.0
			return pawn.global_position
		State.PUSH:
			if target != null:
				return target.global_position
			if last_seen != Vector3.ZERO and director.is_pushing():
				return last_seen
			if director.push_point != Vector3.ZERO:
				return director.push_point
			return director.claim_for(pawn.slot)
		State.HOLD:
			# A held bot is the one with the spare attention: a callout moves its station
			# when it has nothing of its own to watch.
			if answers_ping():
				return _ping_approach()
			return _hold_station()
		State.COVER:
			return cover_goal if cover_goal != Vector3.ZERO else pawn.global_position
		State.SUPPRESS:
			var station := director.claim_for(pawn.slot)
			return station if station != Vector3.ZERO else pawn.global_position
		State.DISENGAGE:
			if cover_goal != Vector3.ZERO:
				return cover_goal
			return _nearest_teammate_point()
		State.RETREAT:
			return Game.spawn_position_for(pawn.team)
		State.REGROUP:
			var anchor := director.anchor()
			return anchor if anchor != Vector3.ZERO else _nearest_teammate_point()
		_:
			# Unengaged and in good shape: a callout is worth moving on. This is the whole of
			# the "push or reinforce" nudge — the state stays ADVANCE, only the goal moves.
			if answers_ping():
				return _ping_approach()
			# The support advances with the squad's own line, never to a station of its own
			# out in front of it: a claim measured off the objective ran the healer past a
			# slow entry and into the fight during a sweep.
			if director.role_for(pawn.slot) == SquadDirector.ROLE_SUPPORT:
				return _hold_station()
			var lane := director.claim_for(pawn.slot)
			if lane == Vector3.ZERO and not director.lanes.is_empty():
				lane = director.lanes[pawn.slot % director.lanes.size()]
			return lane


func _nearest_teammate_point() -> Vector3:
	var best := pawn.global_position
	var best_d := 1e9
	for raw_mate in Game.pawns_of(pawn.team):
		var mate := raw_mate as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		var d: float = pawn.global_position.distance_to(mate.global_position)
		if d < best_d:
			best_d = d
			best = mate.global_position
	return best


## The jitter the current aim carries, in radians. `settle` is how long the bot has held
## the angle (0 for a target it just spotted, 1 for one it has tracked): a held angle
## tightens by 70% but never becomes perfect, so a bot cannot out-snap a player who
## breaks the line or re-peeks from a new spot.
func aim_error_scale(settle: float = 0.0) -> float:
	return lerpf(AIM_ERROR_LOW, AIM_ERROR_HIGH, skill) * (1.0 - clampf(settle, 0.0, 1.0) * 0.7)


func _aim(out: IntentSource, delta: float) -> void:
	var eye := pawn.get_eye_position()
	var point := eye + (-pawn.global_transform.basis.z) * 20.0
	var speed := 1.0
	var healing := patient != null and is_instance_valid(patient) and patient.is_alive \
		and pawn.stats != null and pawn.stats.heal > 0.0

	if healing:
		point = patient.get_chest_position()
		speed = 9.0
	elif target != null and target.is_alive and _tick - last_seen_time < 4.0:
		# The same point the fire gate measures against, or the two disagree at arm's length.
		point = _aim_point(target)
		speed = lerpf(SLEW_LOW, SLEW_HIGH, skill)
		# Error shrinks the longer the bot holds the angle.
		var settle := clampf((_tick - last_seen_time) / 1.2, 0.0, 1.0)
		var err_scale := aim_error_scale(settle)
		# Cover fire tightens the aim of the operator taking the angle off it, and nobody
		# else: the old rule halved every bot's error on the team off one bot's trigger.
		var role := director.role_for(pawn.slot)
		var supported := (role == SquadDirector.ROLE_ENTRY or role == SquadDirector.ROLE_FLANK) \
			and director.is_suppressing(target.global_position)
		if supported:
			err_scale *= 0.6
		aim_error = aim_error.lerp(
			Vector2(randf_range(-err_scale, err_scale), randf_range(-err_scale, err_scale)),
			clampf(delta * AIM_WANDER_RATE, 0.0, 1.0)
		)
	elif state == State.SUPPRESS and director.has_recent_contact(6.0):
		# Cover fire is aimed at where the enemy was, which is the point of it.
		point = director.contact_point() + Vector3(0.0, 1.2, 0.0)
		speed = lerpf(SLEW_LOW, SLEW_HIGH, skill)
	elif director.has_recent_contact(6.0):
		point = director.contact_point() + Vector3(0, 1.4, 0)
		speed = 4.0

	var to := point - eye
	if to.length() < 0.1:
		return
	var yaw_target := atan2(-to.x, -to.z) + aim_error.x
	var pitch_target := asin(clampf(to.normalized().y, -1.0, 1.0)) + aim_error.y
	out.absolute_aim = true
	out.aim_yaw = yaw_target
	out.aim_pitch = clampf(pitch_target, -1.3, 1.3)
	out.aim_speed = speed
	pawn.aim_debug = patient if healing else target


func _should_headshot() -> bool:
	if target == null:
		return false
	var dist := pawn.global_position.distance_to(target.global_position)
	return dist < 22.0 and skill > 0.45


## The point the weapon is actually levelled at: the head when this bot is going for one,
## the chest otherwise. `_aim` and the fire gate both have to use it. The gate used to
## measure the chest while `_aim` put the reticle on the head, and at arm's length the two
## are 15-28 degrees apart — far outside the 3-10 degree firing tolerance — so two bots that
## had closed on each other held fire permanently and circled instead of shooting.
func _aim_point(enemy: Pawn) -> Vector3:
	if enemy == null:
		return Vector3.ZERO
	return enemy.get_head_position() if _should_headshot() else enemy.get_chest_position()


func _trigger(out: IntentSource, delta: float) -> void:
	out.wish_ads = state == State.ENGAGE or state == State.HOLD or _should_scope()
	out.wish_fire = false
	out.wish_fire_pressed = false

	if pawn.stats != null and pawn.stats.heal > 0.0:
		_trigger_heal(out)
		_maybe_use_ability(out)
		return

	if state == State.SUPPRESS:
		_trigger_suppression(out, delta)
		_maybe_use_ability(out)
		return

	if target == null or not target.is_alive or reaction_left > 0.0:
		_maybe_use_ability(out)
		return
	if _tick - last_seen_time > 0.6:
		_maybe_use_ability(out)
		return
	if not _can_see(target):
		_maybe_use_ability(out)
		return

	var dist: float = pawn.global_position.distance_to(target.global_position)
	# Leaving a fight means leaving it: no standing still to trade with two enemies.
	if state == State.DISENGAGE and dist > 12.0:
		_maybe_use_ability(out)
		return
	var max_range := _preferred_range() * 2.4
	if dist > max_range:
		return
	if _pause_left > 0.0:
		_maybe_use_ability(out)
		return

	var forward := -pawn.global_transform.basis.z
	var need := (_aim_point(target) - pawn.get_eye_position()).normalized()
	var angle := rad_to_deg(forward.angle_to(need))
	var tolerance := lerpf(9.0, 3.0, skill) + (4.0 if state == State.PUSH else 0.0)
	if angle > tolerance:
		return

	# Burst discipline: hold the trigger inside a burst window, then breathe.
	if _burst_left <= 0.0:
		_burst_left = randf_range(0.35, 0.6) + skill * 0.3
	out.wish_fire = true
	if not pawn.stats.automatic:
		out.wish_fire_pressed = true
	_burst_left -= delta
	if _burst_left <= 0.0:
		_pause_left = randf_range(0.15, 0.4) * (1.5 - skill)
	_maybe_use_ability(out)


## Cover fire: the cover bot keeps the contact's head down while the entry takes the angle.
## It fires at the last known position rather than at nothing, in short bursts, and keeps a
## quarter of the magazine back to defend itself with afterwards.
func _trigger_suppression(out: IntentSource, delta: float) -> void:
	var point := director.contact_point()
	if point == Vector3.ZERO or _pause_left > 0.0:
		return
	if pawn.weapon == null or pawn.weapon.ammo <= 0 or pawn.weapon.reloading:
		return
	if float(pawn.weapon.ammo) / float(maxi(1, pawn.stats.mag_size)) < 0.25:
		return
	var to := point + Vector3.UP * 1.2 - pawn.get_eye_position()
	if to.length() > _preferred_range() * 2.4:
		return
	var forward := -pawn.global_transform.basis.z
	if rad_to_deg(forward.angle_to(to.normalized())) > 18.0:
		return
	if _burst_left <= 0.0:
		_burst_left = randf_range(0.4, 0.65)
	out.wish_fire = true
	if not pawn.stats.automatic:
		out.wish_fire_pressed = true
	_burst_left -= delta
	if _burst_left <= 0.0:
		_pause_left = randf_range(0.5, 0.9) * (1.5 - skill)
	suppressing = true
	director.begin_suppression(point, 1.2)


func _should_scope() -> bool:
	if target == null:
		return false
	return pawn.global_position.distance_to(target.global_position) > 18.0


## Support fire: hold the trigger only while a wounded teammate is under the reticle
## and in range. There is no burst rhythm to keep, because the shot heals instead.
func _trigger_heal(out: IntentSource) -> void:
	out.wish_ads = false
	if patient == null or not is_instance_valid(patient) or not patient.is_alive:
		return
	if not _can_see(patient):
		return
	var dist: float = pawn.global_position.distance_to(patient.global_position)
	if dist > _preferred_range() * 2.2:
		return
	var forward := -pawn.global_transform.basis.z
	var need := (patient.get_chest_position() - pawn.get_eye_position()).normalized()
	if rad_to_deg(forward.angle_to(need)) > lerpf(10.0, 4.0, skill):
		return
	out.wish_fire = true
	if not pawn.stats.automatic:
		out.wish_fire_pressed = true


## Fall back to the secondary when the primary is empty or reloading at close
## range, and return to the primary once it is back in the fight.
func _manage_weapons(out: IntentSource) -> void:
	if pawn.weapons.size() < 2 or Game.is_frozen() or pawn.swap_lock > 0.0:
		return
	# A support keeps the heal weapon up come what may: swapping to a sidearm stops the
	# mending, which is the one job the rear line exists for.
	if pawn.stats_primary != null and pawn.stats_primary.heal > 0.0:
		if pawn.active_weapon_index != 0 and pawn.weapons[0] != null and not pawn.weapons[0].reloading:
			out.wish_weapon = IntentSource.WEAPON_PRIMARY
		return
	var primary: Weapon = pawn.weapons[0]
	var secondary: Weapon = pawn.weapons[1]
	if primary == null or secondary == null:
		return
	var dist := 999.0
	if target != null and target.is_alive:
		dist = pawn.global_position.distance_to(target.global_position)
	if pawn.active_weapon_index == 0:
		if (primary.ammo <= 0 or primary.reloading) and dist < 15.0 and secondary.ammo > 0:
			out.wish_weapon = IntentSource.WEAPON_SECONDARY
	elif primary.ammo > 0 and not primary.reloading and dist > 15.0:
		out.wish_weapon = IntentSource.WEAPON_PRIMARY


func _maybe_use_ultimate(out: IntentSource) -> void:
	if pawn.ultimate == null or not pawn.ultimate.is_ready() or Game.is_frozen():
		return
	var u: UltimateDef = pawn.ultimate.def
	if u == null or not Game.is_live():
		return
	var dist := 999.0
	if target != null and target.is_alive:
		dist = pawn.global_position.distance_to(target.global_position)
	var nearby := 0
	for enemy in Game.enemies_of(pawn.team):
		if enemy.is_alive and pawn.global_position.distance_to(enemy.global_position) <= maxf(8.0, u.radius):
			nearby += 1
	var hp := pawn.health.ratio()
	match u.kind:
		"quake":
			if nearby >= 2:
				out.wish_ultimate = true
		"bastion":
			if (state == State.HOLD or state == State.SUPPRESS) and director.has_recent_contact(4.0):
				out.wish_ultimate = true
		"rush":
			if target != null and dist > 8.0:
				out.wish_ultimate = true
		"deadeye":
			if target != null and dist > 15.0:
				out.wish_ultimate = true
		"resupply":
			if hp < 0.7 and director.has_recent_contact(4.0):
				out.wish_ultimate = true
		"swarm":
			if state == State.ADVANCE or director.is_executing():
				out.wish_ultimate = true
		"oracle":
			if director.has_recent_contact(5.0):
				out.wish_ultimate = true
		"rail":
			if target != null and dist > 20.0:
				out.wish_ultimate = true


func _maybe_use_ability(out: IntentSource) -> void:
	if pawn.abilities == null or Game.is_frozen():
		return
	# Charge abilities are held, not pressed: a Support keeps the beam on a patient while
	# the bar lasts, which starts and stops on the same key a cooldown ability uses.
	for i in pawn.abilities.slots.size():
		var charge_def: GadgetDef = pawn.abilities.slot(i)
		if charge_def != null and charge_def.kind == "medbeam":
			out.ability_held[i] = pawn.abilities.ready(i) and patient != null \
				and pawn.global_position.distance_to(patient.global_position) < 20.0
	if _ability_cd > 0.0:
		return
	_ability_cd = randf_range(2.5, 5.0)

	var hp := pawn.health.ratio()
	var role := director.role_for(pawn.slot)
	var holding := state == State.HOLD or state == State.COVER or state == State.SUPPRESS

	for i in pawn.abilities.slots.size():
		var g: GadgetDef = pawn.abilities.slot(i)
		if g == null or not pawn.abilities.ready(i):
			continue
		match g.kind:
			"adrenaline":
				if hp < 0.55:
					out.wish_ability = i
					return
			"barrier":
				# The barrier is what the entry walks through a door behind.
				if holding and director.has_recent_contact(4.0):
					out.wish_ability = i
					return
				if role == SquadDirector.ROLE_ENTRY and director.is_executing() and hp > 0.5:
					out.wish_ability = i
					return
			"slam":
				if target != null and pawn.global_position.distance_to(target.global_position) < 5.0 and pawn.is_on_floor():
					out.wish_ability = i
					return
			"dash":
				if state == State.PUSH and target != null and pawn.global_position.distance_to(target.global_position) > 8.0:
					out.wish_ability = i
					return
			"knife":
				if target != null and pawn.global_position.distance_to(target.global_position) < 22.0:
					out.wish_ability = i
					return
			"pod":
				# The supply pod lands on the firebase, where the squad is actually standing.
				if role == SquadDirector.ROLE_SUPPORT and holding:
					out.wish_ability = i
					return
			"drone":
				if state == State.ADVANCE and hp > 0.6:
					out.wish_ability = i
					return
			"pulse":
				if director.has_recent_contact(5.0) or (state == State.ADVANCE and randf() < 0.25):
					out.wish_ability = i
					return
			"stance":
				if target != null and pawn.global_position.distance_to(target.global_position) > 20.0:
					out.wish_ability = i
					return
			"shield":
				# The shield is the entry's moving cover: up when the squad is trading.
				if holding and director.has_recent_contact(4.0):
					out.wish_ability = i
					return
			"deflect":
				if _under_fire():
					out.wish_ability = i
					return
			"blight":
				if target != null and pawn.global_position.distance_to(target.global_position) < 30.0:
					out.wish_ability = i
					return
			"blink":
				if state == State.PUSH or state == State.RETREAT:
					out.wish_ability = i
					return
				if target != null and pawn.global_position.distance_to(target.global_position) < 8.0:
					out.wish_ability = i
					return
			"quickmed":
				# Everyone carries one; a bot patches up once it has stepped out of the fire.
				if hp < 0.5 and not _under_fire():
					out.wish_ability = i
					return
