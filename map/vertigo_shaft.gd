class_name VertigoShaft
extends Arena
## "Vertigo Shaft" — 56x56 m. A sealed core you orbit, two bridges at 2.4 over the ring, a high
## platform at 4.8 that sees both of them, a low gallery and a pump room two metres down.
## Ranger rotations and Warden sustain win the ring; Support owns the high ground.

const HX := 28.0
const HZ := 28.0
const CORE_H := 2.4
const HIGH_Y := 4.8
const PUMP_Y := -2.4
const GALLERY_H := 2.7


static func cover_data() -> Array:
	return [
		# Ring cover, clear of both bridges' undersides.
		Blueprint.panel(16, 8, 8, 1), Blueprint.panel(-16, -8, 8, 1),
		Blueprint.panel(8, -16, 1, 8), Blueprint.panel(-8, 16, 1, 8),
		Blueprint.crate(20, -8, 2), Blueprint.crate(-20, 8, 2),
		# Core roof.
		Blueprint.panel(0, -4, 8, 1, CORE_H), Blueprint.panel(4, 4, 1, 6, CORE_H),
		# Pump room.
		Blueprint.panel(15, -24, 1, 5, PUMP_Y), Blueprint.panel(21, -16, 6, 1, PUMP_Y),
		# High platform.
		Blueprint.panel(10, -9, 6, 1, HIGH_Y),
		# Gallery.
		Blueprint.crate(-16, 6, 2), Blueprint.crate(-11, 12, 2),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "vertigo_shaft",
		"name": "Vertigo Shaft",
		"half": Vector2(HX, HZ),
		"theme": "vertigo",
		"sun_energy": 0.85,
		"ambient": 0.45,
		"fog": 0.016,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(18, 0, 0),
			Vector3(0, CORE_H, 0),
			Vector3(26, 0, 10),
			Vector3(-14, 0, 9),
			Vector3(13, PUMP_Y, -25),
			Vector3(10, HIGH_Y, -6),
			Vector3(-18, 0, -6),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Ground Ring", "anchor": Vector3(18, 0, 0), "favors": ["vanguard", "ranger"], "tag": "CQ"},
			{"name": "Shaft Bridges", "anchor": Vector3(10, CORE_H + 0.05, 0), "favors": ["sentinel", "ranger"], "tag": "BR"},
			{"name": "Level 3 Gallery", "anchor": Vector3(-14, 0, 9), "favors": ["warden", "ranger"], "tag": "LP"},
			{"name": "Pump Room", "anchor": Vector3(14, PUMP_Y, -22), "favors": ["support", "vanguard"], "tag": "PK"},
			{"name": "Rail Drops", "anchor": Vector3(10, HIGH_Y, -6), "favors": ["sentinel", "support"], "tag": "RS"},
		],
		"lanes": [
			Vector3(18.0, 0.0, 0.0),
			Vector3(10.0, CORE_H, 0.0),
			Vector3(-14.0, 0.0, 9.0),
		],
		"accents": [
			{"pos": Vector3(18, 3.2, 0), "color": Color(1.0, 0.7, 0.35), "energy": 2.6, "range": 15.0},
			{"pos": Vector3(0, 5.2, 0), "color": Color(1.0, 0.86, 0.6), "energy": 3.0, "range": 18.0},
			{"pos": Vector3(-14, 2.2, 9), "color": Color(0.6, 0.9, 1.0), "energy": 2.2, "range": 11.0},
			{"pos": Vector3(14, -1.0, -22), "color": Color(1.0, 0.55, 0.3), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(10, 6.4, -6), "color": Color(0.65, 0.85, 1.0), "energy": 2.4, "range": 13.0},
			{"pos": Vector3(0, 3.0, 24), "color": Color(1.0, 0.6, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -24), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Floor strips leave the pump pit open in the south-east corner.
	b.append(Blueprint.slab(0, 20, HX * 2.0, 16))
	b.append(Blueprint.slab(0, 0, HX * 2.0, 24))
	b.append(Blueprint.slab(-8, -20, 40, 16))
	b.append(Blueprint.slab(26, -20, 4, 16))
	b.append_array(Blueprint.perimeter(half))

	# --- pump pit: 2.4 m down, two ramps out, four blind corners ----------------
	b.append(Blueprint.slab(18, -20, 12, 16, PUMP_Y))
	b.append(Blueprint.block(11.75, -20, 0.5, 16.5, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(24.25, -26.5, 0.5, 3.0, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(24.25, -17.0, 0.5, 10.0, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(13.5, -11.75, 3.0, 0.5, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(21.0, -11.75, 6.0, 0.5, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(18, -27.75, 12.5, 1.0, PUMP_Y, 2.8, "wall"))
	b.append_array(Blueprint.ramp(Vector3(16.5, 0, -18.6), Vector3(0, 0, 1), 7.2, 3.0, PUMP_Y, 0.05))
	b.append_array(Blueprint.ramp(Vector3(16.9, 0, -23.5), Vector3(1, 0, 0), 7.6, 3.0, PUMP_Y, 0.05))

	# --- core: a sealed 12 m mass with a walkable roof --------------------------
	b.append(Blueprint.block(0, 0, 12, 12, 0.0, CORE_H, "panel"))
	b.append(Blueprint.slab(0, 0, 12, 12, CORE_H, "catwalk", 0.12))

	# --- bridges at 2.4, each with its own ramp down at the outer end -----------
	# The bridge laps 1.5 m onto the core roof and sits 5 cm proud of it: two coplanar tops
	# leave the bake with degenerate cells at the seam, and the bridge becomes an island.
	b.append(Blueprint.slab(14.25, 0, 19.5, 4, CORE_H + 0.05, "catwalk", 0.12))
	b.append(Blueprint.slab(-14.25, 0, 19.5, 4, CORE_H + 0.05, "catwalk", 0.12))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.rail(15 * side, 2.1, 18, 0.2, CORE_H + 0.05))
		b.append(Blueprint.rail(15 * side, -2.1, 18, 0.2, CORE_H + 0.05))
	b.append_array(Blueprint.ramp(Vector3(30, 0, 0), Vector3(-1, 0, 0), 6.2, 4.0, 0.0, CORE_H + 0.05))
	b.append_array(Blueprint.ramp(Vector3(-30, 0, 0), Vector3(1, 0, 0), 6.2, 4.0, 0.0, CORE_H + 0.05))
	# A ground route to the roof as well, so the core is never reachable only over a bridge.
	b.append_array(Blueprint.ramp(Vector3(0, 0, -14), Vector3(0, 0, 1), 8.0, 3.0, 0.0, CORE_H))

	# --- high platform at 4.8 over the south-east, one long ramp ----------------
	b.append(Blueprint.slab(10, -6, 8, 10, HIGH_Y, "catwalk", 0.14))
	b.append(Blueprint.rail(10, -11.1, 8, 0.2, HIGH_Y))
	b.append(Blueprint.rail(5.9, -6, 0.2, 10, HIGH_Y))
	b.append(Blueprint.rail(10, -0.9, 8, 0.2, HIGH_Y))
	b.append_array(Blueprint.ramp(Vector3(26, 0, -6), Vector3(-1, 0, 0), 12.0, 4.0, 0.0, HIGH_Y))
	b.append(Blueprint.block(14.4, -6, 0.8, 0.8, 0.0, HIGH_Y, "panel"))

	# --- gallery: a roofed low loop in the north-west ---------------------------
	b.append(Blueprint.slab(-14, 9, 12, 10, GALLERY_H, "panel", 0.2))
	for px in [-19.5, -8.5]:
		for pz in [4.5, 13.5]:
			b.append(Blueprint.block(px, pz, 0.6, 0.6, 0.0, GALLERY_H, "panel"))

	b.append(Blueprint.trim(0, 12.0, 52, 0.25))
	b.append(Blueprint.trim(0, -12.0, 52, 0.25, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
