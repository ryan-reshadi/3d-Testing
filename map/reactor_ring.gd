class_name ReactorRing
extends Arena
## "Reactor Ring" — 64x64 m. A sealed sixteen-metre core you can never see through, an inner
## gallery above the ring corridor, a pump basement under the south-west corner and a control
## booth up at 4.8. Vanguard fights the corners, Warden the ring and the basement.

const HX := 32.0
const HZ := 32.0
const GALLERY_Y := 2.4
const BOOTH_Y := 4.8
const PUMP_Y := -2.4
const CORE_H := 8.0


static func cover_data() -> Array:
	return [
		# Ring corridor: drums and pipe stacks, clear of both ramp mouths.
		Blueprint.panel(16, 0, 1, 8), Blueprint.panel(-16, 0, 1, 8),
		Blueprint.panel(0, 14, 8, 1), Blueprint.panel(0, -14, 8, 1),
		Blueprint.crate(15, 15, 2), Blueprint.crate(-15, -15, 2),
		Blueprint.crate(15, -15, 2),
		# Gallery, kept off its landings.
		Blueprint.panel(8, 9.5, 4, 1, GALLERY_Y), Blueprint.panel(9.5, -8, 1, 4, GALLERY_Y),
		# Pump basement.
		Blueprint.crate(-26, -26, 2, PUMP_Y), Blueprint.panel(-22, -26, 4, 1, PUMP_Y),
		# Booth.
		Blueprint.panel(24, 26, 4, 1, BOOTH_Y),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "reactor_ring",
		"name": "Reactor Ring",
		"half": Vector2(HX, HZ),
		"theme": "reactor",
		"sun_energy": 0.6,
		"ambient": 0.4,
		"fog": 0.02,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(0, 0, 18),
			Vector3(18, 0, -18),
			Vector3(0, GALLERY_Y, 10),
			Vector3(-22, PUMP_Y, -27),
			Vector3(24, BOOTH_Y, 24),
			Vector3(0, 0, -16),
			Vector3(26, 0, 8),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Ring Corridor", "anchor": Vector3(0, 0, 17), "favors": ["vanguard", "warden"], "tag": "LP"},
			{"name": "Core Access", "anchor": Vector3(18, 0, -18), "favors": ["vanguard", "ranger"], "tag": "CQ"},
			{"name": "Cooling Gallery", "anchor": Vector3(0, GALLERY_Y, 9.5), "favors": ["sentinel", "support"], "tag": "RS"},
			{"name": "Pump Basement", "anchor": Vector3(-27, PUMP_Y, -21), "favors": ["warden", "ranger"], "tag": "TR"},
			{"name": "Control Booth", "anchor": Vector3(24, BOOTH_Y, 22), "favors": ["support", "warden"], "tag": "PK"},
		],
		"lanes": [
			Vector3(0.0, 0.0, 17.0),
			Vector3(18.0, 0.0, -18.0),
			Vector3(-24.0, PUMP_Y, -24.0),
		],
		"accents": [
			{"pos": Vector3(0, 9.0, 0), "color": Color(0.5, 1.0, 0.72), "energy": 3.4, "range": 20.0},
			{"pos": Vector3(0, 3.0, 16), "color": Color(0.45, 0.95, 0.7), "energy": 2.2, "range": 13.0},
			{"pos": Vector3(18, 2.8, -18), "color": Color(1.0, 0.72, 0.35), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(0, 4.0, 10), "color": Color(0.6, 1.0, 0.8), "energy": 2.0, "range": 11.0},
			{"pos": Vector3(-24, -1.0, -24), "color": Color(1.0, 0.55, 0.3), "energy": 2.0, "range": 11.0},
			{"pos": Vector3(24, 6.4, 24), "color": Color(0.55, 0.9, 1.0), "energy": 2.4, "range": 13.0},
			{"pos": Vector3(0, 3.0, 28), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -28), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Floor strips leave the pump pit open in the south-west corner.
	b.append(Blueprint.slab(0, 6, HX * 2.0, 52))
	b.append(Blueprint.slab(6, -26, 52, 12))
	b.append(Blueprint.slab(-30, -26, 4, 12))
	b.append(Blueprint.slab(-24, -30, 8, 4))
	b.append_array(Blueprint.perimeter(half))

	# --- pump basement: 2.4 m down, two ramps, blind corners --------------------
	b.append(Blueprint.slab(-24, -24, 8, 8, PUMP_Y))
	b.append(Blueprint.block(-28.25, -24, 0.5, 8.5, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(-19.75, -27.0, 0.5, 2.0, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(-19.75, -21.5, 0.5, 3.0, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(-26.75, -19.75, 2.5, 0.5, PUMP_Y, 2.8, "wall"))
	b.append(Blueprint.block(-20.25, -19.75, 0.5, 0.5, PUMP_Y, 2.8, "wall"))
	b.append_array(Blueprint.ramp(Vector3(-23.0, 0, -25.4), Vector3(0, 0, 1), 7.2, 3.0, PUMP_Y, 0.05))
	b.append_array(Blueprint.ramp(Vector3(-26.9, 0, -24.0), Vector3(1, 0, 0), 7.6, 3.0, PUMP_Y, 0.05))

	# --- the core: a sealed 16 m mass with a lit ring of pipework ---------------
	b.append(Blueprint.block(0, 0, 16, 16, 0.0, CORE_H, "panel"))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.box(8.3 * side, 3.0, 0.0, 0.4, 6.0, 14.0, "trim", false))
		b.append(Blueprint.box(0.0, 3.0, 8.3 * side, 14.0, 6.0, 0.4, "trim", false))

	# --- inner gallery at 2.4: ramps end at its lip, not beneath it -------------
	b.append(Blueprint.slab(0, 9.5, 22, 3, GALLERY_Y, "catwalk", 0.12))
	b.append(Blueprint.slab(0, -9.5, 22, 3, GALLERY_Y, "catwalk", 0.12))
	b.append(Blueprint.slab(9.5, 0, 3, 16, GALLERY_Y, "catwalk", 0.12))
	b.append(Blueprint.slab(-9.5, 0, 3, 16, GALLERY_Y, "catwalk", 0.12))
	b.append(Blueprint.rail(0, 11.1, 22, 0.2, GALLERY_Y))
	b.append(Blueprint.rail(0, -11.1, 22, 0.2, GALLERY_Y))
	b.append(Blueprint.rail(11.1, 0, 0.2, 16, GALLERY_Y))
	b.append(Blueprint.rail(-11.1, 0, 0.2, 16, GALLERY_Y))
	b.append_array(Blueprint.ramp(Vector3(0, 0, 16), Vector3(0, 0, -1), 5.0, 3.0, 0.0, GALLERY_Y))
	b.append_array(Blueprint.ramp(Vector3(-16, 0, 0), Vector3(1, 0, 0), 5.0, 3.0, 0.0, GALLERY_Y))

	# --- control booth: an eight-metre tower in the north-east ------------------
	b.append(Blueprint.block(24, 24, 8, 8, 0.0, BOOTH_Y, "panel"))
	b.append(Blueprint.slab(24, 24, 8, 8, BOOTH_Y, "catwalk", 0.12))
	b.append(Blueprint.rail(24, 27.9, 8, 0.2, BOOTH_Y))
	b.append(Blueprint.rail(27.9, 24, 0.2, 8, BOOTH_Y))
	b.append(Blueprint.rail(20.1, 24, 0.2, 8, BOOTH_Y))
	b.append_array(Blueprint.ramp(Vector3(24, 0, 8), Vector3(0, 0, 1), 12.4, 3.0, 0.0, BOOTH_Y))

	# --- core access: a corner room with a door on each open face ---------------
	b.append(Blueprint.block(18, -22.2, 8.4, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(14.9, -13.8, 2.2, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(21.1, -13.8, 2.2, 0.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(13.8, -21.1, 0.4, 2.2, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(13.8, -14.9, 0.4, 2.2, 0.0, 3.4, "wall"))
	b.append(Blueprint.block(22.2, -18, 0.4, 8.4, 0.0, 3.4, "wall"))
	b.append(Blueprint.slab(18, -18, 8.8, 8.8, 3.4, "panel", 0.2))

	b.append(Blueprint.trim(0, 13.0, 60, 0.25))
	b.append(Blueprint.trim(0, -13.0, 60, 0.25, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
