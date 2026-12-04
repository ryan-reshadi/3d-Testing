class_name SignalTrench
extends Arena
## "Signal Trench" — 68x68 m. A fifty-metre trench splits the map, a ridge line at 2.4 m fires
## down it, and a bunker, a mast field and a culvert give the halves three ways to trade ground.
## Vanguard fights the trench floor, Support holds the bunker.

const HX := 34.0
const HZ := 34.0
const TRENCH_Y := -2.6
const RIDGE_Y := 2.4
const BUNKER_H := 3.2
const CULVERT_H := 2.7


static func cover_data() -> Array:
	return [
		# Trench floor.
		Blueprint.panel(0, 15, 1, 4, TRENCH_Y), Blueprint.panel(0, -15, 1, 4, TRENCH_Y),
		# Ridge line.
		Blueprint.panel(-30, 8, 1, 8, RIDGE_Y), Blueprint.panel(-30, -10, 1, 6, RIDGE_Y),
		# Bunker front.
		Blueprint.panel(16, 2, 8, 1), Blueprint.crate(26, 14, 2),
		# Antenna field masts.
		Blueprint.block(-16, -18, 0.6, 0.6, 0.0, 6.0, "panel"),
		Blueprint.block(-10, -24, 0.6, 0.6, 0.0, 6.0, "panel"),
		Blueprint.block(-20, -26, 0.6, 0.6, 0.0, 6.0, "panel"),
		Blueprint.crate(-12, -14, 2), Blueprint.panel(-22, -12, 8, 1),
		# Culvert mouth.
		Blueprint.panel(-25, 10, 5, 1), Blueprint.crate(-24, -6, 2),
		# Open ground.
		Blueprint.panel(12, -20, 8, 1), Blueprint.crate(26, -8, 2),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "signal_trench",
		"name": "Signal Trench",
		"half": Vector2(HX, HZ),
		"theme": "trench",
		"sun_energy": 1.0,
		"ambient": 0.55,
		"fog": 0.016,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(0, TRENCH_Y, 6),
			Vector3(-30, RIDGE_Y, 14),
			Vector3(20, 0, 10),
			Vector3(-13, 0, -20),
			Vector3(-25, 0, 0),
			Vector3(0, TRENCH_Y, -8),
			Vector3(14, 0, 20),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Trench Run", "anchor": Vector3(0, TRENCH_Y, 2), "favors": ["vanguard", "ranger"], "tag": "TR"},
			{"name": "Ridge Line", "anchor": Vector3(-30, RIDGE_Y, 0), "favors": ["sentinel", "support"], "tag": "RS"},
			{"name": "Bunker", "anchor": Vector3(20, 0, 10), "favors": ["support", "warden"], "tag": "PK"},
			{"name": "Antenna Field", "anchor": Vector3(-13, 0, -20), "favors": ["warden", "vanguard"], "tag": "CQ"},
			{"name": "Culvert", "anchor": Vector3(-25, 0, 0), "favors": ["ranger", "warden"], "tag": "TR"},
		],
		"lanes": [
			Vector3(0.0, TRENCH_Y, 6.0),
			Vector3(-30.0, RIDGE_Y, 0.0),
			Vector3(20.0, 0.0, 10.0),
		],
		"accents": [
			{"pos": Vector3(0, 1.2, 6), "color": Color(1.0, 0.72, 0.4), "energy": 2.4, "range": 13.0},
			{"pos": Vector3(-30, 4.0, 0), "color": Color(1.0, 0.85, 0.6), "energy": 2.6, "range": 15.0},
			{"pos": Vector3(20, 2.6, 10), "color": Color(0.6, 0.95, 1.0), "energy": 2.4, "range": 12.0},
			{"pos": Vector3(-13, 3.0, -20), "color": Color(1.0, 0.62, 0.4), "energy": 2.2, "range": 13.0},
			{"pos": Vector3(-25, 2.2, 0), "color": Color(0.55, 0.85, 1.0), "energy": 2.0, "range": 11.0},
			{"pos": Vector3(0, 3.0, 30), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -30), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Two half floors, each notched where its trench ramp comes up, plus the strip beyond
	# each trench end. The notch matters: a shallow ramp that runs under a one-metre slab
	# has no head room and the bake throws it away.
	b.append(Blueprint.slab(-19, 12.5, 34, 43))
	b.append(Blueprint.slab(-19, -24.5, 34, 19))
	b.append(Blueprint.slab(-22.5, -12, 27, 6))
	b.append(Blueprint.slab(19, -12.5, 34, 43))
	b.append(Blueprint.slab(19, 24.5, 34, 19))
	b.append(Blueprint.slab(22.5, 12, 27, 6))
	b.append(Blueprint.slab(0, -26, 4, 16))
	b.append(Blueprint.slab(0, 26, 4, 16))
	b.append_array(Blueprint.perimeter(half))

	# --- the trench: 4 m wide, 2.6 m deep, 36 m long -----------------------------
	b.append(Blueprint.slab(0, 0, 4, 36, TRENCH_Y))
	# Walls with one 4 m mouth on each side, so both halves can drop in.
	# Each wall is three runs: the mouths are where the two side ramps climb out.
	for side in [-1.0, 1.0]:
		b.append(Blueprint.block(2.25 * side, -16.5, 0.5, 3.0, TRENCH_Y, 2.6, "wall"))
		b.append(Blueprint.block(2.25 * side, 0.0, 0.5, 18.0, TRENCH_Y, 2.6, "wall"))
		b.append(Blueprint.block(2.25 * side, 16.5, 0.5, 3.0, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(0, -18.25, 4.5, 0.5, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(0, 18.25, 4.5, 0.5, TRENCH_Y, 2.6, "wall"))
	b.append_array(Blueprint.ramp(Vector3(0, 0, 12), Vector3(1, 0, 0), 9.0, 4.0, TRENCH_Y, 0.05))
	b.append_array(Blueprint.ramp(Vector3(0, 0, -12), Vector3(-1, 0, 0), 9.0, 4.0, TRENCH_Y, 0.05))

	# --- ridge line: a 2.4 m firing platform down the west side -----------------
	b.append(Blueprint.block(-30, 0, 4, 40, 0.0, RIDGE_Y, "panel"))
	b.append(Blueprint.slab(-30, 0, 4, 40, RIDGE_Y, "catwalk", 0.12))
	# Only the far rail: the near end is the ramp landing.
	b.append(Blueprint.rail(-30, 19.9, 4, 0.2, RIDGE_Y))
	b.append_array(Blueprint.ramp(Vector3(-30, 0, -26), Vector3(0, 0, 1), 6.0, 3.0, 0.0, RIDGE_Y))

	# --- bunker: a 12x10 room, a door on the west face and one on the east ------
	b.append(Blueprint.block(20, 4.2, 12.4, 0.4, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(16.2, 15.8, 4.8, 0.4, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(23.8, 15.8, 4.8, 0.4, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(13.8, 8.4, 0.4, 8.4, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(13.8, 14.4, 0.4, 2.8, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(26.2, 14.0, 0.4, 3.6, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.block(26.2, 6.6, 0.4, 4.8, 0.0, BUNKER_H, "wall"))
	b.append(Blueprint.slab(20, 10, 12.8, 12.0, BUNKER_H, "panel", 0.2))

	# --- culvert: a roofed passage linking the ridge's north and south ----------
	b.append(Blueprint.slab(-25, 0, 6, 14, CULVERT_H, "panel", 0.2))
	b.append(Blueprint.block(-28.2, 0, 0.4, 14, 0.0, CULVERT_H, "wall"))
	b.append(Blueprint.block(-21.8, 0, 0.4, 14, 0.0, CULVERT_H, "wall"))

	b.append(Blueprint.trim(-19, 0, 0.3, 44, 0.02, "guide"))
	b.append(Blueprint.trim(19, 0, 0.3, 44, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
