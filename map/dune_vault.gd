class_name DuneVault
extends Arena
## "Dune Vault" — 80x80 m of open desert. The counter to Foundry's tightness: a 60 m ridge lane,
## a buried vault you can fight inside or hold the roof of, a container maze, and a berm trench
## that hides a squad from the ridge. Sentinel owns the long read, Vanguard the vault gate.

const HX := 40.0
const HZ := 40.0
const ROOF_Y := 2.4
const TRENCH_Y := -2.6


static func cover_data() -> Array:
	return [
		# West ridge: berms every 14 m along the long lane.
		Blueprint.panel(-28, -18, 10, 1), Blueprint.panel(-28, -4, 10, 1),
		Blueprint.panel(-28, 10, 10, 1), Blueprint.panel(-28, 22, 10, 1),
		# Vault interior: two low stacks, clear of all three doors.
		Blueprint.panel(-3.5, -3.5, 1, 3), Blueprint.panel(3.5, 3.5, 1, 3),
		# Container maze.
		Blueprint.block(24, 6, 4, 4, 0.0, 3.0, "crate"),
		Blueprint.block(29, 12, 4, 4, 0.0, 3.0, "crate"),
		Blueprint.block(22, 17, 4, 4, 0.0, 2.0, "crate"),
		Blueprint.block(31, 1, 4, 4, 0.0, 3.0, "crate"),
		Blueprint.block(26, -7, 5, 4, 0.0, 2.0, "crate"),
		# Trench cover, low enough to shoot over from the berm.
		Blueprint.panel(-14, 26, 6, 1, TRENCH_Y), Blueprint.panel(14, 26, 6, 1, TRENCH_Y),
		# East open ground.
		Blueprint.panel(16, -20, 1, 6), Blueprint.panel(-16, 18, 6, 1),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "dune_vault",
		"name": "Dune Vault",
		"half": Vector2(HX, HZ),
		"theme": "dune",
		"sun_energy": 1.4,
		"sun_rotation": Vector3(-64, 22, 0),
		"ambient": 0.7,
		"fog": 0.02,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(-28, 0, -16),
			Vector3(-28, 0, 14),
			Vector3(26, 0, 22),
			Vector3(-8, TRENCH_Y, 27),
			Vector3(4, ROOF_Y, 4),
			Vector3(18, 0, -20),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "West Ridge", "anchor": Vector3(-28, 0, -12), "favors": ["sentinel", "vanguard"], "tag": "LN"},
			{"name": "Vault Gate", "anchor": Vector3(0, 0, 0), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Container Maze", "anchor": Vector3(26, 0, 16), "favors": ["warden", "ranger"], "tag": "CQ"},
			{"name": "Berm Trench", "anchor": Vector3(-8, TRENCH_Y, 27), "favors": ["ranger", "vanguard"], "tag": "TR"},
			{"name": "Vault Roof", "anchor": Vector3(4, ROOF_Y, 4), "favors": ["support", "sentinel"], "tag": "RS"},
		],
		"lanes": [
			Vector3(-28.0, 0.0, -10.0),
			Vector3(0.0, ROOF_Y, 0.0),
			Vector3(26.0, 0.0, 8.0),
		],
		"accents": [
			{"pos": Vector3(-28, 3.4, -6), "color": Color(1.0, 0.72, 0.3), "energy": 2.4, "range": 16.0},
			{"pos": Vector3(0, 3.4, 0), "color": Color(1.0, 0.86, 0.62), "energy": 3.4, "range": 22.0},
			{"pos": Vector3(26, 3.4, 8), "color": Color(1.0, 0.6, 0.25), "energy": 2.4, "range": 14.0},
			{"pos": Vector3(0, 2.0, 26), "color": Color(1.0, 0.8, 0.5), "energy": 2.0, "range": 12.0},
			{"pos": Vector3(0, 2.8, 36), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 2.8, -36), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)

	# --- floor around the trench ------------------------------------------------
	b.append(Blueprint.slab(0, -9, HX * 2.0, 62))
	b.append(Blueprint.slab(-30, 26, 20, 8))
	b.append(Blueprint.slab(30, 26, 20, 8))
	b.append(Blueprint.slab(0, 35, HX * 2.0, 10))
	b.append_array(Blueprint.perimeter(half))

	# --- berm trench: a sunken lane with one ramp in and walls on three sides -----
	b.append(Blueprint.slab(0, 26, 40, 8, TRENCH_Y))
	b.append(Blueprint.block(-20.25, 26, 0.5, 8.4, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(20.25, 26, 0.5, 8.4, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(0, 30.25, 40.5, 0.5, TRENCH_Y, 2.6, "wall"))
	b.append_array(Blueprint.ramp(Vector3(0, 0, 28.5), Vector3(0, 0, -1), 6.7, 6.0, TRENCH_Y, 0.05))
	# Berm lips on either side of the ramp so the trench reads from the ridge.
	b.append(Blueprint.block(-13, 22.5, 13, 1.0, 0.0, 1.4, "panel"))
	b.append(Blueprint.block(13, 22.5, 13, 1.0, 0.0, 1.4, "panel"))

	# --- the vault: a sealed room with three doors and a walkable roof -----------
	# Four walls, each split round one 3 m door: north, south, west and east.
	for side in [-1.0, 1.0]:
		for run in [[-4.45, 5.9], [4.45, 5.9]]:
			b.append(Blueprint.block(7.2 * side, run[0], 0.4, run[1], 0.0, ROOF_Y, "wall"))
			b.append(Blueprint.block(run[0], 7.2 * side, run[1], 0.4, 0.0, ROOF_Y, "wall"))
	# The roof: the walkable roost. Its parapet leaves the two ramp landings open.
	b.append(Blueprint.slab(0, 0, 14.8, 14.8, ROOF_Y, "catwalk", 0.12))
	for side in [-1.0, 1.0]:
		for run in [[-4.45, 5.9], [4.45, 5.9]]:
			b.append(Blueprint.rail(0, 7.3 * side, run[1], 0.2, ROOF_Y))
			b.append(Blueprint.rail(run[0], 7.3 * side, run[1], 0.2, ROOF_Y))
			b.append(Blueprint.rail(7.3 * side, run[0], 0.2, run[1], ROOF_Y))
	# Two ramps to the roof, ending flush on the wall tops.
	b.append_array(Blueprint.ramp(Vector3(-11.0, 0, 0), Vector3(1, 0, 0), 4.0, 3.0, 0.0, ROOF_Y))
	b.append_array(Blueprint.ramp(Vector3(11.0, 0, 0), Vector3(-1, 0, 0), 4.0, 3.0, 0.0, ROOF_Y))

	# --- east container maze is authored cover; the ridge lane stays open --------
	b.append(Blueprint.trim(0, 20.0, 76, 0.25))
	b.append(Blueprint.trim(0, -20.0, 76, 0.25))
	b.append(Blueprint.trim(-28, 0, 0.2, 44, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
