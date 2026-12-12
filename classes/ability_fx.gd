class_name AbilityFx
extends RefCounted
## Shared procedural effects for class abilities and ultimates. Everything is
## built from primitives, so effects need no scene or imported asset. Keeping the
## geometry here means a gadget and an ultimate cannot drift into two styles.

class BarrierBody extends StaticBody3D:
	## Emitted for each hit the wall stops, with the damage it absorbed. The barrier's
	## cooldown reads this: fire it soaked is fire it earned back, so the timer runs faster
	## the more of the wall the enemy spends.
	signal soaked(absorbed: float)

	var hp: float = 400.0
	var life: float = 12.0
	## The ability cast that raised this wall, or null for an ultimate's panels. An owned wall
	## reports its own break, and every peer clears the mirror when it falls.
	var owner_pawn: Pawn

	func setup(p_hp: float, p_life: float) -> void:
		hp = p_hp
		life = p_life
		collision_layer = Kit.BARRIER_LAYER
		collision_mask = 0
		add_to_group("barrier")

	## Only what the wall had left counts: an overkilling round says nothing about how much
	## it stopped, and a wall already given way absorbs nothing more.
	func take_damage(amount: float) -> void:
		if hp <= 0.0:
			return
		soaked.emit(minf(amount, hp))
		hp -= amount
		if hp > 0.0:
			return
		queue_free()
		if owner_pawn != null and is_instance_valid(owner_pawn):
			Game.barrier_broken(owner_pawn)

	func _process(delta: float) -> void:
		life -= delta
		if life <= 0.0:
			queue_free()


class PodNode extends Node3D:
	var radius: float = 4.0
	var life: float = 20.0
	var team: int = 0
	var heal_per_second: float = 8.0
	var _tick: float = 0.0

	func _process(delta: float) -> void:
		life -= delta
		if life <= 0.0:
			queue_free()
			return
		_tick -= delta
		if _tick > 0.0:
			return
		_tick = 1.0
		for p in Game.all_pawns():
			if not (p.is_alive and p.team == team and p.global_position.distance_to(global_position) <= radius):
				continue
			# Ammo is each peer's own prediction, so a peer only refills the bodies it drives.
			if p.is_controlled_here():
				p.refill_ammo()
			# Armour is the authority's, and the grant is mirrored to every peer. The authority
			# also fills its own fire budget, or a resupplied client is refused after a pod.
			if Game.is_server():
				Game.grant_bonus(p, heal_per_second, 0.0)
				Game.grant_ammo(p)


class DroneNode extends Node3D:
	var owner_pawn: Pawn
	var radius: float = 14.0
	var life: float = 10.0
	var orbit: float = 1.6
	var orbit_phase: float = 0.0
	var _t: float = 0.0
	var _ping: float = 0.0

	func _process(delta: float) -> void:
		life -= delta
		_t += delta
		if owner_pawn == null or not is_instance_valid(owner_pawn) or not owner_pawn.is_alive or life <= 0.0:
			queue_free()
			return
		global_position = owner_pawn.global_position + Vector3(
			cos(_t * 1.4 + orbit_phase) * orbit,
			2.1,
			sin(_t * 1.4 + orbit_phase) * orbit
		)
		_ping -= delta
		if _ping > 0.0:
			return
		_ping = 0.5
		# Only the authority's copy paints. Every peer carries a drone of its own, so a
		# client that could reveal here would show its owner contacts the server never
		# granted; the authority's paints are mirrored to everyone.
		if not Game.is_server():
			return
		for enemy in Game.enemies_of(owner_pawn.team):
			if enemy.is_alive and enemy.global_position.distance_to(global_position) <= radius:
				if _can_see(enemy):
					Game.reveal_enemy(owner_pawn.team, enemy, 1.5)

	func _can_see(target: Pawn) -> bool:
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(global_position, target.get_head_position(), Kit.WORLD_LAYER)
		return space.intersect_ray(q).is_empty()


## A carried shot shield. It blocks bullets on the side it faces, follows its owner every
## frame and can let its own team's fire pass straight through.
##
## A pane is a shield construct with a health meter: enemy rounds eat into it, the glass
## cracks and reddens as it fails, and emptying it closes the shield at once. The ability
## that raised it starts its cooldown from that close, not from the cast. A pane built with
## no health (the Precise Deflection mirror) is a construct enemy fire cannot break, so it
## carries no wear to show and builds none of the meshes that would show it.
class ShieldBody extends StaticBody3D:
	const CRACK_COUNT := 9
	## Least a deflected round deals back to whoever fired it. A deflection is never a free
	## hit on the pane: even a support weapon's zero-damage round comes home hurting.
	const REFLECT_MIN_DAMAGE := 12.0

	var owner_pawn: Pawn
	var team: int = 0
	var pass_team: bool = false
	var radius: float = 0.7
	var life: float = 7.0
	## Speed factor the owner lives with while the pane is up (below 1 slows, above 1 hurries).
	var speed_mult: float = 1.0
	var hide_gun: bool = false
	## Which shield ability raised this pane ("shield" or "deflect").
	var kind: String = "shield"
	## Health pool of the construct. 0 means fire cannot break this pane at all, and it has
	## no wear to show, so `_pane_mat`, `_rim_mat` and `_cracks` are never built for it.
	var max_hp: float = 180.0
	var hp: float = 180.0
	var _pane_mat: StandardMaterial3D
	var _rim_mat: StandardMaterial3D
	var _base_tint: Color = Color(0.3, 0.8, 1.0)
	var _base_alpha: float = 0.3
	var _base_energy: float = 2.0
	var _cracks: Array = []

	func setup(p_pawn: Pawn, p_kind: String, p_radius: float, p_life: float, p_pass_team: bool, p_speed: float, p_hide_gun: bool, p_hp: float) -> void:
		owner_pawn = p_pawn
		team = p_pawn.team if p_pawn != null else 0
		kind = p_kind
		radius = p_radius
		life = p_life
		pass_team = p_pass_team
		speed_mult = p_speed
		hide_gun = p_hide_gun
		max_hp = maxf(0.0, p_hp)
		hp = max_hp
		collision_layer = Kit.SHIELD_LAYER
		collision_mask = 0
		add_to_group("shot_shield")

	## Whether a shot from `shooter` travels straight through this pane.
	func passes_for(shooter: Pawn) -> bool:
		return pass_team and shooter != null and shooter.team == team

	## 0 on a fresh pane, 1 when it is about to give way. An unbreakable pane never ages.
	func damage_ratio() -> float:
		if max_hp <= 0.0:
			return 0.0
		return clampf(1.0 - hp / max_hp, 0.0, 1.0)

	## Enemy fire wears the pane down. At zero the shield closes and the ability is told. An
	## unbreakable pane has no health to spend, so this does nothing for it.
	func take_damage(amount: float) -> void:
		if hp <= 0.0 or amount <= 0.0:
			return
		hp = maxf(0.0, hp - amount)
		_refresh_damage_look()
		if hp > 0.0:
			return
		var at := global_position
		var pawn := owner_pawn
		_restore_gun()
		Game.shield_construct_broken(pawn, kind, at)
		queue_free()

	## Resolves a bullet landing on the pane: a deflection sends the round back along the
	## line it came from, a mobile shield only soaks it. Either way the pane takes the hit,
	## and the shooter's weapon decides what that hit is worth: its shield-breaking bonus
	## applies to the pane, never to the round it sends back, which always lands for at
	## least REFLECT_MIN_DAMAGE.
	func deflect_shot(shooter: Pawn, pos: Vector3) -> bool:
		var shot := 0.0
		if shooter != null and shooter.stats != null:
			shot = shooter.stats.damage_at(shooter.global_position.distance_to(global_position))
			take_damage(shot * shooter.stats.shield_damage_mult)
		if shooter == null:
			return false
		if pass_team:
			AbilityFx.spawn_ring(owner_pawn, pos, 0.4, Color(0.4, 0.85, 1.0))
			Audio.play_3d("impact", pos, -6.0)
			return true
		if owner_pawn == null or not is_instance_valid(owner_pawn):
			return false
		Game.request_damage(owner_pawn, shooter, maxf(shot, REFLECT_MIN_DAMAGE), false, "deflect")
		Game.shield_reflected(owner_pawn, global_position, shooter.get_chest_position())
		if owner_pawn.is_local:
			Events.local_hit_confirmed.emit(false, false)
		return true

	## Takes the pane down early (a retrigger or a mirror of a break). The flash reads as the
	## shield folding instead of blinking out.
	func close() -> void:
		_restore_gun()
		AbilityFx.spawn_ring(owner_pawn, global_position, radius * 1.4, Color(0.55, 0.8, 1.0))
		Audio.play_3d("ability_barrier", global_position, -6.0)
		queue_free()

	## Damage is shown on the pane itself: it shifts from its ability tint toward hot red,
	## thickens, dims its emission and grows hairline cracks in three steps.
	func _refresh_damage_look() -> void:
		var stress := damage_ratio()
		var tint := _base_tint.lerp(Color(1.0, 0.32, 0.28), stress * 0.8)
		_pane_mat.albedo_color = Color(tint.r, tint.g, tint.b, clampf(_base_alpha + stress * 0.22, 0.0, 1.0))
		_pane_mat.emission = tint
		_pane_mat.emission_energy_multiplier = _base_energy * (1.0 - stress * 0.45)
		_rim_mat.albedo_color = tint
		_rim_mat.emission = tint
		_rim_mat.emission_energy_multiplier = 2.2 * (1.0 - stress * 0.5)
		var level := 0
		if stress > 0.25:
			level = 1
		if stress > 0.5:
			level = 2
		if stress > 0.72:
			level = 3
		var shown := level * (CRACK_COUNT / 3)
		for i in _cracks.size():
			var crack := _cracks[i] as Node3D
			if crack != null:
				crack.visible = i < shown

	func _restore_gun() -> void:
		if hide_gun and owner_pawn != null and is_instance_valid(owner_pawn) and owner_pawn.model != null:
			owner_pawn.model.set_gun_visible(true)

	func _process(delta: float) -> void:
		life -= delta
		var gone := owner_pawn == null or not is_instance_valid(owner_pawn) \
			or not owner_pawn.is_alive or life <= 0.0
		if gone:
			_restore_gun()
			queue_free()
			return
		var yaw_basis := Basis(Vector3.UP, owner_pawn.yaw)
		var face := -yaw_basis.z
		global_transform = Transform3D(yaw_basis, owner_pawn.global_position + face * 0.74 + Vector3.UP * (0.55 + radius))
		if speed_mult != 1.0:
			owner_pawn.add_speed_mod("shot_shield", speed_mult, 0.2)
		if hide_gun and owner_pawn.model != null:
			owner_pawn.model.set_gun_visible(false)


## A horizontal blighted pool left by a Blighted Round: it slows and burns enemies that
## stand in it, one tick per victim regardless of how many pools overlap.
class BlightNode extends Node3D:
	var owner_pawn: Pawn
	var team: int = 0
	var radius: float = 2.5
	var life: float = 10.0
	var tick_damage: float = 3.0
	var _tick: float = 0.0

	func _process(delta: float) -> void:
		life -= delta
		if life <= 0.0:
			queue_free()
			return
		for raw in Game.all_pawns():
			var p := raw as Pawn
			if p.is_alive and p.team != team and p.global_position.distance_to(global_position) <= radius:
				p.add_speed_mod("blight_pool", 0.85, 0.3)
		_tick -= delta
		if _tick > 0.0:
			return
		_tick = 0.5
		if owner_pawn == null or not is_instance_valid(owner_pawn):
			return
		Game.request_zone_tick(owner_pawn, global_position, radius, tick_damage)


## The static field a blink leaves behind: allies standing in it get ammo, damage, fire
## rate and pay for it with a little speed.
class StaticZoneNode extends Node3D:
	var owner_pawn: Pawn
	var team: int = 0
	var radius: float = 3.5
	var life: float = 8.0
	var arcs: Array = []
	var _tick: float = 0.0
	var _t: float = 0.0

	func _process(delta: float) -> void:
		life -= delta
		_t += delta
		if life <= 0.0:
			queue_free()
			return
		for arc in arcs:
			if arc is Node3D and is_instance_valid(arc):
				(arc as Node3D).rotation.y = _t * 1.6 + float(arcs.find(arc)) * TAU * 0.25
		for raw in Game.pawns_of(team):
			var p := raw as Pawn
			if not p.is_alive or p.global_position.distance_to(global_position) > radius:
				continue
			p.add_speed_mod("static_field", 0.9, 0.3)
			p.add_fire_rate_mod("static_field", 1.2, 0.3)
			p.add_damage_mod("static_field", 1.15, 0.3)
		_tick -= delta
		if _tick > 0.0:
			return
		_tick = 0.5
		for raw in Game.pawns_of(team):
			var p := raw as Pawn
			if p.is_alive and p.global_position.distance_to(global_position) <= radius:
				p.add_ammo(1)


static func effect_root(pawn: Pawn) -> Node3D:
	var root: Node3D = Game.effects_root
	if root != null:
		return root
	if pawn != null:
		return pawn.get_parent() as Node3D
	return null


static func spawn_ring(pawn: Pawn, center: Vector3, radius: float, color: Color) -> void:
	var root := effect_root(pawn)
	if root == null:
		return
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = radius * 0.92
	torus.outer_radius = radius
	torus.rings = 24
	torus.ring_segments = 6
	ring.mesh = torus
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 3.0
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring.material_override = m
	root.add_child(ring)
	ring.global_position = center + Vector3.UP * 0.12
	var tw := ring.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(1, 1, 1) * 1.02, 0.45).from(Vector3(0.15, 0.35, 0.15))
	tw.tween_property(m, "albedo_color:a", 0.0, 0.5)
	tw.chain().tween_callback(ring.queue_free)


## The Vanguard's Contact Barrier. It stops everyone's fire, its caster's included, and is
## the one wall an ability owns: `owner_pawn` is what lets every peer clear the mirror.
static func spawn_barrier(pawn: Pawn, width: float, hp: float, life: float) -> BarrierBody:
	var body := spawn_wall(pawn, 0.0, 2.0, width, 2.2, hp, life)
	if body != null:
		body.owner_pawn = pawn
	return body


## A hard-light wall, placed relative to the caster's facing.
static func spawn_wall(pawn: Pawn, side_offset: float, forward: float, width: float, height: float, hp: float, life: float) -> BarrierBody:
	var root := effect_root(pawn)
	if root == null or pawn == null:
		return null
	var body := BarrierBody.new()
	body.setup(hp, life)
	var mesh := Kit.make_box(Vector3(width, height, 0.25), Kit.material("barrier"))
	body.add_child(mesh)
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(width, height, 0.25)
	cs.shape = shape
	body.add_child(cs)
	var basis := pawn.global_transform.basis
	var pos := pawn.global_position + basis.x * side_offset + -basis.z * forward
	pos.y = pawn.global_position.y + height * 0.5
	root.add_child(body)
	body.global_position = pos
	body.rotation.y = pawn.yaw
	Audio.play_3d("ability_barrier", pos, -2.0)
	return body


static func spawn_pod(pawn: Pawn, radius: float, life: float, heal_per_second: float = 8.0) -> PodNode:
	var root := effect_root(pawn)
	if root == null or pawn == null:
		return null
	var pod := PodNode.new()
	pod.radius = radius
	pod.life = life
	pod.team = pawn.team
	pod.heal_per_second = heal_per_second
	var shell := Kit.make_cylinder(0.3, 0.5, Kit.solid_material(Color(0.2, 0.7, 1.0), 1.2))
	pod.add_child(shell)
	var ring := Kit.make_cylinder(radius, 0.02, Kit.material("barrier"))
	ring.position.y = -0.4
	pod.add_child(ring)
	root.add_child(pod)
	pod.global_position = pawn.global_position + -pawn.global_transform.basis.z * 0.8 + Vector3.UP * 0.3
	Audio.play_3d("ability_pod", pod.global_position, -2.0)
	return pod


static func spawn_drone(pawn: Pawn, radius: float, life: float, orbit: float = 1.6, phase: float = 0.0) -> DroneNode:
	var root := effect_root(pawn)
	if root == null or pawn == null:
		return null
	var d := DroneNode.new()
	d.owner_pawn = pawn
	d.radius = radius
	d.life = life
	d.orbit = orbit
	d.orbit_phase = phase
	var body := Kit.make_box(Vector3(0.22, 0.1, 0.22), Kit.solid_material(Color(0.15, 0.55, 0.9), 1.6))
	d.add_child(body)
	var eye := Kit.make_cylinder(0.03, 0.06, Kit.solid_material(Color(1, 0.3, 0.4), 3.0))
	eye.rotation.x = PI * 0.5
	eye.position.z = -0.12
	d.add_child(eye)
	root.add_child(d)
	d.global_position = pawn.global_position + Vector3.UP * 2.1
	return d


## A ring of points describing a disc in the local XY plane, facing +/-Z. Used as the
## convex hull of a shield's collision pane so the collider matches the visual.
static func disc_points(radius: float, half_depth: float, segments: int = 16) -> PackedVector3Array:
	var pts := PackedVector3Array()
	var seg := maxi(6, segments)
	for i in seg:
		var a := TAU * float(i) / float(seg)
		var x := cos(a) * radius
		var y := sin(a) * radius
		pts.append(Vector3(x, y, half_depth))
		pts.append(Vector3(x, y, -half_depth))
	return pts


## The Vanguard's Mobile Shield: see and shoot through it, walk slower behind it.
static func spawn_mobile_shield(pawn: Pawn, radius: float, life: float, slow: float, hp: float = 180.0) -> ShieldBody:
	return _spawn_shield(pawn, "shield", radius, life, true, slow, false, Color(0.3, 0.8, 1.0), 0.3, 2.0, hp)


## The Sentinel's Precise Deflection: nothing passes it, the gun is holstered, and the pane
## cannot be broken by fire. A health of 0 or less makes it unbreakable.
static func spawn_deflect_shield(pawn: Pawn, radius: float, life: float, speed_mult: float, hp: float = 0.0) -> ShieldBody:
	return _spawn_shield(pawn, "deflect", radius, life, false, speed_mult, true, Color(0.85, 0.5, 1.0), 0.42, 3.2, hp)


## A flat blighted pool. `center` is the impact point the round landed on.
static func spawn_blight(pawn: Pawn, center: Vector3, radius: float, life: float, tick_damage: float) -> BlightNode:
	var root := effect_root(pawn)
	if root == null:
		return null
	var pool := BlightNode.new()
	pool.name = "BlightPool"
	pool.owner_pawn = pawn
	pool.team = pawn.team if pawn != null else -1
	pool.radius = radius
	pool.life = life
	pool.tick_damage = tick_damage
	var disc := Kit.make_cylinder(radius, 0.04, Kit.glass_material(Color(0.3, 1.0, 0.45), 0.32, 1.2, 0, false))
	disc.position.y = 0.02
	pool.add_child(disc)
	var rim := Kit.make_bezel(radius, 0.06, Kit.solid_material(Color(0.35, 1.0, 0.5), 2.6), 26)
	rim.position.y = 0.05
	pool.add_child(rim)
	root.add_child(pool)
	pool.global_position = center + Vector3.UP * 0.01
	pool.scale = Vector3(0.35, 1.0, 0.35)
	var tw := pool.create_tween()
	tw.tween_property(pool, "scale", Vector3.ONE, 0.22)
	Audio.play_3d("ability_pod", pool.global_position, -9.0)
	return pool


## The lightning field a Static Blink leaves at its landing point.
static func spawn_static_zone(pawn: Pawn, center: Vector3, radius: float, life: float) -> StaticZoneNode:
	var root := effect_root(pawn)
	if root == null:
		return null
	var zone := StaticZoneNode.new()
	zone.name = "StaticField"
	zone.owner_pawn = pawn
	zone.team = pawn.team if pawn != null else 0
	zone.radius = radius
	zone.life = life
	var disc := Kit.make_cylinder(radius, 0.05, Kit.glass_material(Color(0.5, 0.8, 1.0), 0.26, 1.4, 0, false))
	disc.position.y = 0.03
	zone.add_child(disc)
	var rim := Kit.make_bezel(radius, 0.07, Kit.solid_material(Color(0.55, 0.85, 1.0), 2.8), 26)
	rim.position.y = 0.05
	zone.add_child(rim)
	var column := Kit.make_cylinder(radius * 0.9, 2.6, Kit.glass_material(Color(0.45, 0.75, 1.0), 0.07, 0.8, 0, true))
	column.position.y = 1.3
	zone.add_child(column)
	for i in 4:
		var arc := Kit.make_box(Vector3(0.035, 2.2, 0.035), Kit.solid_material(Color(0.75, 0.92, 1.0), 3.0))
		var a := TAU * float(i) / 4.0
		arc.position = Vector3(cos(a) * radius * 0.55, 1.1, sin(a) * radius * 0.55)
		zone.add_child(arc)
		zone.arcs.append(arc)
	root.add_child(zone)
	zone.global_position = center + Vector3.UP * 0.01
	Audio.play_3d("ability_pulse", zone.global_position, -4.0)
	return zone


static func _spawn_shield(pawn: Pawn, kind: String, radius: float, life: float, pass_team: bool, speed_mult: float, hide_gun: bool, tint: Color, alpha: float, energy: float, hp: float) -> ShieldBody:
	var root := effect_root(pawn)
	if root == null or pawn == null:
		return null
	var body := ShieldBody.new()
	body.name = "ShotShield"
	body.setup(pawn, kind, radius, life, pass_team, speed_mult, hide_gun, hp)
	# The glass family is cached by look, so a breakable pane needs its own copy: mutating
	# the shared material would age every shield on the map at once. A pane fire cannot
	# break never changes look, so it can share the cached one.
	var pane_mat: StandardMaterial3D = Kit.glass_material(tint, alpha, energy, 1, true)
	if hp > 0.0:
		pane_mat = pane_mat.duplicate()
	var pane := Kit.make_cylinder(radius, 0.05, pane_mat)
	pane.rotation.x = PI * 0.5
	body.add_child(pane)
	var rim_mat := Kit.solid_material(tint, 2.2)
	var rim := Kit.make_bezel(radius, 0.04, rim_mat, 24)
	rim.rotation.x = PI * 0.5
	body.add_child(rim)
	# Wear is only ever shown on a pane that can be worn down, so only that pane pays for
	# the materials it ages and the hairline cracks it reveals.
	if hp > 0.0:
		body._pane_mat = pane_mat
		body._rim_mat = rim_mat
		body._base_tint = tint
		body._base_alpha = alpha
		body._base_energy = energy
		for i in ShieldBody.CRACK_COUNT:
			var angle := TAU * float(i) / float(ShieldBody.CRACK_COUNT) + 0.35
			var length := radius * (0.5 + 0.16 * float(i % 3))
			var crack := Kit.make_box(Vector3(length, 0.022, 0.018), Kit.solid_material(Color(1.0, 0.95, 0.92), 1.8))
			var mid := radius * (0.42 + 0.09 * float(i % 2))
			crack.position = Vector3(cos(angle) * mid, sin(angle) * mid, -0.045)
			crack.rotation.z = angle
			crack.visible = false
			body.add_child(crack)
			body._cracks.append(crack)
	var cs := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	shape.points = disc_points(radius, 0.07)
	cs.shape = shape
	body.add_child(cs)
	root.add_child(body)
	body.global_position = pawn.global_position + Vector3.UP * (0.55 + radius)
	return body


## One entry point for the routed ability props, so the server and every mirroring peer
## build exactly the same object from the same payload.
static func spawn_kind(kind: String, pawn: Pawn, center: Vector3, radius: float, duration: float, power: float, health: float = 0.0) -> Node:
	match kind:
		"pod":
			# The gadget's power is its armour cap, not a rate: the pod tops up 8 a second.
			return spawn_pod(pawn, radius, duration, 8.0)
		"shield":
			return spawn_mobile_shield(pawn, radius, duration, power, health if health > 0.0 else 180.0)
		"deflect":
			return spawn_deflect_shield(pawn, radius, duration, power, health)
		"barrier":
			return spawn_barrier(pawn, maxf(2.0, radius), power, duration)
		"blight":
			return spawn_blight(pawn, center, radius, duration, power)
		"static":
			return spawn_static_zone(pawn, center, radius, duration)
		"pulse":
			# The sweep itself: a ring on the ground, at the reach it painted.
			spawn_ring(pawn, center, maxf(1.0, radius), Color(0.35, 0.85, 1.0))
			return null
		"drone":
			return spawn_drone(pawn, radius, duration)
	return null


## A short-lived beam for piercing ultimates. Drawn on every viewer; the damage
## itself is resolved on the server.
static func spawn_beam(pawn: Pawn, from: Vector3, to: Vector3, color: Color, width: float = 0.07) -> void:
	var root := effect_root(pawn)
	if root == null:
		return
	var length := from.distance_to(to)
	if length < 0.1:
		return
	var beam := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(width, width, length)
	beam.mesh = box
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 4.0
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam.material_override = m
	root.add_child(beam)
	beam.global_position = (from + to) * 0.5
	beam.look_at(to, Vector3.UP)
	var tw := beam.create_tween()
	tw.tween_property(m, "albedo_color:a", 0.0, 0.28)
	tw.tween_callback(beam.queue_free)
