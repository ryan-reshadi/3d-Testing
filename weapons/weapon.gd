class_name Weapon
extends Node
## Runtime weapon: ammo, bloom, recoil, ADS blend and hit dispatch.
## The pawn owns one; the viewmodel only mirrors its state.

signal ammo_changed(ammo: int, reserve: int)
signal reload_started(duration: float)
signal reload_finished()

var pawn: Pawn
var stats: ComputedStats
var ammo: int = 0
var reserve: int = 0
var bloom: float = 0.0
var cooldown: float = 0.0
var reloading: bool = false
var reload_left: float = 0.0
var ads_frac: float = 0.0
var shots_fired: int = 0

var _trigger_was_down: bool = false
var _auto_reload_delay: float = 0.0


func setup(p_pawn: Pawn, p_stats: ComputedStats) -> void:
	pawn = p_pawn
	stats = p_stats
	reset_for_round()


func reset_for_round() -> void:
	if stats == null:
		return
	ammo = stats.mag_size
	reserve = stats.reserve_ammo
	bloom = 0.0
	cooldown = 0.0
	reloading = false
	reload_left = 0.0
	ads_frac = 0.0
	shots_fired = 0
	ammo_changed.emit(ammo, reserve)


func is_reloading() -> bool:
	return reloading


func can_aim() -> bool:
	return pawn != null and pawn.is_alive and not pawn.is_sliding() and pawn.swap_lock <= 0.0 \
		and not pawn.firing_blocked()


func _process(delta: float) -> void:
	if pawn == null or stats == null:
		return
	# A holstered weapon keeps its ammo and its paused reload, but never reads input:
	# only the pawn's active Weapon may fire.
	if pawn.weapon != self:
		return
	cooldown = maxf(0.0, cooldown - delta)

	if reloading:
		reload_left -= delta
		if reload_left <= 0.0:
			_finish_reload()

	var can := can_aim() and not reloading
	var want_ads: bool = pawn.intent != null and pawn.intent.wish_ads and can
	var target := 1.0 if want_ads else 0.0
	var rate := 1.0 / maxf(0.05, stats.ads_time)
	ads_frac = move_toward(ads_frac, target, delta * rate)

	if not pawn.stance_active():
		bloom = maxf(0.0, bloom - stats.bloom_recovery * delta)

	if pawn.intent == null or not pawn.is_alive:
		return
	if Game.is_frozen():
		return

	# Latched presses are cleared only once the weapon has acted on them, so a press
	# that arrives between two physics ticks is never swallowed.
	if pawn.intent.wish_reload:
		start_reload()
		if pawn.intent.has_method("consume_reload"):
			pawn.intent.consume_reload()

	var pressed: bool = pawn.intent.wish_fire
	if stats.automatic:
		if pressed:
			try_fire()
	else:
		if pawn.intent.wish_fire_pressed:
			try_fire()
			if pawn.intent.has_method("consume_fire_press"):
				pawn.intent.consume_fire_press()

	if ammo == 0 and not reloading and _auto_reload_delay <= 0.0:
		start_reload()
	_auto_reload_delay = maxf(0.0, _auto_reload_delay - delta)


func try_fire() -> void:
	if pawn == null or stats == null or not pawn.is_alive:
		return
	if Game.is_frozen() or reloading or cooldown > 0.0 or pawn.swap_lock > 0.0:
		return
	if pawn.firing_blocked():
		return
	if pawn.is_sliding() or pawn.is_sprinting():
		return
	if ammo <= 0:
		_auto_reload_delay = 0.15
		start_reload()
		return

	ammo -= 1
	shots_fired += 1
	# Armed Blighted Rounds ride whichever weapon fires: one armed round per shot.
	var blighted := false
	if pawn.abilities != null:
		blighted = pawn.abilities.consume_blight_shot()
	cooldown = stats.fps_cooldown() / maxf(0.1, pawn.fire_rate_multiplier())
	if pawn.ultimate == null or not pawn.ultimate.deadeye_active():
		bloom = minf(stats.bloom_max, bloom + stats.bloom_per_shot)

	var aiming := ads_frac > 0.6
	var spread := current_spread_deg()
	var origin := pawn.get_eye_position()
	var forward := pawn.get_aim_direction()
	var space: PhysicsDirectSpaceState3D = null
	if is_inside_tree() and pawn != null:
		space = pawn.get_world_3d().direct_space_state

	for i in maxi(1, stats.pellets):
		var dir := _cone_spread(forward, spread)
		if space != null:
			# Same ray the server resolves with, so the tracer runs through a teammate the
			# bullet passes through instead of stopping on them.
			var hit: Dictionary = Game.trace_shot(space, pawn, origin, dir, 140.0)
			var end := origin + dir * 140.0
			if not hit.is_empty():
				end = hit["position"]
			var trace := Color(1.0, 0.86, 0.5) if not aiming else Color(0.75, 0.95, 1.0)
			if stats.is_healing():
				trace = Color(0.35, 1.0, 0.7)
			Events.shot_traced.emit(origin, end, trace)
		Game.request_shot(pawn, origin, dir, blighted)

	pawn.apply_recoil(
		stats.recoil_vertical * (1.0 - ads_frac * 0.3),
		randf_range(-stats.recoil_horizontal, stats.recoil_horizontal)
	)
	pawn.on_fired()
	ammo_changed.emit(ammo, reserve)


func start_reload() -> void:
	if reloading or stats == null:
		return
	if pawn != null and pawn.reload_blocked():
		return
	if ammo >= stats.mag_size or reserve <= 0:
		return
	reloading = true
	reload_left = stats.reload_time
	reload_started.emit(stats.reload_time)
	if pawn != null and pawn.viewmodel != null:
		# How many rounds go in drives the shotgun's shell feed; the others ignore it.
		pawn.viewmodel.trigger_reload(stats.reload_time, stats.mag_size - ammo)


func _finish_reload() -> void:
	reloading = false
	reload_left = 0.0
	var needed := stats.mag_size - ammo
	var taken: int = mini(needed, reserve)
	ammo += taken
	reserve -= taken
	ammo_changed.emit(ammo, reserve)
	reload_finished.emit()


func refill() -> void:
	reserve = stats.reserve_ammo
	ammo_changed.emit(ammo, reserve)


## Adds rounds to the reserve, never past the weapon's own ceiling.
func add_ammo(amount: int) -> void:
	if stats == null or amount <= 0:
		return
	var before := reserve
	reserve = mini(stats.reserve_ammo, reserve + amount)
	if reserve != before:
		ammo_changed.emit(ammo, reserve)


## Drops a reload without finishing it: the ability that took the hand away owns it now.
func cancel_reload() -> void:
	reloading = false
	reload_left = 0.0


func current_spread_deg() -> float:
	if stats == null or pawn == null:
		return 0.0
	var aiming := ads_frac > 0.6
	var extra := 0.0
	var speed := Vector2(pawn.velocity.x, pawn.velocity.z).length()
	if speed > 1.0 and not pawn.is_sliding():
		extra += 0.9 * clampf(speed / 7.2, 0.0, 1.0)
	if not pawn.is_on_floor():
		extra += 2.0
	if pawn.is_sliding():
		extra += 1.6
	if pawn.stance_active():
		extra *= 0.3
	if pawn.ultimate != null and pawn.ultimate.deadeye_active():
		extra = 0.0
		return stats.spread_degrees(0.0, aiming)
	return stats.spread_degrees(bloom + extra, aiming)


## Crosshair gap in HUD pixels, driven by the same spread the bullets use.
func crosshair_pixels() -> float:
	if stats == null:
		return 6.0
	var deg := current_spread_deg()
	var screen := get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(1600, 900)
	var px := deg / maxf(1.0, Settings.fov_base) * screen.y * 1.6
	var bloom_px := bloom * 3.0
	return clampf(6.0 + px + bloom_px, 4.0, 90.0)


func _cone_spread(dir: Vector3, degrees: float) -> Vector3:
	if degrees <= 0.001:
		return dir
	var rad := deg_to_rad(degrees)
	var ang := randf() * TAU
	var r := sqrt(randf()) * rad
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var right := dir.cross(up).normalized()
	var real_up := right.cross(dir).normalized()
	return dir.rotated(right, cos(ang) * r).rotated(real_up, sin(ang) * r).normalized()
