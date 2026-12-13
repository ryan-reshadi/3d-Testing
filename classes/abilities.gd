class_name Abilities
extends Node
## Class abilities on per-slot timers. A cast starts that slot's own timer and only time
## clears it, so a long round gets several uses out of an ability and a short one gets few.
##
## Two families live here. The older kinds (slam, knife, dash, stance, quick med) build their
## props and visuals locally, exactly as they always have. The routed kinds (shield, deflect,
## barrier, blight, medbeam, blink, adrenaline, pod, pulse, drone) go through Game: the caster
## predicts the slot spend and the state that belongs to its own pawn, while the world props
## and the temporary armour are spawned by the authority and mirrored to every peer, so an
## enemy's shield or wall really stops an enemy's bullets, a health bar cannot disagree with
## the server, and a paint the squad can see is one the server granted. Damage and healing
## always resolve on the server.
##
## Geometry comes from AbilityFx, shared with ultimates.

## Kinds that own state which must exist on every peer. A reveal counts: a contact the squad
## can see is information, so the authority grants it and the cooldown is checked there.
const ROUTED_KINDS := ["shield", "deflect", "barrier", "blight", "medbeam", "blink", "adrenaline", "pod", "pulse", "drone"]
## How full a charge ability's bar must be before it may start.
const CHARGE_MIN := 0.05
## How long an armed Blighted Rounds buff waits for its five rounds.
const BLIGHT_ARM_SECONDS := 20.0
## How far the med beam's chain reaches from its primary patient, and how hard it mends.
const MED_CHAIN_RADIUS := 6.0
const MED_SELF_HEAL := 8.0
const MED_BEAM_COLOR := Color(0.35, 1.0, 0.7)
## How long one tick of the med beam covers, in seconds.
const MED_TICK := 0.25
## Most of the Contact Barrier's cooldown that the fire it stopped can give back, as a
## share of the full timer. Reached only by shooting the wall until it breaks.
const BARRIER_BREAK_DISCOUNT := 0.5
## Thickness of the blink corridor an enemy has to stand in to be caught.
const BLINK_CORRIDOR := 1.1
## The one slot every loadout carries, outside the class pool: a med kit for every
## player, human or bot, whatever they picked.
const QUICK_MED_SLOT := 2
const QUICK_MED_ID := "quick_med"

var pawn: Pawn
var slots: Array = []              ## GadgetDef: two loadout picks, then the med kit
## Seconds left before each slot may be cast again, index-aligned with `slots`.
var cooldowns: Array = [0.0, 0.0, 0.0]
## The second timer some kinds own (blink's lightning zone).
var secondary_cooldowns: Array = [0.0, 0.0, 0.0]
## Charge bars for charge abilities, 0..1. A beam starts a round with a full bar.
var charges: Array = [1.0, 1.0, 1.0]
## Blighted Rounds: rounds still to fire, and the moment the armed buff lapses.
var blight_shots_left: int = 0
var blight_armed_until: float = 0.0

var _blight_slot: int = -1
var _pending_zone: bool = false
var _held: Array = [false, false, false]
var _channel_slot: int = -1
## Quick Med's windup, in seconds left. Zero means the med is idle.
var _quick_med_left: float = 0.0
## Wall-clock seconds each slot's "active" window (shield, deflect) runs until.
var _active_until: Array = [0.0, 0.0, 0.0]
var _active_kind: Array = ["", "", ""]
var _beam_accum: float = 0.0
var _beam_emit: float = 0.0
var _stance_until: float = 0.0


func setup(p_pawn: Pawn) -> void:
	pawn = p_pawn
	slots.clear()
	var ids: Array = pawn.loadout.ability_ids
	for i in 2:
		var gid := str(ids[i]) if i < ids.size() else ""
		slots.append(Db.gadget(gid))
	# Every player gets the med kit in the third slot; it is never part of a class pool.
	var med: GadgetDef = Db.gadget(QUICK_MED_ID)
	if med != null:
		slots.append(med)
	reset_round()


## A fresh round starts with every slot ready and any lingering state cleared.
func reset_round() -> void:
	cooldowns = [0.0, 0.0, 0.0]
	secondary_cooldowns = [0.0, 0.0, 0.0]
	charges = [1.0, 1.0, 1.0]
	blight_shots_left = 0
	blight_armed_until = 0.0
	_blight_slot = -1
	_pending_zone = false
	_held = [false, false, false]
	_channel_slot = -1
	_quick_med_left = 0.0
	_active_until = [0.0, 0.0, 0.0]
	_active_kind = ["", "", ""]
	_beam_accum = 0.0
	_beam_emit = 0.0
	_stance_until = 0.0


func _process(delta: float) -> void:
	tick(delta)


## Runs the slot timers down. Split out of _process so a test can advance a cooldown
## without waiting out twenty seconds of real time.
func tick(delta: float) -> void:
	for i in cooldowns.size():
		cooldowns[i] = maxf(0.0, float(cooldowns[i]) - delta)
		if i < secondary_cooldowns.size():
			secondary_cooldowns[i] = maxf(0.0, float(secondary_cooldowns[i]) - delta)
	_tick_blight()
	_tick_quick_med(delta)
	_tick_channel(delta)
	_tick_charge(delta)
	_tick_active_shields()


func slot(i: int) -> GadgetDef:
	if i < 0 or i >= slots.size():
		return null
	return slots[i]


func cooldown_left(i: int) -> float:
	if i < 0 or i >= cooldowns.size():
		return 0.0
	return float(cooldowns[i])


func zone_cooldown_left(i: int) -> float:
	if i < 0 or i >= secondary_cooldowns.size():
		return 0.0
	return float(secondary_cooldowns[i])


func stance_active() -> bool:
	return Time.get_ticks_msec() / 1000.0 < _stance_until


# --- hold / charge state -----------------------------------------------------

## Feeds the held state of an ability key. Charge abilities start and stop here.
func set_held(index: int, value: bool) -> void:
	if index < 0 or index >= _held.size():
		return
	_held[index] = value
	if not value:
		if _channel_slot == index:
			_stop_channel()
		return
	if _channel_slot >= 0 and _channel_slot != index:
		return
	var g: GadgetDef = slot(index)
	if g == null or g.kind != "medbeam":
		return
	if pawn == null or not pawn.is_alive or Game.is_frozen():
		return
	if float(charges[index]) <= CHARGE_MIN:
		return
	_channel_slot = index
	_beam_accum = MED_TICK
	_beam_emit = 0.12
	Events.ability_used.emit(pawn, g.display_name)
	Audio.play_3d("ability_buff", pawn.global_position, -8.0)


func is_channeling(index: int) -> bool:
	return _channel_slot == index


func charge_ratio(index: int) -> float:
	if index < 0 or index >= charges.size():
		return 0.0
	return clampf(float(charges[index]), 0.0, 1.0)


func _stop_channel() -> void:
	if _channel_slot < 0:
		return
	_channel_slot = -1
	_beam_accum = 0.0
	if pawn != null and pawn.is_alive:
		Audio.play_3d("ability_buff", pawn.global_position, -14.0)


func _tick_channel(delta: float) -> void:
	if _channel_slot < 0:
		return
	var i := _channel_slot
	var g: GadgetDef = slot(i)
	if g == null or g.kind != "medbeam" or pawn == null or not pawn.is_alive \
			or Game.is_frozen() or not bool(_held[i]) or float(charges[i]) <= 0.0:
		_stop_channel()
		return
	charges[i] = maxf(0.0, float(charges[i]) - delta / maxf(0.1, g.duration))
	_beam_accum += delta
	_beam_emit += delta
	if _beam_accum >= MED_TICK:
		_beam_accum = 0.0
		_med_tick(g)


func _tick_charge(delta: float) -> void:
	for i in slots.size():
		var g: GadgetDef = slot(i)
		if g == null or g.kind != "medbeam" or i == _channel_slot:
			continue
		if i >= charges.size():
			continue
		charges[i] = minf(1.0, float(charges[i]) + delta / maxf(0.1, g.charge_time))


func _tick_blight() -> void:
	if blight_shots_left > 0 and _now() >= blight_armed_until:
		_finish_blight()


# --- public ability queries used by the pawn, weapons and HUD ----------------

func ready(i: int) -> bool:
	var g: GadgetDef = slot(i)
	if g == null:
		return false
	# An active shield is not "ready" again: the key re-lowers it instead of recasting.
	if (g.kind == "shield" or g.kind == "deflect") and has_active(g.kind):
		return false
	if g.kind == "medbeam":
		return _channel_slot != i and float(charges[i]) > CHARGE_MIN
	if g.kind == "blight" and blight_shots_left > 0:
		return false
	if g.kind == "quickmed":
		return _quick_med_left <= 0.0 and cooldown_left(i) <= 0.0
	return cooldown_left(i) <= 0.0


func shield_active() -> bool:
	return has_active("shield")


func deflect_active() -> bool:
	return has_active("deflect")


## The mobile shield takes both hands: no reloads while it is up.
func reload_blocked() -> bool:
	return shield_active()


## Precise Deflection hides the weapon, so nothing may be fired through it.
func firing_blocked() -> bool:
	return deflect_active()


func gun_hidden() -> bool:
	return deflect_active()


func has_active(kind: String) -> bool:
	for i in _active_until.size():
		if str(_active_kind[i]) == kind and _active_left(i) > 0.0:
			return true
	return false


func active_left(kind: String) -> float:
	var left := 0.0
	for i in _active_until.size():
		if str(_active_kind[i]) == kind:
			left = maxf(left, _active_left(i))
	return left


func blight_armed() -> bool:
	return blight_shots_left > 0 and _now() < blight_armed_until


func blight_def() -> GadgetDef:
	if _blight_slot >= 0:
		return slot(_blight_slot)
	for i in slots.size():
		var g: GadgetDef = slot(i)
		if g != null and g.kind == "blight":
			return g
	return null


## Armed rounds do not outlive their carrier. The HUD's ammunition tracker and the
## reticle tint both read `blight_armed()`, so clearing the buff is all it takes, and no
## cooldown is started: the next round hands out a fresh pool anyway.
func cancel_blight() -> void:
	blight_shots_left = 0
	blight_armed_until = 0.0
	_blight_slot = -1


## Spends one armed round. Returns true when this shot is a blighted one.
func consume_blight_shot() -> bool:
	if not blight_armed():
		return false
	blight_shots_left -= 1
	if blight_shots_left <= 0:
		_finish_blight()
	return true


# --- casting -----------------------------------------------------------------

func use(index: int) -> bool:
	if pawn == null or not pawn.is_alive or Game.is_frozen():
		return false
	if index < 0 or index >= slots.size():
		return false
	var g: GadgetDef = slots[index]
	if g == null:
		return false
	# A second press on a live shield lowers it early. The slot is not spent twice: its
	# cooldown starts on this close, exactly as it would on a timeout or a break.
	if (g.kind == "shield" or g.kind == "deflect") and has_active(g.kind):
		close_shield(g.kind)
		Game.request_shield_close(pawn, g.kind)
		Events.hud_toast.emit("%s closed" % g.display_name)
		return true
	if not ready(index):
		return false
	if ROUTED_KINDS.has(g.kind):
		return _use_routed(index, g)
	# Legacy kinds keep their old local path: their visual and their damage request both
	# come from the caster, which is what every peer already expects.
	if not _execute(g):
		return false
	cooldowns[index] = g.cooldown
	Events.ability_used.emit(pawn, g.display_name)
	Events.hud_toast.emit("%s deployed" % g.display_name)
	return true


func _use_routed(index: int, g: GadgetDef) -> bool:
	if g.kind == "medbeam":
		return false
	var origin := pawn.get_eye_position()
	var aim := pawn.get_aim_direction()
	var dest := pawn.global_position
	if g.kind == "blink":
		var target := blink_target(index)
		if not bool(target["ok"]):
			return false
		dest = target["pos"]
	if not Game.request_ability(pawn, index, origin, aim, dest):
		return false
	Events.ability_used.emit(pawn, g.display_name)
	Events.hud_toast.emit("%s deployed" % g.display_name)
	return true


## Server-side gate: spends the slot only when it really is ready.
func try_consume(index: int) -> bool:
	if not ready(index):
		return false
	_spend(index)
	return true


## Called by the owner's client when it predicts a cast the authority will validate.
func spend_local(index: int) -> bool:
	if not ready(index):
		return false
	_spend(index)
	return true


func _spend(index: int) -> void:
	var g: GadgetDef = slot(index)
	if g == null:
		return
	match g.kind:
		"blight":
			blight_shots_left = maxi(1, int(round(g.power)))
			_blight_slot = index
			blight_armed_until = _now() + BLIGHT_ARM_SECONDS
		"medbeam":
			pass
		"shield", "deflect":
			# The slot is held while the pane is up. A break, a retrigger or a timeout starts
			# the cooldown, so lowering a shield early really does hand it back sooner.
			pass
		"blink":
			cooldowns[index] = g.cooldown
			_pending_zone = zone_cooldown_left(index) <= 0.0
			if _pending_zone:
				secondary_cooldowns[index] = g.secondary_cooldown
		_:
			cooldowns[index] = g.cooldown


## Runs the cast's effects. `server` owns the world props, `owner` owns everything that
## belongs to the caster's own body (the blink teleport), which only its own machine
## simulates. `dest` is where the cast landed: a blink destination or a blight impact.
func execute(index: int, server: bool, owner: bool, dest: Vector3 = Vector3.ZERO) -> void:
	if pawn == null:
		return
	var g: GadgetDef = slot(index)
	if g == null:
		return
	match g.kind:
		"adrenaline":
			# The pool is the authority's to grant and mirror. The caster only draws the ring,
			# so the bar it sees is the bar the server will absorb damage with.
			if server:
				Game.grant_bonus(pawn, g.power, g.duration)
			if owner:
				AbilityFx.spawn_ring(pawn, pawn.global_position + Vector3.UP, 1.6, Color(0.3, 1.0, 0.6))
				Audio.play_3d("ability_buff", pawn.global_position, -3.0)
		"pod":
			# The pod refills and tops up everyone nearby, so the authority owns it and every
			# peer gets the same prop. `spawn_pod` plays its own placement sound.
			if server:
				Game.spawn_ability_fx(pawn, "pod", pawn.global_position, g.radius, g.duration, g.power, 0.0, true)
		"pulse":
			# A pulse is a paint, and a paint is information: the authority decides who is
			# painted inside the gadget's own radius and every peer is told. The count it
			# reports back is the paints it made here, never a number the caster picked.
			if server:
				var found := 0
				for enemy in Game.enemies_of(pawn.team):
					if enemy.is_alive and enemy.global_position.distance_to(pawn.global_position) <= g.radius:
						Game.reveal_enemy(pawn.team, enemy, g.duration)
						found += 1
				Game.spawn_ability_fx(pawn, "pulse", pawn.global_position, g.radius, g.duration, 0.0, 0.0, true)
				Game.report_pulse_contacts(pawn, found)
			if server or owner:
				Audio.play_3d("ability_pulse", pawn.global_position, -2.0)
		"drone":
			# The eye in the sky paints what it can see, so the authority owns the drone:
			# one prop is spawned there and mirrored, and only that copy reveals.
			if server:
				Game.spawn_ability_fx(pawn, "drone", pawn.global_position, g.radius, g.duration, 0.0, 0.0, true)
		"shield":
			_set_active(index, g)
			if owner:
				pawn.cancel_reload()
			if server:
				Game.spawn_ability_fx(pawn, "shield", pawn.global_position, g.radius, g.duration, g.power, g.health, true)
				Audio.play_3d("ability_barrier", pawn.global_position, -3.0)
		"deflect":
			_set_active(index, g)
			if server:
				Game.spawn_ability_fx(pawn, "deflect", pawn.global_position, g.radius, g.duration, g.power, g.health, true)
				Audio.play_3d("ability_pulse", pawn.global_position, -3.0)
		"barrier":
			# The wall has to stop an enemy's bullets, so the authority raises it and every peer
			# that shoots at it shares one copy. What it soaks is credited where it was spent.
			if server:
				var wall := AbilityFx.spawn_barrier(pawn, g.radius * 2.0, g.power, g.duration)
				if wall != null:
					wall.soaked.connect(credit_barrier.bind(index))
		"blight":
			# Arming happens in _spend; nothing exists until a blighted round lands.
			Audio.play_3d("ability_buff", pawn.global_position, -5.0)
		"medbeam":
			pass
		"blink":
			if owner:
				var target := blink_target(index)
				if bool(target["ok"]):
					_teleport(target["pos"])
			if server and _pending_zone:
				var center := dest if dest != Vector3.ZERO else pawn.global_position
				var zone_radius := g.amount if g.amount > 0.0 else 3.5
				Game.spawn_ability_fx(pawn, "static", center, zone_radius, g.duration, 0.0, 0.0, true)
			_pending_zone = false
			Audio.play_3d("ability_dash", pawn.global_position, -3.0)


## Every round the wall stops shortens its slot's cooldown, in proportion to the health
## that round cost: a wall shot until it breaks has given back half the timer, and one
## left to expire keeps only what it actually soaked. The wall carries the gadget's own
## power as its health, so that is what a full soak is measured against.
##
## The wall stands on the authority, but a joining player counts down the timer it
## predicted itself, so Game sends this hit home to that timer.
func credit_barrier(absorbed: float, index: int) -> void:
	var g: GadgetDef = slot(index)
	if g == null:
		return
	var share := clampf(absorbed / maxf(1.0, g.power), 0.0, 1.0)
	cooldowns[index] = maxf(0.0, float(cooldowns[index]) - g.cooldown * BARRIER_BREAK_DISCOUNT * share)
	Game.barrier_soaked(pawn, index, absorbed)


## Mirrors a cast's props on a peer that was not the caster.
func spawn_effect(index: int, dest: Vector3) -> void:
	var g: GadgetDef = slot(index)
	if g == null or pawn == null:
		return
	match g.kind:
		"shield":
			AbilityFx.spawn_mobile_shield(pawn, g.radius, g.duration, g.power, g.health)
		"deflect":
			AbilityFx.spawn_deflect_shield(pawn, g.radius, g.duration, g.power, g.health)
		"blight":
			AbilityFx.spawn_blight(pawn, dest, g.radius, g.duration, g.amount)
		"blink":
			var zone_radius := g.amount if g.amount > 0.0 else 3.5
			AbilityFx.spawn_static_zone(pawn, dest, zone_radius, g.duration)


# --- readouts ----------------------------------------------------------------

## One pill's worth of information, so the HUD never has to know the kinds by heart.
func readout(index: int) -> Dictionary:
	var g: GadgetDef = slot(index)
	if g == null:
		return {"mode": "idle", "ready": false, "seconds": 0.0, "ratio": 0.0, "extra": ""}
	if g.kind == "medbeam":
		var ratio := charge_ratio(index)
		return {
			"mode": "charge",
			"ready": ratio > CHARGE_MIN,
			"seconds": 0.0,
			"ratio": ratio,
			"extra": "",
		}
	if g.kind == "blight" and blight_armed():
		return {
			"mode": "armed",
			"ready": false,
			"seconds": 0.0,
			"ratio": 0.0,
			"extra": "x%d" % blight_shots_left,
		}
	# The med kit's windup is its own timer, so the pill counts it down as "active".
	if g.kind == "quickmed" and _quick_med_left > 0.0:
		return {
			"mode": "active",
			"ready": true,
			"seconds": _quick_med_left,
			"ratio": clampf(_quick_med_left / maxf(0.1, g.duration), 0.0, 1.0),
			"extra": "",
		}
	var active := active_left(g.kind)
	if active > 0.0:
		return {
			"mode": "active",
			"ready": true,
			"seconds": active,
			"ratio": clampf(active / maxf(0.1, g.duration), 0.0, 1.0),
			"extra": "",
		}
	var left := cooldown_left(index)
	var extra := ""
	if g.kind == "blink" and g.secondary_cooldown > 0.0:
		var zleft := zone_cooldown_left(index)
		extra = "Z %ds" % int(ceil(zleft)) if zleft > 0.0 else "Z RDY"
	return {
		"mode": "cooldown",
		"ready": left <= 0.0,
		"seconds": left,
		"ratio": 0.0,
		"extra": extra,
	}


# --- blink -------------------------------------------------------------------

## Where a blink would land, and whether it may happen at all. The destination is flat
## (the body keeps its own floor) and has to be clear standing room over solid ground.
func blink_target(index: int) -> Dictionary:
	var here := pawn.global_position if pawn != null else Vector3.ZERO
	var blocked := {"ok": false, "pos": here}
	var g: GadgetDef = slot(index)
	if g == null or pawn == null or not is_inside_tree():
		return blocked
	var space := pawn.get_world_3d().direct_space_state
	if space == null:
		return blocked
	var flat := Vector3(pawn.get_aim_direction().x, 0.0, pawn.get_aim_direction().z)
	if flat.length() < 0.05:
		flat = -pawn.global_transform.basis.z
		flat.y = 0.0
	if flat.length() < 0.05:
		return blocked
	flat = flat.normalized()
	var reach := maxf(1.0, g.radius)
	var chest := pawn.get_chest_position()
	var q := PhysicsRayQueryParameters3D.create(chest, chest + flat * reach, Kit.WORLD_LAYER, [pawn.get_rid()])
	var hit := space.intersect_ray(q)
	var travel := reach
	if not hit.is_empty():
		travel = maxf(0.0, chest.distance_to(hit["position"]) - 0.5)
	if travel < 0.6:
		return blocked
	var landing := Vector3(here.x + flat.x * travel, here.y, here.z + flat.z * travel)
	var down := PhysicsRayQueryParameters3D.create(
		landing + Vector3.UP * 0.9, landing + Vector3.DOWN * 1.4, Kit.WORLD_LAYER)
	if space.intersect_ray(down).is_empty():
		return blocked
	if not _standing_room(space, landing):
		return blocked
	return {"ok": true, "pos": landing}


func _standing_room(space: PhysicsDirectSpaceState3D, at: Vector3) -> bool:
	var probe := CapsuleShape3D.new()
	probe.radius = Pawn.CAPSULE_RADIUS - 0.03
	probe.height = Pawn.STAND_HEIGHT - 0.12
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * (Pawn.STAND_HEIGHT * 0.5))
	query.collision_mask = Kit.MOVE_MASK
	query.exclude = [pawn.get_rid()]
	query.margin = 0.01
	return space.intersect_shape(query, 1).is_empty()


func _teleport(pos: Vector3) -> void:
	if pawn == null:
		return
	var from := pawn.global_position
	pawn.global_position = pos
	pawn.velocity = Vector3.ZERO
	pawn.net_target = pos
	if pawn.camera != null:
		pawn.camera.add_trauma(0.22)
	AbilityFx.spawn_ring(pawn, from, 1.3, Color(0.6, 0.85, 1.0))
	AbilityFx.spawn_ring(pawn, pos, 1.5, Color(0.6, 0.85, 1.0))


# --- med beam ----------------------------------------------------------------

## One tick of the beam: the first teammate under the reticle at full strength, up to two
## more allies around that patient at reduced strength, and a trickle for the Support.
func _med_tick(g: GadgetDef) -> void:
	if pawn == null or not pawn.is_alive:
		return
	var eye := pawn.get_eye_position()
	var dir := pawn.get_aim_direction()
	var reach := maxf(2.0, g.radius)
	var space := pawn.get_world_3d().direct_space_state if is_inside_tree() else null
	var patient: Pawn = null
	var best := reach
	for raw in Game.pawns_of(pawn.team):
		var mate := raw as Pawn
		if mate == null or mate == pawn or not mate.is_alive:
			continue
		var chest := mate.get_chest_position()
		var to := chest - eye
		var dist := to.length()
		if dist > reach or dist < 0.2:
			continue
		if dir.dot(to / dist) < 0.9:
			continue
		if not _line_clear(space, eye, chest):
			continue
		if dist < best:
			best = dist
			patient = mate
	var end := eye + dir * reach
	var primary := g.amount * MED_TICK
	var chained := g.power * MED_TICK
	if patient != null:
		end = patient.get_chest_position()
		Game.request_heal(pawn, patient, primary)
		var links := 0
		for raw in Game.pawns_of(pawn.team):
			var mate := raw as Pawn
			if links >= 2 or mate == null or mate == pawn or mate == patient or not mate.is_alive:
				continue
			if mate.global_position.distance_to(patient.global_position) > MED_CHAIN_RADIUS:
				continue
			if not _line_clear(space, patient.get_chest_position(), mate.get_chest_position()):
				continue
			Game.request_heal(pawn, mate, chained)
			links += 1
	Game.request_heal(pawn, pawn, MED_SELF_HEAL * MED_TICK)
	if _beam_emit >= 0.12:
		_beam_emit = 0.0
		AbilityFx.spawn_beam(pawn, eye, end, MED_BEAM_COLOR, 0.05)
		if Net.online:
			Net.send_beam(pawn.slot, eye, end)


func _line_clear(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	if space == null:
		return true
	return space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, Kit.WORLD_LAYER)).is_empty()


# --- shared state ------------------------------------------------------------

func _set_active(index: int, g: GadgetDef) -> void:
	if index < 0 or index >= _active_until.size():
		return
	_active_until[index] = _now() + g.duration
	_active_kind[index] = g.kind


## Lowers a shield and starts the cooldown it was holding back. Safe to call when no
## shield of that kind is up: the world and every peer may report the same close once.
func close_shield(kind: String) -> void:
	for i in _active_until.size():
		if str(_active_kind[i]) == kind:
			_close_active(i)


func _close_active(index: int) -> void:
	if index < 0 or index >= _active_until.size():
		return
	var g: GadgetDef = slot(index)
	_active_until[index] = 0.0
	_active_kind[index] = ""
	if g != null:
		cooldowns[index] = maxf(0.1, g.cooldown)


## A shield that ran its full window closes and starts its cooldown here; the world prop
## times itself out in step.
func _tick_active_shields() -> void:
	for i in _active_until.size():
		var kind := str(_active_kind[i])
		if (kind == "shield" or kind == "deflect") and _active_left(i) <= 0.0:
			_close_active(i)


func _active_left(index: int) -> float:
	if index < 0 or index >= _active_until.size():
		return 0.0
	return maxf(0.0, float(_active_until[index]) - _now())


func _finish_blight() -> void:
	blight_shots_left = 0
	blight_armed_until = 0.0
	var index := _blight_slot
	_blight_slot = -1
	var g: GadgetDef = slot(index)
	if g != null:
		cooldowns[index] = g.cooldown


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


# --- legacy kinds ------------------------------------------------------------

## The original local cast path. Still owns its own props and visuals on the caster.
func _execute(g: GadgetDef) -> bool:
	match g.kind:
		"slam":
			if not pawn.is_on_floor():
				return false
			Game.request_aoe(pawn, pawn.global_position, g.radius, g.power, "slam")
			AbilityFx.spawn_ring(pawn, pawn.global_position, g.radius, Color(1.0, 0.6, 0.2))
			if pawn.camera != null:
				pawn.camera.add_trauma(0.4)
			Audio.play_3d("ability_slam", pawn.global_position, 0.0)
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
		"stance":
			_stance_until = Time.get_ticks_msec() / 1000.0 + g.duration
			Events.hud_toast.emit("Marksman stance")
			return true
		"quickmed":
			return _begin_quick_med(g)
		_:
			return false


# --- quick med ---------------------------------------------------------------

## Starts the two-second patch-up. Nothing is restored until the windup lands, and a
## player already at full health cannot burn the cooldown on nothing.
func _begin_quick_med(g: GadgetDef) -> bool:
	if pawn == null or pawn.health == null or not pawn.is_alive:
		return false
	if pawn.health.hp >= pawn.health.max_hp:
		Events.hud_toast.emit("Quick Med: at full health")
		return false
	_quick_med_left = maxf(0.2, g.duration)
	Audio.play_3d("ability_buff", pawn.global_position, -8.0)
	Events.hud_toast.emit("Quick Med: %ds" % int(ceil(_quick_med_left)))
	return true


## Counts the windup down and lands the heal once. Dies with the patient.
func _tick_quick_med(delta: float) -> void:
	if _quick_med_left <= 0.0:
		return
	if pawn == null or not pawn.is_alive:
		_quick_med_left = 0.0
		return
	_quick_med_left -= delta
	if _quick_med_left > 0.0:
		return
	var g: GadgetDef = slot(QUICK_MED_SLOT)
	if g == null:
		return
	# Healing is authoritative: the med asks the same way the beam does.
	Game.request_heal(pawn, pawn, g.power)
	Audio.play_3d("ability_buff", pawn.global_position, -4.0)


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
		Game.request_damage(pawn, target, g.power, false, "knife")
		# The paint is the authority's, which applies it with the hit and broadcasts it.
		# This copy is only the thrower's own prediction of the glow.
		target.marked_until = Time.get_ticks_msec() / 1000.0 + g.duration
		Events.hud_toast.emit("Marked %s" % target.display_name)
		Audio.play_3d("hitmark", target.global_position, 0.0)
	else:
		Audio.play_3d("knife_hit", hit.get("position", origin), -4.0)
	return true
