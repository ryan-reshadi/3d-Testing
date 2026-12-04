class_name SolarArray
extends Arena
## "Solar Array" — 72x72 m of panel field. Sentinel's long aisles, a shed to clear, an inverter
## yard to sustain in, a cooling trench that cuts the field in half and a control deck above it.

const HX := 36.0
const HZ := 36.0
const DECK_Y := 4.8
const TRENCH_Y := -2.4
const SHED_H := 3.4
const ROW_Z := [-24.0, -20.0, -16.0, -12.0, -8.0, -4.0, 4.0, 8.0, 12.0]


static func cover_data() -> Array:
	var out: Array = []
	# Panel rows: 2 m tall, so they are standing cover as well as the map's aisles.
	for z in ROW_Z:
		out.append(Blueprint.block(0, z, 40, 0.25, 0.0, 2.0, "panel"))
	# Shed interior and door approach.
	out.append(Blueprint.crate(-24, 12, 2))
	out.append(Blueprint.panel(-18, 17, 6, 1))
	# Inverter yard.
	out.append(Blueprint.block(24, 6, 3, 3, 0.0, 2.4, "crate"))
	out.append(Blueprint.block(28, 2, 2, 2, 0.0, 1.2, "panel"))
	out.append(Blueprint.panel(21, 10, 1, 6))
	# Trench cover.
	out.append(Blueprint.panel(-10, 26, 6, 1, TRENCH_Y))
	out.append(Blueprint.panel(10, 26, 6, 1, TRENCH_Y))
	# Open field cover, clear of the aisles.
	out.append(Blueprint.crate(18, -26, 2))
	out.append(Blueprint.panel(-14, 20, 6, 1))
	return out


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "solar_array",
		"name": "Solar Array",
		"half": Vector2(HX, HZ),
		"theme": "solar",
		"sun_energy": 1.5,
		"sun_rotation": Vector3(-58, 12, 0),
		"ambient": 0.75,
		"fog": 0.008,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(0, 0, -10),
			Vector3(-22, 0, 14),
			Vector3(26, 0, 10),
			Vector3(0, TRENCH_Y, 26),
			Vector3(-30, DECK_Y, 30),
			Vector3(18, 0, -26),
			Vector3(-14, 0, 17),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Panel Aisles", "anchor": Vector3(0, 0, -10), "favors": ["sentinel", "vanguard"], "tag": "LN"},
			{"name": "Maintenance Shed", "anchor": Vector3(-22, 0, 14), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Inverter Yard", "anchor": Vector3(18, 0, 6), "favors": ["warden", "support"], "tag": "PK"},
			{"name": "Cooling Trench", "anchor": Vector3(0, TRENCH_Y, 26), "favors": ["ranger", "warden"], "tag": "TR"},
			{"name": "Control Deck", "anchor": Vector3(-30, DECK_Y, 30), "favors": ["support", "sentinel"], "tag": "RS"},
		],
		"lanes": [
			Vector3(0.0, 0.0, -10.0),
			Vector3(24.0, 0.0, 6.0),
			Vector3(-22.0, 0.0, 14.0),
		],
		"accents": [
			{"pos": Vector3(0, 3.0, -10), "color": Color(1.0, 0.9, 0.6), "energy": 2.2, "range": 14.0},
			{"pos": Vector3(24, 3.0, 6), "color": Color(1.0, 0.78, 0.4), "energy": 2.6, "range": 13.0},
			{"pos": Vector3(-22, 2.4, 14), "color": Color(0.8, 0.95, 1.0), "energy": 2.2, "range": 11.0},
			{"pos": Vector3(0, 1.4, 26), "color": Color(0.7, 0.9, 1.0), "energy": 2.0, "range": 12.0},
			{"pos": Vector3(-30, 6.2, 30), "color": Color(1.0, 0.85, 0.55), "energy": 2.6, "range": 14.0},
			{"pos": Vector3(0, 3.0, 34), "color": Color(1.0, 0.6, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -34), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Floor around the cooling trench.
	b.append(Blueprint.slab(0, -7, HX * 2.0, 58))
	b.append(Blueprint.slab(-24, 26, 24, 8))
	b.append(Blueprint.slab(24, 26, 24, 8))
	b.append(Blueprint.slab(0, 32, HX * 2.0, 8))
	b.append_array(Blueprint.perimeter(half))

	# --- cooling trench: 4 m wide cut with a ramp at each end -------------------
	b.append(Blueprint.slab(0, 26, 30, 8, TRENCH_Y))
	b.append(Blueprint.block(-15.25, 26, 0.5, 8.4, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(15.25, 26, 0.5, 8.4, TRENCH_Y, 2.6, "wall"))
	# North wall in two runs, leaving the ramp a 6 m mouth.
	b.append(Blueprint.block(-16.5, 22.25, 18.5, 0.5, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(11.75, 22.25, 18.5, 0.5, TRENCH_Y, 2.6, "wall"))
	b.append(Blueprint.block(0, 29.75, 30.5, 0.5, TRENCH_Y, 2.6, "wall"))
	# The ramp has to end at the trench lip, not inside the cut: a ramp that stops short
	# leaves the trench a one-way pit.
	b.append_array(Blueprint.ramp(Vector3(-3.0, 0, 29.4), Vector3(0, 0, -1), 7.4, 5.0, TRENCH_Y, 0.05))

	# --- panel rows are cover_data(); here: frames ---------------------------------
	for z in ROW_Z:
		b.append(Blueprint.block(0, z, 40, 0.12, 2.0, 0.12, "trim"))

	# --- maintenance shed: door on the south, window notch on the east ----------
	# South wall in two runs with a 3 m door between them, then three solid sides.
	b.append(Blueprint.block(-25.95, 10.2, 4.9, 0.4, 0.0, SHED_H, "wall"))
	b.append(Blueprint.block(-18.05, 10.2, 4.9, 0.4, 0.0, SHED_H, "wall"))
	b.append(Blueprint.block(-22, 17.8, 13.0, 0.4, 0.0, SHED_H, "wall"))
	b.append(Blueprint.block(-28.4, 14, 0.4, 8.0, 0.0, SHED_H, "wall"))
	b.append(Blueprint.block(-15.6, 14, 0.4, 8.0, 0.0, SHED_H, "wall"))
	b.append(Blueprint.box(-15.6, 2.0, 14, 0.2, 1.4, 4.0, "trim", false))
	b.append(Blueprint.slab(-22, 14, 13.4, 8.4, SHED_H, "panel", 0.2))

	# --- control deck: a tower in the north-west with one long ramp -------------
	b.append(Blueprint.block(-30, 28, 8, 8, 0.0, DECK_Y, "panel"))
	b.append(Blueprint.slab(-30, 28, 8, 8, DECK_Y, "catwalk", 0.12))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.rail(-30, 31.9 * side, 8, 0.2, DECK_Y))
		b.append(Blueprint.rail(-26.1, 28, 0.2, 8, DECK_Y))
	b.append_array(Blueprint.ramp(Vector3(-30, 0, 14), Vector3(0, 0, 1), 12.4, 3.0, 0.0, DECK_Y))
	b.append(Blueprint.rail(-31.6, 20, 0.2, 12, 1.05))

	# --- inverter yard: transformer fence and cable trays -----------------------
	b.append(Blueprint.block(24, 6, 8, 0.3, 0.0, 2.2, "wall"))
	b.append(Blueprint.block(20.3, 3, 0.3, 6, 0.0, 2.2, "wall"))

	b.append(Blueprint.trim(0, 0, 68, 0.25))
	b.append(Blueprint.trim(0, 20, 60, 0.2, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
