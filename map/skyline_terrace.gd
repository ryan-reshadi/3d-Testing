class_name SkylineTerrace
extends Arena
## "Skyline Terrace" — 60x60 m of rooftop. A plaza under three high walks at 4.8, a terrace nest
## that watches two bridges, a low service deck and a roof garden up top. Ranger and Sentinel
## map: every rotation is a choice between the walk and the ground under it.

const HX := 30.0
const HZ := 30.0
const WALK_Y := 4.8
const NEST_Y := 2.4
const DECK_H := 2.9
const GARDEN_Y := 4.8


static func cover_data() -> Array:
	return [
		# Plaza planters.
		# Planters leave four corner gaps so the plaza is never a pen.
		Blueprint.panel(0, 6, 6, 1), Blueprint.panel(0, -6, 6, 1),
		Blueprint.panel(6, 0, 1, 6), Blueprint.panel(-6, 0, 1, 6),
		Blueprint.crate(10, 10, 2), Blueprint.crate(-10, -10, 2),
		# High walk.
		Blueprint.panel(8, -8, 6, 1, WALK_Y), Blueprint.panel(-8, 8, 6, 1, WALK_Y),
		# Terrace nest.
		Blueprint.panel(17, -20, 4, 1, NEST_Y), Blueprint.crate(16, -24, 2, NEST_Y),
		# Service deck.
		Blueprint.panel(0, -18, 8, 1), Blueprint.panel(-8, -14, 1, 6),
		# Roof garden.
		Blueprint.panel(-17, 20, 4, 1, GARDEN_Y), Blueprint.crate(-24, 16, 2, GARDEN_Y),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "skyline_terrace",
		"name": "Skyline Terrace",
		"half": Vector2(HX, HZ),
		"theme": "skyline",
		"sun_energy": 0.8,
		"ambient": 0.45,
		"fog": 0.014,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(6, 0, 6),
			Vector3(0, WALK_Y, 0),
			Vector3(22, NEST_Y, -22),
			Vector3(0, 0, -15),
			Vector3(-22, GARDEN_Y, 22),
			Vector3(22, 0, 10),
			Vector3(-22, 0, -6),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Plaza", "anchor": Vector3(0, 0, 0), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "High Walk", "anchor": Vector3(0, WALK_Y, 0), "favors": ["ranger", "sentinel"], "tag": "BR"},
			{"name": "Terrace Nest", "anchor": Vector3(20, NEST_Y, -23), "favors": ["sentinel", "support"], "tag": "RS"},
			{"name": "Service Deck", "anchor": Vector3(0, 0, -15), "favors": ["warden", "ranger"], "tag": "TR"},
			{"name": "Roof Garden", "anchor": Vector3(-22, GARDEN_Y, 20), "favors": ["support", "warden"], "tag": "PK"},
		],
		"lanes": [
			Vector3(0.0, 0.0, 0.0),
			Vector3(0.0, WALK_Y, 0.0),
			Vector3(-22.0, 0.0, -6.0),
		],
		"accents": [
			{"pos": Vector3(0, 3.0, 0), "color": Color(0.6, 0.85, 1.0), "energy": 2.4, "range": 15.0},
			{"pos": Vector3(0, 6.2, 0), "color": Color(1.0, 0.85, 0.6), "energy": 2.6, "range": 15.0},
			{"pos": Vector3(20, 3.6, -20), "color": Color(1.0, 0.7, 0.4), "energy": 2.4, "range": 13.0},
			{"pos": Vector3(0, 2.2, -15), "color": Color(0.55, 0.9, 1.0), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(-20, 6.2, 20), "color": Color(0.75, 1.0, 0.7), "energy": 2.4, "range": 13.0},
			{"pos": Vector3(0, 3.0, 26), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -26), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	b.append(Blueprint.slab(0, 0, HX * 2.0, HZ * 2.0))
	b.append_array(Blueprint.perimeter(half))

	# --- high walks: two parallel spans and one crossing, all at 4.8 ------------
	b.append(Blueprint.slab(0, -8, 48, 4, WALK_Y, "catwalk", 0.2))
	b.append(Blueprint.slab(0, 8, 48, 4, WALK_Y, "catwalk", 0.2))
	b.append(Blueprint.slab(0, 0, 4, 20, WALK_Y, "catwalk", 0.2))
	b.append(Blueprint.rail(0, -10.1, 48, 0.2, WALK_Y))
	b.append(Blueprint.rail(0, 10.1, 48, 0.2, WALK_Y))
	b.append(Blueprint.rail(-24.1, -8, 0.2, 4, WALK_Y))
	b.append(Blueprint.rail(24.1, 8, 0.2, 4, WALK_Y))
	# Both ramps approach a walk edge square on: a ramp that runs along under a slab is
	# chopped to nothing by the bake's head room.
	b.append_array(Blueprint.ramp(Vector3(-20, 0, 2.4), Vector3(0, 0, -1), 8.4, 4.0, 0.0, WALK_Y))
	b.append_array(Blueprint.ramp(Vector3(20, 0, -2.4), Vector3(0, 0, 1), 8.4, 4.0, 0.0, WALK_Y))

	# --- terrace nest: a corner platform that sees both east spans --------------
	b.append(Blueprint.slab(20, -20, 12, 12, NEST_Y, "catwalk", 0.14))
	b.append(Blueprint.rail(20, -26.1, 12, 0.2, NEST_Y))
	b.append(Blueprint.rail(26.1, -20, 0.2, 12, NEST_Y))
	# Ramps end at the platform lip, never under the slab: a covered ramp loses its nav.
	b.append_array(Blueprint.ramp(Vector3(20, 0, -10), Vector3(0, 0, -1), 4.2, 3.0, 0.0, NEST_Y))

	# --- service deck: a low roofed run across the south centre ------------------
	b.append(Blueprint.slab(0, -15, 28, 6, DECK_H, "panel", 0.2))
	b.append(Blueprint.block(0, -18.2, 28.4, 0.4, 0.0, DECK_H, "wall"))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.block(13.8 * side, -15, 0.4, 6, 0.0, DECK_H, "wall"))

	# --- roof garden: the north-west platform at 4.8 ----------------------------
	b.append(Blueprint.slab(-21.5, 20, 15, 12, GARDEN_Y, "catwalk", 0.14))
	b.append(Blueprint.rail(-21.5, 26.1, 15, 0.2, GARDEN_Y))
	b.append(Blueprint.rail(-29.1, 20, 0.2, 12, GARDEN_Y))
	b.append(Blueprint.rail(-14.1, 20, 0.2, 12, GARDEN_Y))
	# The garden ramp runs in the lane west of both high walks.
	b.append_array(Blueprint.ramp(Vector3(-27, 0, 2), Vector3(0, 0, 1), 12.0, 3.0, 0.0, GARDEN_Y))

	# --- plaza planters are authored cover; the rest is the shell ----------------
	b.append(Blueprint.trim(0, 0, 56, 0.25))
	b.append(Blueprint.trim(0, -14, 28, 0.2, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
