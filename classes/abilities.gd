class_name Abilities
extends Node
## Class abilities on per-slot cooldowns. A cast starts that slot's own timer and only time
## clears it, so a long round gets several uses out of an ability and a short one gets few.
## Effects that damage or reveal route through Game so the server stays the only authority
## in a networked match.
##
## Geometry comes from AbilityFx, shared with ultimates.

var pawn: Pawn
var slots: Array = []              ## GadgetDef, size 2
## Seconds left before each slot may be cast again, index-aligned with `slots`.
var cooldowns: Array = [0.0, 0.0]
var _stance_until: float = 0.0
var _drone: Node3D = null


func setup(p_pawn: Pawn) -> void:
	pawn = p_pawn
	slots.clear()
	var ids: Array = pawn.loadout.ability_ids
	for i in 2:
		var gid := str(ids[i]) if i < ids.size() else ""
		slots.append(Db.gadget(gid))
	reset_round()


## A fresh round starts with every slot ready and any lingering state cleared.
func reset_round() -> void:
	cooldowns = [0.0, 0.0]
	_stance_until = 0.0
	if _drone != null and is_instance_valid(_drone):
		_drone.queue_free()
	_drone = null


func _process(delta: float) -> void:
	tick(delta)


## Runs the slot timers down. Split out of _process so a test can advance a cooldown
## without waiting out twenty seconds of real time.
func tick(delta: float) -> void:
	for i in cooldowns.size():
		cooldowns[i] = maxf(0.0, float(cooldowns[i]) - delta)


func slot(i: int) -> GadgetDef:
	if i < 0 or i >= slots.size():
		return null
	return slots[i]


func cooldown_left(i: int) -> float:
	if i < 0 or i >= cooldowns.size():
		return 0.0
	return float(cooldowns[i])


func ready(i: int) -> bool:
	return slot(i) != null and cooldown_left(i) <= 0.0


func stance_active() -> bool:
	return Time.get_ticks_msec() / 1000.0 < _stance_until


func use(index: int) -> bool:
	if pawn == null or not pawn.is_alive or Game.is_frozen():
		return false
	if index < 0 or index >= slots.size():
		return false
	var g: GadgetDef = slots[index]
	if g == null or not ready(index):
		return false
	if not _execute(g):
		return false
	cooldowns[index] = g.cooldown
	Events.ability_used.emit(pawn, g.display_name)
	Events.hud_toast.emit("%s deployed" % g.display_name)
	return true


func _execute(g: GadgetDef) -> bool:
	match g.kind:
		"barrier":
			AbilityFx.spawn_wall(pawn, 0.0, 2.0, g.radius * 2.0, 2.2, g.power, g.duration)
			return true
		"slam":
			if not pawn.is_on_floor():
				return false
			Game.request_aoe(pawn, pawn.global_position, g.radius, g.power)
			AbilityFx.spawn_ring(pawn, pawn.global_position, g.radius, Color(1.0, 0.6, 0.2))
			if pawn.camera != null:
				pawn.camera.add_trauma(0.4)
			Audio.play_3d("ability_slam", pawn.global_position, 0.0)
			return true
		"adrenaline":
			pawn.health.add_bonus(g.power, g.duration)
			AbilityFx.spawn_ring(pawn, pawn.global_position + Vector3.UP, 1.6, Color(0.3, 1.0, 0.6))
			Audio.play_3d("ability_buff", pawn.global_position, -3.0)
			return true
		"dash":
			var dir := -pawn.global_transform.basis.z
			if pawn.intent != null and pawn.intent.move_dir.length() > 0.1:
				dir = Vector3(pawn.intent.move_dir.x, 0, pawn.intent.move_dir.y).rotated(Vector3.UP, pawn.yaw).normalized()
			pawn.velocity += dir * g.power
			if pawn.camera != null:
				pawn.camera.add_trauma(0.12)
			Audio.play_3d("ability_dash", pawn.global_position, -3.0)
			return true
		"knife":
			return _throw_knife(g)
		"pod":
			AbilityFx.spawn_pod(pawn, g.radius, g.duration, 8.0)
			return true
		"drone":
			_drone = AbilityFx.spawn_drone(pawn, g.radius, g.duration)
			return true
		"pulse":
			var found := 0
			for enemy in Game.enemies_of(pawn.team):
				if enemy.is_alive and enemy.global_position.distance_to(pawn.global_position) <= g.radius:
					Game.reveal_enemy(pawn.team, enemy, g.duration)
					found += 1
			AbilityFx.spawn_ring(pawn, pawn.global_position, g.radius, Color(0.35, 0.85, 1.0))
			Events.hud_toast.emit("Recon pulse: %d contacts" % found)
			Audio.play_3d("ability_pulse", pawn.global_position, -2.0)
			return true
		"stance":
			_stance_until = Time.get_ticks_msec() / 1000.0 + g.duration
			Events.hud_toast.emit("Marksman stance")
			return true
		_:
			return false


func _throw_knife(g: GadgetDef) -> bool:
	var origin := pawn.get_eye_position()
	var dir := pawn.get_aim_direction()
	var space := pawn.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * g.radius, Kit.AIM_MASK, [pawn.get_rid()])
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		Audio.play_3d("knife_throw", origin, -4.0)
		return true
	var collider = hit.get("collider")
	if collider is Pawn and collider != pawn:
		var target := collider as Pawn
		Game.request_damage(pawn, target, g.power, false)
		Game.reveal_enemy(pawn.team, target, g.duration)
		target.marked_until = Time.get_ticks_msec() / 1000.0 + g.duration
		Events.hud_toast.emit("Marked %s" % target.display_name)
		Audio.play_3d("hitmark", target.global_position, 0.0)
	else:
		Audio.play_3d("knife_hit", hit.get("position", origin), -4.0)
	return true
