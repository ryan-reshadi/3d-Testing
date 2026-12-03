class_name BotBrain
extends RefCounted
## One bot's mind: sense -> decide -> steer -> shoot.
## Deliberately a small state machine plus utility scores, not a behaviour tree,
## so the debug overlay can explain every decision in one line.

enum State { ADVANCE, ENGAGE, PUSH, HOLD, RETREAT, REGROUP }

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

var agent: NavigationAgent3D
var _agent_ready: bool = false
var _fire_cd: float = 0.0
var _burst_left: float = 0.0
var _burst_pause: float = 0.0
var _pause_left: float = 0.0
var _strafe_dir: float = 1.0
var _strafe_timer: float = 0.0
var _ability_cd: float = 0.0
var _stuck_timer: float = 0.0
var _last_pos := Vector3.ZERO
var _crouch_hold: bool = false
var _tick: float = 0.0
var _reported := {}
var _suppress_report: float = 0.0


func _init(p_pawn: Pawn, p_director: SquadDirector) -> void:
	pawn = p_pawn
	director = p_director
	skill = clampf(Settings.bot_difficulty, 0.05, 1.0)
	aim_error = Vector2(randf_range(-0.02, 0.02), randf_range(-0.02, 0.02))
	_strafe_dir = 1.0 if randf() > 0.5 else -1.0
	waypoint = p_pawn.global_position


func state_name() -> String:
	return ["ADVANCE", "ENGAGE", "PUSH", "HOLD", "RETREAT", "REGROUP"][state]


func think(delta: float, out: IntentSource) -> void:
	if pawn == null or not pawn.is_alive:
		return
	if pawn.weapon == null:
		return
	_tick += delta
	_fire_cd = maxf(0.0, _fire_cd - delta)
	_burst_pause = maxf(0.0, _burst_pause - delta)
	_pause_left = maxf(0.0, _pause_left - delta)
	_ability_cd = maxf(0.0, _ability_cd - delta)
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
	agent.avoidance_enabled = true
	agent.max_speed = 7.0
	pawn.add_child(agent)
	agent.target_position = pawn.global_position
	_agent_ready = true
	_last_pos = pawn.global_position


func _sense(delta: float) -> void:
	if target != null and (not is_instance_valid(target) or not target.is_alive):
		target = null

	var best: Pawn = null
	var best_dist := 1e9
	for raw_enemy in Game.enemies_of(pawn.team):
		var enemy := raw_enemy as Pawn
		if enemy == null or not enemy.is_alive:
			continue
		var dist: float = pawn.global_position.distance_to(enemy.global_position)
		if dist > 70.0:
			continue
		if dist < best_dist and _can_see(enemy):
			best = enemy
			best_dist = dist

	if best != null:
		if best != target:
			reaction_left = lerpf(REACTION_LOW, REACTION_HIGH, skill)
			target = best
		last_seen = best.global_position
		last_seen_time = _tick
		director.report_contact(best, best.global_position)
		_reported[best.slot] = _tick
		# A bot that sees an enemy while holding is doing its job: call suppression.
		if director.role_for(pawn.slot) == SquadDirector.ROLE_COVER:
			director.begin_suppression(best.global_position, 2.5)
	else:
		if target != null and _tick - last_seen_time > 4.0:
			target = null

	# Support weapons cannot hurt anyone, so the bot looks for someone to heal instead
	# of an enemy: the worst wound within reach and line of sight wins.
	patient = _find_patient() if pawn.stats != null and pawn.stats.heal > 0.0 else null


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
		if score > best_score:
			best_score = score
			best = mate
	return best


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


func _decide(delta: float) -> void:
	var hp := pawn.health.ratio()
	var role := director.role_for(pawn.slot)
	var last_alive := director.last_alive()
	var visible := target != null and _tick - last_seen_time < 0.4

	_crouch_hold = false

	if hp < 0.32 and visible and not last_alive:
		_set_state(State.RETREAT)
		return
	if visible:
		var preferred := _preferred_range()
		var dist := pawn.global_position.distance_to(target.global_position)
		if director.should_push(pawn.slot) and dist > preferred * 0.6 and hp > 0.45:
			_set_state(State.PUSH)
		else:
			_set_state(State.ENGAGE)
		return
	if director.has_recent_contact(4.0):
		if director.should_push(pawn.slot) or role == SquadDirector.ROLE_ENTRY:
			_set_state(State.PUSH)
		elif director.should_suppress(pawn.slot):
			_set_state(State.ENGAGE)
		else:
			_set_state(State.HOLD)
			_crouch_hold = true
		return
	# No contact: work the assigned lane, but as a squad.
	if last_alive:
		_set_state(State.HOLD)
		_crouch_hold = true
		return
	if director.should_hold(pawn.slot) and _tick > 6.0:
		_set_state(State.HOLD)
	else:
		_set_state(State.ADVANCE)
	delta = delta # keep signature honest for future per-state timers


func _set_state(next_state: int) -> void:
	if state != next_state:
		state = next_state
		has_waypoint = false
		_stuck_timer = 0.0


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
	var goal := _goal_point()
	if not has_waypoint:
		waypoint = goal
		has_waypoint = true
	elif goal.distance_to(waypoint) > 2.0:
		waypoint = goal

	if agent != null and agent.is_inside_tree():
		agent.target_position = waypoint
		if not agent.is_navigation_finished():
			var next := agent.get_next_path_position()
			waypoint = next

	var to := waypoint - pawn.global_position
	to.y = 0.0
	var dir := to

	# Combat footwork: close to preferred range, then strafe instead of standing still.
	if state == State.ENGAGE and target != null:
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
		dir = dir.normalized()
	elif state == State.RETREAT:
		var away := pawn.global_position - (last_seen if last_seen != Vector3.ZERO else pawn.global_position)
		away.y = 0.0
		dir = away.normalized() if away.length() > 0.1 else dir

	if dir.length() < 0.05:
		out.move_dir = Vector2.ZERO
	else:
		var local := dir.normalized().rotated(Vector3.UP, -pawn.yaw)
		out.move_dir = Vector2(local.x, local.z).normalized()

	# One-life discipline: crouch on a hold, walk (not sprint) when close to contact.
	var wants_sprint := state == State.RETREAT or state == State.ADVANCE
	if director.has_recent_contact(6.0) and state != State.RETREAT:
		wants_sprint = false
	if state == State.PUSH and director.squad_has_advantage():
		wants_sprint = true
	out.wish_sprint = wants_sprint
	out.wish_crouch = _crouch_hold and state == State.HOLD

	# Unstick: if we have not moved while trying to, hop.
	if Vector2(pawn.velocity.x, pawn.velocity.z).length() < 0.4 and out.move_dir.length() > 0.1:
		_stuck_timer += delta
		if _stuck_timer > 1.2:
			out.wish_jump = true
			_stuck_timer = 0.0
			_strafe_dir = -_strafe_dir
	else:
		_stuck_timer = 0.0
	if state == State.RETREAT:
		out.wish_jump = false


func _goal_point() -> Vector3:
	match state:
		State.ENGAGE:
			if target != null:
				var flat := target.global_position - pawn.global_position
				flat.y = 0.0
				var preferred := _preferred_range()
				if flat.length() > preferred + 2.0:
					return target.global_position
			return pawn.global_position
		State.PUSH:
			return last_seen if last_seen != Vector3.ZERO else director.contact_point()
		State.HOLD:
			var claim := director.claim_for(pawn.slot)
			if claim != Vector3.ZERO:
				return claim
			return pawn.global_position
		State.RETREAT:
			return Game.spawn_position_for(pawn.team)
		State.REGROUP:
			return _nearest_teammate_point()
		_:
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
		point = target.get_chest_position()
		if _should_headshot():
			point = target.get_head_position()
		speed = lerpf(SLEW_LOW, SLEW_HIGH, skill)
		# Error shrinks the longer the bot holds the angle.
		var settle := clampf((_tick - last_seen_time) / 1.2, 0.0, 1.0)
		var err_scale := aim_error_scale(settle)
		if director.now() < director.suppress_until and pawn.slot != _nearest_teammate_slot():
			err_scale *= 0.5
		aim_error = aim_error.lerp(
			Vector2(randf_range(-err_scale, err_scale), randf_range(-err_scale, err_scale)),
			clampf(delta * AIM_WANDER_RATE, 0.0, 1.0)
		)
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


func _nearest_teammate_slot() -> int:
	return -1


func _should_headshot() -> bool:
	if target == null:
		return false
	var dist := pawn.global_position.distance_to(target.global_position)
	return dist < 22.0 and skill > 0.45


func _trigger(out: IntentSource, delta: float) -> void:
	out.wish_ads = state == State.ENGAGE or state == State.HOLD or _should_scope()
	out.wish_fire = false
	out.wish_fire_pressed = false

	if pawn.stats != null and pawn.stats.heal > 0.0:
		_trigger_heal(out)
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
	var max_range := _preferred_range() * 2.4
	if dist > max_range:
		return
	if _pause_left > 0.0:
		_maybe_use_ability(out)
		return

	var forward := -pawn.global_transform.basis.z
	var need := (target.get_chest_position() - pawn.get_eye_position()).normalized()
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
	_fire_cd = 60.0 / maxf(60.0, pawn.stats.rpm)
	_maybe_use_ability(out)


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
			if state == State.HOLD and director.has_recent_contact(4.0):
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
			if state == State.ADVANCE:
				out.wish_ultimate = true
		"oracle":
			if director.has_recent_contact(5.0):
				out.wish_ultimate = true
		"rail":
			if target != null and dist > 20.0:
				out.wish_ultimate = true


func _maybe_use_ability(out: IntentSource) -> void:
	if _ability_cd > 0.0 or pawn.abilities == null or Game.is_frozen():
		return
	_ability_cd = randf_range(2.5, 5.0)

	var hp := pawn.health.ratio()
	var role := director.role_for(pawn.slot)

	for i in 2:
		var g: GadgetDef = pawn.abilities.slot(i)
		if g == null or pawn.abilities.charges_left(i) <= 0:
			continue
		match g.kind:
			"adrenaline":
				if hp < 0.55:
					out.wish_ability = i
					return
			"barrier":
				if state == State.HOLD and director.has_recent_contact(4.0):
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
				if role == SquadDirector.ROLE_SUPPORT and state == State.HOLD:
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
