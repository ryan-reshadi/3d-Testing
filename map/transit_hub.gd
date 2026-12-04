class_name TransitHub
extends Arena
## "Transit Hub" — 72x48 m station. Ranger rotations round the platform columns, Support on
## the mezzanine, and a 60 m sunken track bed that throws the long sightline under everything.
## The track is the map's soft-lock risk, so it has a ramp at each end and a roofed middle.

const HX := 36.0
const HZ := 24.0
const TRACK_Y := -2.4
const MEZZ_Y := 2.4
const COVER_H := 2.6
const ROOM_H := 3.6


static func cover_data() -> Array:
	return [
		# Platform columns, doubled as cover.
		Blueprint.block(-18, 8, 1.0, 1.0, 0.0, 4.0, "panel"),
		Blueprint.block(-6, 14, 1.0, 1.0, 0.0, 4.0, "panel"),
		Blueprint.block(6, 6, 1.0, 1.0, 0.0, 4.0, "panel"),
		Blueprint.block(18, 12, 1.0, 1.0, 0.0, 4.0, "panel"),
		Blueprint.panel(-26, 18, 8, 1), Blueprint.panel(26, 18, 8, 1),
		# Track bed: low cover by each ramp mouth.
		Blueprint.panel(-20, -2.5, 6, 1, TRACK_Y), Blueprint.panel(20, 2.5, 6, 1, TRACK_Y),
		Blueprint.panel(0, -3.0, 8, 1, TRACK_Y),
		# Concourse.
		Blueprint.crate(-28, -14, 2), Blueprint.panel(-24, -6, 8, 1),
		# South open ground.
		Blueprint.panel(16, -14, 1, 6), Blueprint.crate(12, -18, 2),
		# Mezzanine.
		Blueprint.panel(-5, 10, 6, 1, MEZZ_Y), Blueprint.crate(-10, 10, 2, MEZZ_Y),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "transit_hub",
		"name": "Transit Hub",
		"half": Vector2(HX, HZ),
		"theme": "transit",
		"sun_energy": 0.95,
		"ambient": 0.5,
		"fog": 0.014,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(-20, 0, 12),
			Vector3(0, TRACK_Y, 0),
			Vector3(-26, 0, -10),
			Vector3(0, MEZZ_Y, 10),
			Vector3(26, 0, 10),
			Vector3(14, 0, -13),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Platform", "anchor": Vector3(-20, 0, 12), "favors": ["sentinel", "support"], "tag": "LN"},
			{"name": "Track Bed", "anchor": Vector3(0, TRACK_Y, 0), "favors": ["ranger", "vanguard"], "tag": "TR"},
			{"name": "Concourse", "anchor": Vector3(-26, 0, -10), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Mezzanine", "anchor": Vector3(0, MEZZ_Y, 10), "favors": ["support", "sentinel"], "tag": "RS"},
			{"name": "Service Link", "anchor": Vector3(26, 0, 10), "favors": ["warden", "ranger"], "tag": "TR"},
		],
		"lanes": [
			Vector3(-26.0, 0.0, 12.0),
			Vector3(0.0, TRACK_Y, 0.0),
			Vector3(26.0, 0.0, 10.0),
		],
		"accents": [
			{"pos": Vector3(-20, 4.6, 12), "color": Color(1.0, 0.78, 0.42), "energy": 2.6, "range": 16.0},
			{"pos": Vector3(0, 1.0, 0), "color": Color(1.0, 0.86, 0.55), "energy": 2.4, "range": 14.0},
			{"pos": Vector3(-26, 3.2, -10), "color": Color(0.7, 0.88, 1.0), "energy": 2.6, "range": 12.0},
			{"pos": Vector3(0, 4.4, 10), "color": Color(0.62, 0.92, 1.0), "energy": 2.4, "range": 12.0},
			{"pos": Vector3(26, 2.0, 10), "color": Color(1.0, 0.66, 0.4), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(0, 3.2, 22), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.2, -22), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Platform floors either side of the track cut, with a solid end wall beyond each ramp.
	b.append(Blueprint.slab(0, 14, HX * 2.0, 20))
	b.append(Blueprint.slab(0, -14, HX * 2.0, 20))
	b.append(Blueprint.slab(-33, 0, 6, HZ * 2.0))
	b.append(Blueprint.slab(33, 0, 6, HZ * 2.0))
	b.append_array(Blueprint.perimeter(half))

	# --- track bed: a 60 m sunken cut with a ramp at each end --------------------
	b.append(Blueprint.slab(0, 0, 60, 8, TRACK_Y))
	b.append(Blueprint.block(0, 4.25, 60.5, 0.5, TRACK_Y, 2.4, "wall"))
	b.append(Blueprint.block(0, -4.25, 60.5, 0.5, TRACK_Y, 2.4, "wall"))
	b.append_array(Blueprint.ramp(Vector3(-22, 0, 0), Vector3(-1, 0, 0), 8.2, 6.0, TRACK_Y, 0.05))
	b.append_array(Blueprint.ramp(Vector3(22, 0, 0), Vector3(1, 0, 0), 8.2, 6.0, TRACK_Y, 0.05))
	# Roof over the middle of the cut: cover from the platform above, shade below.
	b.append(Blueprint.slab(0, 0, 30, 9, COVER_H, "panel", 0.2))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.block(14.5 * side, 0, 0.8, 0.8, 0.0, COVER_H, "panel"))
	# Rail along the cut edges, broken at the ramps.
	for side in [-1.0, 1.0]:
		for run in [[-26.0, 8.0], [0.0, 20.0]]:
			b.append(Blueprint.rail(run[0], 4.4 * side, run[1], 0.2, 0.0))

	# --- concourse: a glass-fronted room on the west of the south platform -------
	# North wall with a 3 m door, west wall solid, east wall with a 3 m door.
	b.append(Blueprint.block(-29.95, -6.2, 4.9, 0.4, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.block(-22.05, -6.2, 4.9, 0.4, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.block(-32.4, -10, 0.4, 7.6, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.block(-19.6, -12.2, 0.4, 3.2, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.block(-19.6, -6.9, 0.4, 1.4, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.block(-26, -13.8, 12.8, 0.4, 0.0, ROOM_H, "wall"))
	b.append(Blueprint.slab(-26, -10, 13.2, 8.4, ROOM_H, "panel", 0.2))

	# --- mezzanine: a raised platform on the north side, one ramp on its east -----
	b.append(Blueprint.slab(0, 10, 24, 4, MEZZ_Y, "catwalk", 0.12))
	b.append(Blueprint.rail(0, 8.1, 24, 0.2, MEZZ_Y))
	b.append(Blueprint.rail(0, 11.9, 24, 0.2, MEZZ_Y))
	b.append(Blueprint.rail(-11.9, 10, 0.2, 4, MEZZ_Y))
	b.append_array(Blueprint.ramp(Vector3(17.0, 0, 10), Vector3(-1, 0, 0), 5.0, 3.0, 0.0, MEZZ_Y))
	b.append(Blueprint.block(12.4, 10, 0.8, 0.8, 0.0, MEZZ_Y, "panel"))

	# --- service link: a low roofed run down the east platform -------------------
	b.append(Blueprint.slab(26, 10, 12, 8, COVER_H, "panel", 0.2))
	b.append(Blueprint.block(20.4, 10, 0.4, 8, 0.0, COVER_H, "wall"))
	b.append(Blueprint.block(31.6, 10, 0.4, 8, 0.0, COVER_H, "wall"))

	b.append(Blueprint.trim(0, 12.0, 68, 0.25))
	b.append(Blueprint.trim(0, 6.4, 60, 0.2, 0.02, "guide"))
	b.append(Blueprint.trim(0, -6.4, 60, 0.2, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
