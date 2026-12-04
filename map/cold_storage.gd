class_name ColdStorage
extends Arena
## "Cold Storage" — 64x56 m freezer block. Vanguard's map: a blast freezer room, a rack aisle
## with a firing lane down it, offices over the west side, a forklift loop in the middle and a
## low cold corridor that only a Warden's sustain makes worth holding.

const HX := 32.0
const HZ := 28.0
const OFFICE_Y := 2.4
const CORRIDOR_H := 2.7
const AISLE_IN := 14.0
const AISLE_OUT := 24.0


static func cover_data() -> Array:
	return [
		# Rack aisle: pallets in the gaps of the racking.
		Blueprint.panel(19, -8, 6, 1), Blueprint.panel(19, 6, 6, 1),
		Blueprint.crate(17, 18, 2), Blueprint.crate(22, -18, 2),
		# Blast freezer: two crates inside, clear of both doors.
		Blueprint.crate(-20, 9, 2), Blueprint.crate(-18, 15, 2),
		# Forklift bay loop.
		Blueprint.block(0, 4, 4, 4, 0.0, 2.0, "crate"),
		Blueprint.block(-6, 10, 4, 4, 0.0, 3.0, "crate"),
		Blueprint.block(7, 11, 4, 4, 0.0, 2.0, "crate"),
		# Cold corridor.
		Blueprint.panel(4, -13.5, 5, 1), Blueprint.panel(10, -9.0, 5, 1),
		# Offices underside.
		Blueprint.panel(-20, -4, 8, 1), Blueprint.crate(-28, -8, 2),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "cold_storage",
		"name": "Cold Storage",
		"half": Vector2(HX, HZ),
		"theme": "cold",
		"sun_energy": 0.7,
		"ambient": 0.5,
		"fog": 0.02,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(19, 0, -12),
			Vector3(19, 0, 12),
			Vector3(-19, 0, 12),
			Vector3(-20, OFFICE_Y, -13),
			Vector3(6, 0, -11),
			Vector3(12, 0, 6),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Long Aisle", "anchor": Vector3(19, 0, -12), "favors": ["sentinel", "warden"], "tag": "LN"},
			{"name": "Blast Freezer", "anchor": Vector3(-19, 0, 12), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Dock Offices", "anchor": Vector3(-20, OFFICE_Y, -13), "favors": ["support", "sentinel"], "tag": "RS"},
			{"name": "Forklift Bay", "anchor": Vector3(12, 0, 6), "favors": ["ranger", "vanguard"], "tag": "LP"},
			{"name": "Cold Corridor", "anchor": Vector3(6, 0, -11), "favors": ["warden", "ranger"], "tag": "TR"},
		],
		"lanes": [
			Vector3(19.0, 0.0, -10.0),
			Vector3(0.0, 0.0, 4.0),
			Vector3(-20.0, 0.0, 12.0),
		],
		"accents": [
			{"pos": Vector3(19, 4.4, -8), "color": Color(0.55, 0.95, 1.0), "energy": 3.0, "range": 16.0},
			{"pos": Vector3(19, 4.4, 10), "color": Color(0.55, 0.95, 1.0), "energy": 3.0, "range": 16.0},
			{"pos": Vector3(-19, 2.6, 12), "color": Color(0.7, 0.9, 1.0), "energy": 2.6, "range": 12.0},
			{"pos": Vector3(4, 2.2, -21), "color": Color(0.45, 0.8, 1.0), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(-20, 4.2, -13), "color": Color(0.65, 0.95, 1.0), "energy": 2.4, "range": 12.0},
			{"pos": Vector3(0, 3.0, 22), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -22), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	b.append(Blueprint.slab(0, 0, HX * 2.0, HZ * 2.0))
	b.append_array(Blueprint.perimeter(half))

	# --- rack aisle: two 4 m walls with pallet gaps, the map's long read ---------
	for wall_x in [AISLE_IN, AISLE_OUT]:
		for span in [[-24.0, -16.0], [-12.0, -4.0], [0.0, 8.0], [12.0, 22.0]]:
			var lo: float = span[0]
			var hi: float = span[1]
			b.append(Blueprint.block(wall_x, (lo + hi) * 0.5, 0.8, hi - lo, 0.0, 4.0, "panel"))

	# --- blast freezer: a sealed box with a door on the south and east faces ------
	b.append(Blueprint.block(-19, 6.2, 12.8, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-13.0, 12.0, 0.4, 5.6, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-13.0, 17.4, 0.4, 1.6, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-25.4, 12.0, 0.4, 12.0, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-19, 18.2, 12.8, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-23.0, 18.2, 3.8, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(-15.5, 18.2, 3.0, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.slab(-19, 12, 13.2, 12.4, 3.6, "panel", 0.2))

	# --- dock offices: a raised floor along the west, one ramp on the east -------
	b.append(Blueprint.slab(-20, -13, 12, 10, OFFICE_Y, "catwalk", 0.12))
	b.append(Blueprint.rail(-14.1, -13, 0.2, 10, OFFICE_Y))
	b.append(Blueprint.rail(-20, -8.1, 12, 0.2, OFFICE_Y))
	b.append(Blueprint.rail(-20, -17.9, 12, 0.2, OFFICE_Y))
	b.append_array(Blueprint.ramp(Vector3(-8.6, 0, -13), Vector3(-1, 0, 0), 5.4, 3.0, 0.0, OFFICE_Y))
	b.append(Blueprint.block(-14.4, -13, 0.8, 0.8, 0.0, OFFICE_Y, "panel"))

	# --- forklift bay: a central mass with a loop around it ----------------------
	b.append(Blueprint.block(0, 4, 16, 10, 0.0, 1.2, "panel"))
	b.append(Blueprint.block(-4, 4, 3, 3, 0.0, 2.6, "crate"))

	# --- cold corridor: a low roofed run between the bay front and the aisle ----
	# It sits clear of both spawn doors: a roofed run that clips a bay front would let the
	# baker drop one team's only exit.
	b.append(Blueprint.block(6.5, -14.2, 13.5, 0.5, 0.0, CORRIDOR_H, "wall"))
	b.append(Blueprint.block(6.5, -7.8, 13.5, 0.5, 0.0, CORRIDOR_H, "wall"))
	b.append(Blueprint.slab(6.5, -11.0, 13.0, 6.0, CORRIDOR_H, "panel", 0.12))

	# --- wayfinding --------------------------------------------------------------
	b.append(Blueprint.trim(0, 0, 60, 0.25))
	b.append(Blueprint.trim(19, 0, 0.2, 44, 0.02, "guide"))
	b.append(Blueprint.trim(-19, 12, 12, 0.2, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
