class_name Foundry
extends Node3D
## "Foundry" — the shipped arena. 64x64 m, three lanes around a centre deck with a
## catwalk over it, an underpass beneath it, a west tunnel and an east loading bay.
## Geometry is generated from a brush list, merged per material, then baked into a
## NavigationRegion3D at runtime.
##
## The same builder is the template for the planned maps (docs/maps.md).

const HALF := 32.0
const BRIDGE_Y := 2.4
## The underpass: a covered corridor under the centre deck, its floor top here and the
## deck's own underside as the ceiling, so the interior is 3 m tall. Reached by a
## stairwell at each end (|x| 5-11, |z| < 3).
const UNDER_Y := -4.0
const UNDER_HALF_X := 11.5
const UNDER_HALF_Z := 4.0
const WELL_X := 5.0
const WELL_OUTER := 11.0
const WELL_HALF_Z := 3.0
## Z at the middle of the blast wall that closes each spawn bay's mouth. The bay
## doors are the corner strip between that wall and the side pillars behind it.
const SPAWN_WALL_Z := 21.5
const SPAWN_PILLAR_Z := 28.75

var nav_region: NavigationRegion3D
var geo_root: Node3D
var spawns: Dictionary = { 0: [], 1: [] }
var lanes: Array = []
var pickups: Array = []
var _cover_spots: Array = []


func build() -> void:
	_environment()
	geo_root = Node3D.new()
	geo_root.name = "Geometry"
	add_child(geo_root)
	_build_arena()
	_build_spawns()
	_build_decor()
	_build_health_pickups()
	_bake_navigation()
	_lights()
	lanes = [
		Vector3(-20.0, 0.0, 0.0),
		Vector3(0.0, BRIDGE_Y, 0.0),
		Vector3(20.0, 0.0, 2.0),
	]


func _brushes() -> Array:
	var b: Array = []
	# --- floor ---------------------------------------------------------------
	b.append({"pos": Vector3(0, -0.5, 20), "size": Vector3(64, 1, 24), "mat": "floor"})
	b.append({"pos": Vector3(0, -0.5, -20), "size": Vector3(64, 1, 24), "mat": "floor"})
	b.append({"pos": Vector3(-22, -0.5, 0), "size": Vector3(20, 1, 16), "mat": "catwalk"})
	b.append({"pos": Vector3(22, -0.5, 0), "size": Vector3(20, 1, 16), "mat": "catwalk"})

	# --- centre deck ---------------------------------------------------------
	# The middle used to be a pit open to the void, so every rotation had to take the
	# bridge or give the centre away. It is walkable deck now, closed around the two
	# stairwells that drop into the underpass: the hole is gone and the crossing gained a
	# second level instead of a hazard.
	b.append({"pos": Vector3(0, -0.5, 0), "size": Vector3(10, 1, 16), "mat": "floor"})
	for s in [1.0, -1.0]:
		b.append({"pos": Vector3(11.5 * s, -0.5, 0), "size": Vector3(1, 1, 16), "mat": "floor"})
		for zs in [1.0, -1.0]:
			b.append({"pos": Vector3(8.0 * s, -0.5, 5.5 * zs), "size": Vector3(6, 1, 5), "mat": "floor"})

	# --- underpass -----------------------------------------------------------
	# A covered corridor under the deck: floor at UNDER_Y, the deck as its ceiling. Eight
	# metres of interior with cover in the middle, which is the map's close-quarters route
	# — an SMG or shotgun can cross the centre without stepping onto the bridge or a lane.
	b.append({"pos": Vector3(0, UNDER_Y - 0.5, 0), "size": Vector3(UNDER_HALF_X * 2.0, 1, UNDER_HALF_Z * 2.0 + 1.0), "mat": "floor"})
	# "wall", not "panel": the metallic panel family needs a reflection probe or sky light
	# to read, and underground it renders as a black slab. The matte wall family is what
	# keeps the corridor legible on omni light alone.
	for zs in [1.0, -1.0]:
		b.append({"pos": Vector3(0, UNDER_Y + 1.5, (UNDER_HALF_Z + 0.5) * zs), "size": Vector3(UNDER_HALF_X * 2.0, 3, 1), "mat": "wall"})
	for s in [1.0, -1.0]:
		b.append({"pos": Vector3((UNDER_HALF_X + 0.5) * s, UNDER_Y + 1.5, 0), "size": Vector3(1, 3, UNDER_HALF_Z * 2.0), "mat": "wall"})
	# One flight per stairwell: 0.5 m risers, 0.75 m treads, 4 m of drop over the 6 m
	# opening. The flights descend from the deck's outer edge inward, so both landings open
	# into the corridor between them instead of into a pocket behind a wall of treads.
	# Treads are blocks from the corridor floor to their own top, the same rule the bridge
	# stairs follow, so nothing can crawl in underneath.
	for s in [1.0, -1.0]:
		for i in 7:
			var top: float = -0.5 * float(i + 1)
			var h: float = top - UNDER_Y
			b.append({"pos": Vector3((WELL_OUTER - 0.375 - 0.75 * float(i)) * s, UNDER_Y + h * 0.5, 0), "size": Vector3(0.75, h, WELL_HALF_Z * 2.0), "mat": "catwalk"})
	# Corridor cover: a crate island with pillars staggered around it, so the 22 m lane is
	# broken into rooms a close-quarters class can close through instead of a shooting alley.
	b.append({"pos": Vector3(0, UNDER_Y + 0.8, 0), "size": Vector3(2.2, 1.6, 2.2), "mat": "crate"})
	for s in [1.0, -1.0]:
		for zs in [1.0, -1.0]:
			b.append({"pos": Vector3(2.6 * s, UNDER_Y + 1.5, 2.4 * zs), "size": Vector3(1, 3, 1), "mat": "wall"})

	# --- central catwalk and stairs -----------------------------------------
	b.append({"pos": Vector3(0, BRIDGE_Y - 0.2, 0), "size": Vector3(7, 0.4, 16), "mat": "catwalk"})
	# Each tread is a block from the floor to its own top, not a 0.6 m slab hanging in the
	# air: the slab version left a 1.2 m crawlspace under the upper treads that a crouched
	# slide could enter from the side, where the body shared space with the tread above it
	# and only the stance rule stood between it and a shove into the step. A full block has
	# no space to get into, and the stairs read as solid mass instead of floating planks.
	for i in 4:
		var top: float = 0.6 * (i + 1)
		b.append({"pos": Vector3(0, top * 0.5, 10.9 - i * 1.0), "size": Vector3(7, top, 1.0), "mat": "catwalk"})
		b.append({"pos": Vector3(0, top * 0.5, -10.9 + i * 1.0), "size": Vector3(7, top, 1.0), "mat": "catwalk"})

	# --- perimeter ----------------------------------------------------------
	b.append({"pos": Vector3(0, 4, 32.75), "size": Vector3(67, 8, 1.5), "mat": "wall"})
	b.append({"pos": Vector3(0, 4, -32.75), "size": Vector3(67, 8, 1.5), "mat": "wall"})
	b.append({"pos": Vector3(-32.75, 4, 0), "size": Vector3(1.5, 8, 67), "mat": "wall"})
	b.append({"pos": Vector3(32.75, 4, 0), "size": Vector3(1.5, 8, 67), "mat": "wall"})

	# --- lane dividers: gaps at z +-10 become the flank connectors ----------
	b.append({"pos": Vector3(-13, 2.5, -21), "size": Vector3(1, 5, 22), "mat": "panel"})
	b.append({"pos": Vector3(-13, 2.5, 21), "size": Vector3(1, 5, 22), "mat": "panel"})
	b.append({"pos": Vector3(13, 2.5, -21), "size": Vector3(1, 5, 22), "mat": "panel"})
	b.append({"pos": Vector3(13, 2.5, 21), "size": Vector3(1, 5, 22), "mat": "panel"})

	# --- west tunnel --------------------------------------------------------
	b.append({"pos": Vector3(-22, 4.6, 0), "size": Vector3(18, 0.4, 13), "mat": "panel"})
	b.append({"pos": Vector3(-30, 2.2, -6), "size": Vector3(0.8, 4.4, 0.8), "mat": "panel"})
	b.append({"pos": Vector3(-30, 2.2, 6), "size": Vector3(0.8, 4.4, 0.8), "mat": "panel"})
	b.append({"pos": Vector3(-16, 2.2, -6), "size": Vector3(0.8, 4.4, 0.8), "mat": "panel"})
	b.append({"pos": Vector3(-16, 2.2, 6), "size": Vector3(0.8, 4.4, 0.8), "mat": "panel"})
	b.append({"pos": Vector3(-18, 0.6, 0), "size": Vector3(1.2, 1.2, 9), "mat": "crate"})

	# --- east loading bay: container stacks ---------------------------------
	b.append({"pos": Vector3(20, 1.5, -14), "size": Vector3(8, 3, 4), "mat": "crate"})
	b.append({"pos": Vector3(25, 1.5, -6), "size": Vector3(6, 3, 8), "mat": "crate"})
	b.append({"pos": Vector3(19, 1.5, 5), "size": Vector3(7, 3, 5), "mat": "crate"})
	b.append({"pos": Vector3(26, 4.2, -6), "size": Vector3(4, 2.4, 6), "mat": "crate"})
	b.append({"pos": Vector3(28, 1.2, 13), "size": Vector3(5, 2.4, 4), "mat": "panel"})

	# --- cover around the centre and along the lanes ------------------------
	for piece in cover_boxes():
		var piece_dict: Dictionary = piece
		b.append(piece_dict.duplicate())

	# --- spawn bays ---------------------------------------------------------
	# Each bay is closed toward the centre by a blast wall across its mouth, with the two
	# doors pushed out to the front corners behind the side pillars. Nothing that can be
	# shot from inside a bay reaches the enemy bay, so the long lane cannot drop a pawn
	# in its spawn in the first seconds after the deploy freeze lifts.
	# "wall", not "panel": a bay has one omni light and no reflection probe, and the
	# metallic panel reads as a black slab under those conditions. The matte wall family
	# is what makes the blast face legible from the spawn.
	b.append({"pos": Vector3(0, 1.7, SPAWN_WALL_Z), "size": Vector3(18, 3.4, 1), "mat": "wall"})
	b.append({"pos": Vector3(0, 1.7, -SPAWN_WALL_Z), "size": Vector3(18, 3.4, 1), "mat": "wall"})
	for s in [1.0, -1.0]:
		for x in [-9.0, 9.0]:
			b.append({"pos": Vector3(x, 2, SPAWN_PILLAR_Z * s), "size": Vector3(1, 4, 8), "mat": "wall"})
	return b


## The authored cover, once. Bots station on the faces of these pieces, so the list is the
## single source of truth for both the geometry and `cover_spots()`.
## Panels are 1.2 m tall — level with a crouched chest, so a body behind one is safe while
## it crouches and exposed standing — and the flank clusters are full-height crates.
static func cover_boxes() -> Array:
	return [
		{"pos": Vector3(-9, 0.6, 6), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(9, 0.6, 6), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-9, 0.6, -6), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(9, 0.6, -6), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-6, 0.6, 14), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(6, 0.6, 14), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-6, 0.6, -14), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(6, 0.6, -14), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-24, 0.6, 12), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(24, 0.6, -12), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-24, 0.6, -12), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(24, 0.6, 12), "size": Vector3(4, 1.2, 1.0), "mat": "panel"},
		{"pos": Vector3(-10, 1.0, 18), "size": Vector3(2, 2, 2), "mat": "crate"},
		{"pos": Vector3(10, 1.0, 18), "size": Vector3(2, 2, 2), "mat": "crate"},
		{"pos": Vector3(-10, 1.0, -18), "size": Vector3(2, 2, 2), "mat": "crate"},
		{"pos": Vector3(10, 1.0, -18), "size": Vector3(2, 2, 2), "mat": "crate"},
	]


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


func _build_arena() -> void:
	Kit.build_brushes(geo_root, _brushes())

	# Emissive trim strips: cheap wayfinding without a single texture.
	var trim: Array = []
	# One lit lip per stairwell: the openings are how a player finds the underpass, and a
	# bright frame around a hole reads before the stairs themselves do.
	for s in [1.0, -1.0]:
		for xe in [WELL_X + 0.05, WELL_OUTER - 0.05]:
			trim.append({"pos": Vector3(xe * s, 0.02, 0), "size": Vector3(0.16, 0.04, WELL_HALF_Z * 2.0), "mat": "trim", "collide": false})
		for zs in [1.0, -1.0]:
			trim.append({"pos": Vector3((WELL_X + WELL_OUTER) * 0.5 * s, 0.02, (WELL_HALF_Z - 0.05) * zs), "size": Vector3(WELL_OUTER - WELL_X, 0.04, 0.16), "mat": "trim", "collide": false})
			# Corridor guides: two dull lines down the underpass floor and a lit line under each
		# ceiling edge, so the route reads underground without lighting the whole room.
		for zs in [1.0, -1.0]:
			trim.append({"pos": Vector3(0, UNDER_Y + 0.02, (UNDER_HALF_Z - 0.5) * zs), "size": Vector3(WELL_X * 2.0 - 0.8, 0.04, 0.16), "mat": "guide", "collide": false})
			trim.append({"pos": Vector3(0, -1.06, (UNDER_HALF_Z - 0.1) * zs), "size": Vector3(WELL_OUTER * 2.0 - 2.0, 0.1, 0.1), "mat": "guide", "collide": false})
	for z in [12.0, -12.0]:
		trim.append({"pos": Vector3(0, 0.02, z), "size": Vector3(56, 0.04, 0.25), "mat": "trim", "collide": false})
	trim.append({"pos": Vector3(-12.2, 2.6, 0), "size": Vector3(0.12, 0.12, 15), "mat": "trim", "collide": false})
	trim.append({"pos": Vector3(12.2, 2.6, 0), "size": Vector3(0.12, 0.12, 15), "mat": "trim_warm", "collide": false})
	# Jamb strips: the bay doors are the corner gaps between a wall end and its pillar,
	# so the wall ends are what has to glow. They sit proud of the bay-facing face (the
	# first version was buried inside the wall slab and lit nothing).
	for s in [1.0, -1.0]:
		for x in [-8.8, 8.8]:
			trim.append({"pos": Vector3(x, 1.65, (SPAWN_WALL_Z + 0.55) * s), "size": Vector3(0.18, 3.3, 0.1), "mat": "trim", "collide": false})
		# Lintel line under the wall's top edge: the middle two spawns look straight at
		# this face, and a single lit beam is what keeps it from reading as a blank slab.
		trim.append({"pos": Vector3(0, 3.22, (SPAWN_WALL_Z + 0.55) * s), "size": Vector3(17.2, 0.1, 0.1), "mat": "guide", "collide": false})
	# Floor guides: a lit run from the spawn line out to each corner door, plus the strip
	# that carries on through the doorway, so the exit reads without a wall sign.
	for s in [1.0, -1.0]:
		for side in [-1.0, 1.0]:
			trim.append({"pos": Vector3(side * 5.6, 0.02, (SPAWN_WALL_Z + 3.4) * s), "size": Vector3(9.2, 0.04, 0.16), "mat": "guide", "collide": false})
			trim.append({"pos": Vector3(side * 11.0, 0.02, (SPAWN_WALL_Z + 1.6) * s), "size": Vector3(0.16, 0.04, 2.6), "mat": "guide", "collide": false})
	Kit.build_brushes(geo_root, trim)

func _build_spawns() -> void:
	var south := [Vector3(-5, 0, 27), Vector3(-1.6, 0, 28), Vector3(1.6, 0, 28), Vector3(5, 0, 27)]
	var north := [Vector3(-5, 0, -27), Vector3(-1.6, 0, -28), Vector3(1.6, 0, -28), Vector3(5, 0, -27)]
	for p in south:
		spawns[0].append(Transform3D(Basis(Vector3.UP, 0.0), p))
	for p in north:
		spawns[1].append(Transform3D(Basis(Vector3.UP, PI), p))

	var marker := Node3D.new()
	marker.name = "SpawnMarkers"
	add_child(marker)
	for team in [0, 1]:
		for t in spawns[team]:
			var m := Marker3D.new()
			m.position = t.origin
			marker.add_child(m)


func _build_decor() -> void:
	# Hanging hazard lamps over the centre deck: readable silhouette, no textures.
	for x in [-8.0, 8.0]:
		for z in [-8.0, 8.0]:
			var post := Kit.make_cylinder(0.08, 3.2, Kit.solid_material(Color(0.1, 0.11, 0.13)))
			post.position = Vector3(x, 4.4, z)
			add_child(post)
			var lamp := Kit.make_box(Vector3(0.6, 0.12, 0.6), Kit.material("trim"))
			lamp.position = Vector3(x, 2.85, z)
			add_child(lamp)


## Fixed health-pack spots: west tunnel, east loading bay, the contested centre
## catwalk, and one flank on each lane. Kept static so placement is testable.
static func health_pickup_positions() -> Array:
	return [
		Vector3(-22.0, 0.0, 0.0),
		Vector3(22.0, 0.0, 10.0),
		Vector3(0.0, BRIDGE_Y, 0.0),
		Vector3(-20.0, 0.0, 14.0),
		Vector3(18.0, 0.0, -4.0),
	]


func _build_health_pickups() -> void:
	var root := Node3D.new()
	root.name = "HealthPickups"
	add_child(root)
	var spots := health_pickup_positions()
	for i in spots.size():
		var pack := HealthPickup.new()
		pack.name = "HealthPickup%d" % i
		pack.index = i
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
	# Bake from collision shapes, not visual meshes: no GPU readback, and it is
	# exactly the geometry the pawns actually collide with.
	nav.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	nav.agent_radius = 0.5
	# A multiple of cell_height (0.25) so the bakery does not ceil it and warn.
	nav.agent_height = 2.0
	nav.agent_max_climb = 0.75
	nav.agent_max_slope = 45.0
	# Match the navigation map's defaults so the mesh is not re-rasterised.
	nav.cell_size = 0.25
	nav.cell_height = 0.25

	var data := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nav, data, geo_root)
	NavigationServer3D.bake_from_source_geometry_data(nav, data)
	nav_region.navigation_mesh = nav


func _environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.03, 0.05, 0.09)
	sky_mat.sky_horizon_color = Color(0.1, 0.13, 0.18)
	sky_mat.ground_bottom_color = Color(0.02, 0.02, 0.03)
	sky_mat.ground_horizon_color = Color(0.08, 0.09, 0.12)
	# The default 30-degree sun disc renders as a screen-filling yellow slab through
	# the open roof. A small, tight disc reads as a light source instead.
	sky_mat.sun_angle_max = 1.5
	sky_mat.sun_curve = 0.12
	sky_mat.sky_energy_multiplier = 0.85
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.15
	env.fog_enabled = true
	env.fog_light_color = Color(0.09, 0.12, 0.18)
	env.fog_density = 0.012
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.1

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)


func _lights() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "KeyLight"
	sun.light_color = Color(0.72, 0.8, 1.0)
	sun.light_energy = 1.15
	sun.rotation_degrees = Vector3(-52, 34, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)

	var accents := [
		{"pos": Vector3(-22, 3.6, 0), "color": Color(0.2, 0.85, 1.0), "energy": 3.2, "range": 18.0},
		{"pos": Vector3(22, 3.6, 0), "color": Color(1.0, 0.55, 0.2), "energy": 3.2, "range": 18.0},
		{"pos": Vector3(0, 5.0, 0), "color": Color(0.55, 0.85, 1.0), "energy": 3.6, "range": 20.0},
		{"pos": Vector3(0, 3.0, 24), "color": Color(0.35, 0.7, 1.0), "energy": 2.2, "range": 16.0},
		{"pos": Vector3(0, 3.0, -24), "color": Color(1.0, 0.45, 0.35), "energy": 2.2, "range": 16.0},
		# Spawn-bay work lights: close enough to the blast wall and both doors to read the
		# exit, dim enough to keep the bay darker than the arena.
		# Underpass work lights, dimmer than the deck's: the corridor should read as a
		# commitment, not a shortcut through the light.
		{"pos": Vector3(-4.0, UNDER_Y + 2.6, 0), "color": Color(0.2, 0.85, 1.0), "energy": 2.4, "range": 11.0},
		{"pos": Vector3(0.0, UNDER_Y + 2.6, 0), "color": Color(0.55, 0.85, 1.0), "energy": 2.8, "range": 12.0},
		{"pos": Vector3(4.0, UNDER_Y + 2.6, 0), "color": Color(1.0, 0.55, 0.2), "energy": 2.4, "range": 11.0},
		{"pos": Vector3(-6.5, 2.4, 22.8), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 8.0},
		{"pos": Vector3(6.5, 2.4, 22.8), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 8.0},
		{"pos": Vector3(-6.5, 2.4, -22.8), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 8.0},
		{"pos": Vector3(6.5, 2.4, -22.8), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 8.0},
	]
	for a in accents:
		var light := OmniLight3D.new()
		light.position = a["pos"]
		light.light_color = a["color"]
		light.light_energy = a["energy"]
		light.omni_range = a["range"]
		light.shadow_enabled = false
		add_child(light)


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
