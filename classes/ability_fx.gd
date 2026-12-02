class_name AbilityFx
extends RefCounted
## Shared procedural effects for class abilities and ultimates. Everything is
## built from primitives, so effects need no scene or imported asset. Keeping the
## geometry here means a gadget and an ultimate cannot drift into two styles.

class BarrierBody extends StaticBody3D:
	var hp: float = 400.0
	var life: float = 12.0

	func setup(p_hp: float, p_life: float) -> void:
		hp = p_hp
		life = p_life
		collision_layer = Kit.BARRIER_LAYER
		collision_mask = 0
		add_to_group("barrier")

	func take_damage(amount: float) -> void:
		hp -= amount
		if hp <= 0.0:
			queue_free()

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
			if p.is_alive and p.team == team and p.global_position.distance_to(global_position) <= radius:
				p.refill_ammo()
				p.health.add_bonus(heal_per_second)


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
		for enemy in Game.enemies_of(owner_pawn.team):
			if enemy.is_alive and enemy.global_position.distance_to(global_position) <= radius:
				if _can_see(enemy):
					Game.reveal_enemy(owner_pawn.team, enemy, 1.5)

	func _can_see(target: Pawn) -> bool:
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(global_position, target.get_head_position(), Kit.WORLD_LAYER)
		return space.intersect_ray(q).is_empty()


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
