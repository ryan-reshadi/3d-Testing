class_name Ultimate
extends Node
## One selected class ultimate. The meter is per-round: it fills from the round
## clock and from damage actually applied, never from time spent dead or frozen.
##
## Damage, reveals and knockback resolve on the server (Game); each machine plays
## the visual locally so a cast reads instantly for its owner.

var pawn: Pawn
var def: UltimateDef

var _charge: float = 0.0
var _ready_announced: bool = false
var _deadeye_until: float = 0.0
var _synced_round: int = -1


func setup(p_pawn: Pawn) -> void:
	pawn = p_pawn
	def = null
	reset_round()
	if pawn != null and pawn.loadout != null:
		def = Db.ultimate(pawn.loadout.ultimate_id)
		if def == null:
			def = Db.ultimate(Db.default_ultimate(pawn.loadout.class_id))


func reset_round() -> void:
	_charge = 0.0
	_ready_announced = false
	_deadeye_until = 0.0
	_synced_round = -1


func charge_ratio() -> float:
	return _charge


func is_ready() -> bool:
	return _charge >= 1.0


func deadeye_active() -> bool:
	return Time.get_ticks_msec() / 1000.0 < _deadeye_until


func damage_multiplier() -> float:
	if def != null and deadeye_active():
		return 1.0 + float(def.power)
	return 1.0


func headshot_bonus() -> float:
	if def != null and deadeye_active():
		return float(def.bonus)
	return 0.0


func add_time(delta: float) -> void:
	if def == null or pawn == null or not pawn.is_alive:
		return
	if delta <= 0.0 or def.charge_time <= 0.0:
		return
	_charge = minf(1.0, _charge + delta / def.charge_time)
	_after_charge()


func add_damage(amount: float) -> void:
	if def == null or amount <= 0.0:
		return
	_charge = minf(1.0, _charge + amount * def.charge_per_damage)
	_after_charge()


## Server reconciliation from the match-state roster. The owner keeps its local
## prediction (never dropping below the server value) within the same round.
func sync_charge(ratio: float, round_index: int) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	if round_index != _synced_round:
		_synced_round = round_index
		_charge = clamped
	elif pawn != null and pawn.is_local:
		_charge = maxf(_charge, clamped)
	else:
		_charge = clamped
	_after_charge()


func request() -> bool:
	if pawn == null or def == null or not pawn.is_alive:
		return false
	if not is_ready() or Game.is_frozen() or not Game.is_live():
		return false
	Game.request_ultimate(pawn)
	return true


## Server-side gate: spends the meter only when it is actually full.
func try_consume() -> bool:
	if not is_ready():
		return false
	spend_local()
	return true


## Called by the owner's client when it predicts a cast that the server validates.
func spend_local() -> void:
	_charge = 0.0
	_ready_announced = false


## `server` gates every damaging or revealing effect; `owner` gates effects that
## move the caster, which only its own client simulates.
func execute(server: bool, owner: bool) -> void:
	if pawn == null or def == null:
		return
	Events.ultimate_used.emit(pawn, def.display_name)
	Events.hud_toast.emit("%s — %s" % [pawn.display_name, def.display_name])
	Audio.play_3d("ult_" + def.kind, pawn.global_position, 0.0)

	match def.kind:
		"bastion":
			var width := maxf(3.0, def.radius)
			for side in [-1.0, 0.0, 1.0]:
				AbilityFx.spawn_wall(pawn, side * width, 2.4, width, 2.6, def.power, def.duration)
			AbilityFx.spawn_ring(pawn, pawn.global_position, width * 1.5, def.color)
		"quake":
			if server:
				Game.request_aoe(pawn, pawn.global_position, def.radius, def.power, "quake")
			AbilityFx.spawn_ring(pawn, pawn.global_position, def.radius, def.color)
			if pawn.camera != null:
				pawn.camera.add_trauma(0.6)
		"rush":
			var dir := -pawn.global_transform.basis.z
			if pawn.intent != null and pawn.intent.move_dir.length() > 0.1:
				dir = Vector3(pawn.intent.move_dir.x, 0.0, pawn.intent.move_dir.y).rotated(Vector3.UP, pawn.yaw).normalized()
			if owner:
				pawn.velocity += dir * def.speed
				if pawn.camera != null:
					pawn.camera.add_trauma(0.2)
			if server:
				Game.request_aoe(pawn, pawn.global_position, def.radius, def.power, "rush")
			AbilityFx.spawn_ring(pawn, pawn.global_position, def.radius, def.color)
		"deadeye":
			_deadeye_until = Time.get_ticks_msec() / 1000.0 + def.duration
			AbilityFx.spawn_ring(pawn, pawn.global_position, 2.2, def.color)
		"resupply":
			# The field tops up friends, so the authority owns the prop and mirrors it.
			if server:
				Game.spawn_ability_fx(pawn, "pod", pawn.global_position, def.radius, def.duration, def.power, 0.0, true)
			AbilityFx.spawn_ring(pawn, pawn.global_position, def.radius, def.color)
		"swarm":
			for i in 3:
				AbilityFx.spawn_drone(pawn, def.radius, def.duration, 2.2, TAU * float(i) / 3.0)
			AbilityFx.spawn_ring(pawn, pawn.global_position, 2.4, def.color)
		"oracle":
			if server:
				for enemy in Game.enemies_of(pawn.team):
					if enemy.is_alive:
						Game.reveal_enemy(pawn.team, enemy, def.duration)
			AbilityFx.spawn_ring(pawn, pawn.global_position, 6.0, def.color)
		"rail":
			var from := pawn.get_eye_position()
			var to := from + pawn.get_aim_direction() * maxf(10.0, def.reach)
			if server:
				Game.request_rail(pawn, from, pawn.get_aim_direction(), def.reach, def.power)
			AbilityFx.spawn_beam(pawn, from, to, def.color, 0.09)


func _after_charge() -> void:
	if _charge >= 1.0 and not _ready_announced:
		_ready_announced = true
		Events.ultimate_ready.emit(pawn)
