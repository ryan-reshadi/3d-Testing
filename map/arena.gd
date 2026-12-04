class_name Arena
extends Node3D
## Shared arena base. Owns everything every map needs and nothing about its layout:
## the environment, merged geometry, spawn transforms, fixed health packs, the navigation
## bake, cover spots and the lane waypoints the squad director reads.
##
## A map supplies two things: `map_spec()` (spawns, bay samples, packs, segments, lanes,
## theme) and `_brushes()` (the geometry). Everything below is shared, which is what keeps
## ten arenas coherent: one bake, one pack builder, one cover probe, one set of spawn rules.

const FLOOR_TOP := 0.0
const WALL_HEIGHT := 8.0

var nav_region: NavigationRegion3D
var geo_root: Node3D
var spawns: Dictionary = {0: [], 1: []}
var lanes: Array = []
var pickups: Array = []
var _cover_spots: Array = []


func build() -> void:
	var spec := map_spec()
	_environment(spec)
	geo_root = Node3D.new()
	geo_root.name = "Geometry"
	add_child(geo_root)
	_build_arena(spec)
	_build_spawns(spec)
	_build_decor(spec)
	_build_health_pickups(spec)
	_bake_navigation()
	_build_lights(spec)
	lanes = (spec.get("lanes", []) as Array).duplicate()


## Overridden by every map. See `docs/maps.md` for the contract.
func map_spec() -> Dictionary:
	return {}


func theme() -> String:
	return str(map_spec().get("theme", ""))


func arena_half() -> Vector2:
	var h: Variant = map_spec().get("half", Vector2(32, 32))
	return h


func segments() -> Array:
	return (map_spec().get("segments", []) as Array)


func bay_samples(team: int) -> Array:
	var raw: Dictionary = map_spec().get("bay_samples", {})
	var out: Array = []
	for p in raw.get(team, []):
		out.append(p)
	return out


static func spawn_at(pos: Vector3, yaw: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw), pos)


# --- build hooks -------------------------------------------------------------

func _brushes() -> Array:
	return []


func _build_arena(spec: Dictionary) -> void:
	Kit.build_brushes(geo_root, _brushes(), 1.0, theme())
	_build_trim(spec)


func _build_trim(_spec: Dictionary) -> void:
	pass


func _build_spawns(spec: Dictionary) -> void:
	var raw: Dictionary = spec.get("spawns", {})
	var marker := Node3D.new()
	marker.name = "SpawnMarkers"
	add_child(marker)
	for team in [0, 1]:
		for t in raw.get(team, []):
			spawns[team].append(t)
			var m := Marker3D.new()
			m.position = (t as Transform3D).origin
			marker.add_child(m)


func _build_decor(_spec: Dictionary) -> void:
	pass


func _build_health_pickups(spec: Dictionary) -> void:
	var root := Node3D.new()
	root.name = "HealthPickups"
	add_child(root)
	# `load`, not the HealthPickup class: a pack calls back into Game, and Game names the
	# arena type, so a static reference here would close a class cycle. Resolving the script
	# at runtime keeps the dependency one-way (health_pickup -> Game -> Arena).
	var pack_script: Script = load("res://map/health_pickup.gd")
	var spots: Array = spec.get("pickups", [])
	for i in spots.size():
		var pack: Node3D = pack_script.new()
		pack.name = "HealthPickup%d" % i
		pack.set("index", i)
		pack.position = spots[i]
		root.add_child(pack)
		pickups.append(pack)


func health_pickups() -> Array:
	return pickups


func _bake_navigation() -> void:
	nav_region = NavigationRegion3D.new()
	nav_region.name = "Navigation"
	add_child(nav_region)
	var nav := NavigationMesh.new()
	# Bake from collision shapes, not visual meshes: no GPU readback, and it is exactly the
	# geometry the pawns actually collide with.
	nav.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	nav.agent_radius = 0.5
	# A multiple of cell_height (0.25) so the bakery does not ceil it and warn.
	nav.agent_height = 2.0
	nav.agent_max_climb = 0.75
	nav.agent_max_slope = 45.0
	nav.cell_size = 0.25
	nav.cell_height = 0.25

	var data := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nav, data, geo_root)
	NavigationServer3D.bake_from_source_geometry_data(nav, data)
	nav_region.navigation_mesh = nav


# --- spawns and lanes --------------------------------------------------------

func spawn_transform(team: int, index: int) -> Transform3D:
	var list: Array = spawns.get(team, [])
	if list.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3(0, 1, 0))
	return list[index % list.size()]


func spawn_center(team: int) -> Vector3:
	var list: Array = spawns.get(team, [])
	if list.is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for t in list:
		sum += (t as Transform3D).origin
	return sum / float(list.size())


func lane_points() -> Array:
	return lanes.duplicate()


# --- cover -------------------------------------------------------------------

## The authored cover, once. Bots station on the faces of these pieces, so the list is the
## single source of truth for both the geometry and `cover_spots()`.
func cover_boxes() -> Array:
	return (map_spec().get("cover", []) as Array)


## Where a body can stand to use the authored cover: one point per face, offset far enough
## that a 0.4 m capsule does not clip the piece. Built on first use rather than at bake
## time, because the colliders have to be in the physics space before a shape query can
## tell whether the point is actually free.
func cover_spots() -> Array:
	if not _cover_spots.is_empty():
		return _cover_spots
	var raw: Array = []
	for piece in cover_boxes():
		var pos: Vector3 = piece["pos"]
		var size: Vector3 = piece["size"]
		var floor_y: float = pos.y - size.y * 0.5
		for side in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
			var stand := Vector3(
				pos.x + side.x * (size.x * 0.5 + 0.8),
				floor_y,
				pos.z + side.z * (size.z * 0.5 + 0.8)
			)
			raw.append({ "pos": stand, "facing": -side, "height": size.y })
	var space: PhysicsDirectSpaceState3D = null
	if is_inside_tree():
		space = get_world_3d().direct_space_state
	var kept: Array = []
	if space != null:
		for spot in raw:
			if _stand_fits(space, spot["pos"]):
				kept.append(spot)
	# Fall back to the geometric points when nothing passed the probe: a headless bake can
	# query a space that has not registered this frame's colliders yet.
	_cover_spots = kept if not kept.is_empty() else raw
	return _cover_spots


func _stand_fits(space: PhysicsDirectSpaceState3D, pos: Vector3) -> bool:
	var probe := CapsuleShape3D.new()
	probe.radius = 0.36
	probe.height = 1.7
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, pos + Vector3.UP * 0.9)
	query.collision_mask = Kit.MOVE_MASK
	query.margin = 0.01
	return space.intersect_shape(query, 1).is_empty()


# --- look --------------------------------------------------------------------

func _environment(spec: Dictionary) -> void:
	var theme_id := theme()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Kit.theme_color(theme_id, "sky_top", Color(0.03, 0.05, 0.09))
	sky_mat.sky_horizon_color = Kit.theme_color(theme_id, "sky_horizon", Color(0.1, 0.13, 0.18))
	sky_mat.ground_bottom_color = Color(0.02, 0.02, 0.03)
	sky_mat.ground_horizon_color = Color(0.08, 0.09, 0.12)
	# A small, tight sun disc: the default 30-degree one fills an open roof with yellow.
	sky_mat.sun_angle_max = 1.5
	sky_mat.sun_curve = 0.12
	sky_mat.sky_energy_multiplier = 0.85
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = float(spec.get("ambient", 0.55))
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.15
	env.fog_enabled = true
	env.fog_light_color = Kit.theme_color(theme_id, "fog", Color(0.09, 0.12, 0.18))
	env.fog_density = float(spec.get("fog", 0.012))
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.1

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)


func _build_lights(spec: Dictionary) -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "KeyLight"
	sun.light_color = Kit.theme_color(theme(), "sun", Color(0.72, 0.8, 1.0))
	sun.light_energy = float(spec.get("sun_energy", 1.15))
	sun.rotation_degrees = spec.get("sun_rotation", Vector3(-52, 34, 0))
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)

	for a in spec.get("accents", []):
		var light := OmniLight3D.new()
		light.position = a.get("pos", Vector3.ZERO)
		light.light_color = a.get("color", Color(0.55, 0.85, 1.0))
		light.light_energy = float(a.get("energy", 2.4))
		light.omni_range = float(a.get("range", 14.0))
		light.shadow_enabled = false
		add_child(light)
