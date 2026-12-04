class_name Icebreaker
extends Arena
## "Icebreaker" — 72x60 m of ship deck. A spine lane down the middle past the funnel, an engine
## room you can clear and then hold the roof of, a cargo hold four metres down, a winch pocket
## on the stern and the bridge up at 4.8. Vanguard's map, with Ranger rotations below decks.

const HX := 36.0
const HZ := 30.0
const ROOF_Y := 2.4
const HOLD_Y := -4.0
const BRIDGE_Y := 4.8
const ENGINE_H := 3.4


static func cover_data() -> Array:
	return [
		# Spine lane: containers and bollards every 12 m.
		Blueprint.block(-18, 0, 4, 4, 0.0, 2.0, "crate"),
		Blueprint.block(-6, 0, 4, 4, 0.0, 3.0, "crate"),
		Blueprint.block(6, 0, 4, 4, 0.0, 2.0, "crate"),
		Blueprint.panel(0, -10, 10, 1), Blueprint.panel(0, 10, 10, 1),
		# Engine room interior.
		Blueprint.crate(14, 12, 2), Blueprint.panel(21, 16, 6, 1),
		# Cargo hold.
		Blueprint.panel(-18, -10, 8, 1, HOLD_Y), Blueprint.crate(-22, -18, 2, HOLD_Y),
		# Stern winch pocket.
		Blueprint.block(-28, 8, 3, 3, 0.0, 2.4, "crate"),
		Blueprint.panel(-24, 12, 8, 1),
		# Bridge deck.
		Blueprint.panel(30, 14, 6, 1, BRIDGE_Y),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "icebreaker",
		"name": "Icebreaker",
		"half": Vector2(HX, HZ),
		"theme": "ice",
		"sun_energy": 0.9,
		"ambient": 0.5,
		"fog": 0.018,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(0, 0, 0),
			Vector3(14, 0, 10),
			Vector3(-18, HOLD_Y, -14),
			Vector3(-28, 0, 10),
			Vector3(30, BRIDGE_Y, 10),
			Vector3(8, 0, -22),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Bow Lane", "anchor": Vector3(0, 0, 0), "favors": ["sentinel", "vanguard"], "tag": "LN"},
			{"name": "Engine Room", "anchor": Vector3(18, 0, 14), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Cargo Hold", "anchor": Vector3(-21, HOLD_Y, -14), "favors": ["ranger", "warden"], "tag": "TR"},
			{"name": "Stern Winch", "anchor": Vector3(-28, 0, 10), "favors": ["warden", "support"], "tag": "PK"},
			{"name": "Bridge Deck", "anchor": Vector3(30, BRIDGE_Y, 12), "favors": ["support", "sentinel"], "tag": "RS"},
		],
		"lanes": [
			Vector3(0.0, 0.0, 0.0),
			Vector3(18.0, 0.0, 14.0),
			Vector3(-28.0, 0.0, 10.0),
		],
		"accents": [
			{"pos": Vector3(0, 3.0, 0), "color": Color(0.7, 0.9, 1.0), "energy": 2.4, "range": 15.0},
			{"pos": Vector3(18, 4.0, 14), "color": Color(1.0, 0.75, 0.4), "energy": 2.6, "range": 14.0},
			{"pos": Vector3(-18, -2.2, -14), "color": Color(0.6, 0.85, 1.0), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(-28, 2.6, 10), "color": Color(1.0, 0.7, 0.35), "energy": 2.2, "range": 11.0},
			{"pos": Vector3(30, 6.4, 12), "color": Color(0.55, 0.9, 1.0), "energy": 2.6, "range": 14.0},
			{"pos": Vector3(0, 3.0, 26), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 3.0, -26), "color": Color(0.45, 0.75, 1.0), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)
	# Deck strips leave the cargo hold open.
	b.append(Blueprint.slab(0, 11, HX * 2.0, 38))
	b.append(Blueprint.slab(0, -25, HX * 2.0, 10))
	b.append(Blueprint.slab(-30, -14, 12, 12))
	b.append(Blueprint.slab(12, -14, 48, 12))
	b.append_array(Blueprint.perimeter(half))

	# --- cargo hold: four metres down, two long ramps ---------------------------
	b.append(Blueprint.slab(-18, -14, 12, 12, HOLD_Y))
	b.append(Blueprint.block(-24.25, -14, 0.5, 12.5, HOLD_Y, 4.0, "wall"))
	b.append(Blueprint.block(-11.75, -20.5, 0.5, 5.0, HOLD_Y, 4.0, "wall"))
	b.append(Blueprint.block(-11.75, -9.5, 0.5, 3.0, HOLD_Y, 4.0, "wall"))
	b.append(Blueprint.block(-21.0, -7.75, 6.5, 0.5, HOLD_Y, 4.0, "wall"))
	b.append(Blueprint.block(-15.0, -7.75, 3.0, 0.5, HOLD_Y, 4.0, "wall"))
	b.append(Blueprint.block(-18, -20.25, 12.5, 0.5, HOLD_Y, 4.0, "wall"))
	b.append_array(Blueprint.ramp(Vector3(-18, 0, -19.4), Vector3(0, 0, 1), 11.2, 3.0, HOLD_Y, 0.05))
	b.append_array(Blueprint.ramp(Vector3(-15.0, 0, -17), Vector3(1, 0, 0), 11.2, 3.0, HOLD_Y, 0.05))

	# --- engine room: a sealed box with a walkable roof at 2.4 ------------------
	b.append(Blueprint.block(17, 6.2, 14.8, 0.4, 0.0, ROOF_Y, "wall"))
	b.append(Blueprint.block(17, 19.8, 14.8, 0.4, 0.0, ROOF_Y, "wall"))
	# West face in two runs, leaving a 3 m door on the spine side.
	b.append(Blueprint.block(9.8, 9.5, 0.4, 6.6, 0.0, ROOF_Y, "wall"))
	b.append(Blueprint.block(9.8, 17.0, 0.4, 5.6, 0.0, ROOF_Y, "wall"))
	b.append(Blueprint.block(24.2, 13, 0.4, 13.6, 0.0, ROOF_Y, "wall"))
	b.append(Blueprint.slab(17, 13, 15.2, 14.2, ROOF_Y, "catwalk", 0.12))
	for side in [-1.0, 1.0]:
		b.append(Blueprint.rail(17, 19.5 * side, 15.2, 0.2, ROOF_Y))
	b.append_array(Blueprint.ramp(Vector3(12.0, 0, 0), Vector3(0, 0, 1), 6.4, 3.0, 0.0, ROOF_Y))
	# Funnel landmark.
	b.append(Blueprint.block(17, 13, 4, 4, ROOF_Y, 5.0, "panel"))
	b.append(Blueprint.box(17, ROOF_Y + 2.6, 13, 4.6, 0.4, 4.6, "trim", false))

	# --- bridge deck: an 8 m platform at 4.8 on the east, one long ramp ---------
	b.append(Blueprint.block(30, 12, 8, 8, 0.0, BRIDGE_Y, "panel"))
	b.append(Blueprint.slab(30, 12, 8, 8, BRIDGE_Y, "catwalk", 0.12))
	b.append(Blueprint.rail(30, 15.9, 8, 0.2, BRIDGE_Y))
	b.append(Blueprint.rail(33.9, 12, 0.2, 8, BRIDGE_Y))
	b.append(Blueprint.rail(26.1, 12, 0.2, 8, BRIDGE_Y))
	b.append_array(Blueprint.ramp(Vector3(30, 0, -4), Vector3(0, 0, 1), 12.4, 3.0, 0.0, BRIDGE_Y))

	# --- bow: stepped blocks so the hull reads pointed, plus the spine trim -----
	b.append(Blueprint.block(-33, 0, 6, 44, 0.0, 6.0, "panel"))
	b.append(Blueprint.block(-36, 0, 4, 30, 0.0, 4.0, "panel"))
	b.append(Blueprint.trim(0, 0, 60, 0.3))
	b.append(Blueprint.trim(0, -14, 40, 0.2, 0.02, "guide"))

	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])
	b.append_array(cover_data())
	return b
