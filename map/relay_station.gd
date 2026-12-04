class_name RelayStation
extends Arena
## "Relay Station" — 56x56 m, three levels around a solid comms tower. The map's identity is
## vertical: the ground is a lane-and-well floor, +2.4 is a deck ring around the tower,
## +4.8 is a catwalk loop hanging off the deck, +7.2 is the tower roof, and -4 is a comms
## basement sunk into the west side. Sentinel holds the dish lane, Ranger rotates the loop,
## Support owns the roof, Vanguard takes the deck, Warden sustains from the well.

const HX := 28.0
const HZ := 28.0
const DECK_Y := 2.4
const CATWALK_Y := 4.8
const ROOF_Y := 7.2
const UNDER_Y := -4.0
const CORE_HALF := 5.0
const DECK_HALF := 13.0
const CATWALK_OUT := 15.5


static func cover_data() -> Array:
	return [
		# Ground cover in the east service lane: a low panel every 12 m breaks the sightline.
		Blueprint.panel(21, -20, 4, 1), Blueprint.panel(21, -8, 4, 1),
		Blueprint.panel(21, 8, 4, 1), Blueprint.panel(21, 20, 4, 1),
		# Around the tower's ground floor.
		Blueprint.panel(-9, 8, 4, 1), Blueprint.panel(9, 8, 4, 1),
		Blueprint.panel(-9, -8, 4, 1), Blueprint.panel(9, -8, 4, 1),
		Blueprint.crate(20, -2, 2), Blueprint.crate(-20, -2, 2),
		# Comms basement: an island and a rack, clear of both flights.
		Blueprint.crate(-22, -3, 2), Blueprint.crate(-22, 3, 2),
		Blueprint.panel(-13, 0, 1, 4),
		# Deck ring cover.
		Blueprint.panel(-9, -9, 4, 1), Blueprint.panel(9, -9, 4, 1),
		Blueprint.panel(-9, 9, 4, 1), Blueprint.panel(9, 9, 4, 1),
	]


static func spec_data() -> Dictionary:
	var south := Blueprint.spawn_room(Vector2(HX, HZ), 0, 1.0)
	var north := Blueprint.spawn_room(Vector2(HX, HZ), 1, -1.0)
	return {
		"id": "relay_station",
		"name": "Relay Station",
		"half": Vector2(HX, HZ),
		"theme": "relay",
		"sun_energy": 0.85,
		"ambient": 0.45,
		"fog": 0.016,
		"spawns": {0: south["spawns"], 1: north["spawns"]},
		"bay_samples": {0: south["samples"], 1: north["samples"]},
		"pickups": [
			Vector3(19, 0, -18),
			Vector3(19, 0, 16),
			Vector3(-4, DECK_Y, -11),
			Vector3(14.2, CATWALK_Y, 4),
			Vector3(-17, UNDER_Y, 0),
			Vector3(14.2, CATWALK_Y, -12.5),
		],
		"cover": cover_data(),
		"segments": [
			{"name": "Dish Lane", "anchor": Vector3(19, 0, -18), "favors": ["sentinel", "vanguard"], "tag": "LN"},
			{"name": "Tower Deck", "anchor": Vector3(-4, DECK_Y, -11), "favors": ["vanguard", "warden"], "tag": "CQ"},
			{"name": "Ring Catwalk", "anchor": Vector3(14.2, CATWALK_Y, 4), "favors": ["ranger", "sentinel"], "tag": "LP"},
			{"name": "Comms Basement", "anchor": Vector3(-17, UNDER_Y, 0), "favors": ["ranger", "vanguard"], "tag": "TR"},
			{"name": "Antenna Roost", "anchor": Vector3(14.2, CATWALK_Y, -12.5), "favors": ["support", "sentinel"], "tag": "RS"},
		],
		"lanes": [
			Vector3(19.0, 0.0, 0.0),
			Vector3(-4.0, DECK_Y, -9.0),
			Vector3(-17.0, UNDER_Y, 0.0),
		],
		"accents": [
			{"pos": Vector3(19, 3.6, -12), "color": Color(0.2, 0.85, 1.0), "energy": 3.0, "range": 18.0},
			{"pos": Vector3(19, 3.6, 12), "color": Color(0.2, 0.85, 1.0), "energy": 3.0, "range": 18.0},
			{"pos": Vector3(0, 4.2, 0), "color": Color(0.45, 0.8, 1.0), "energy": 3.4, "range": 22.0},
			{"pos": Vector3(-17, UNDER_Y + 2.6, 0), "color": Color(0.35, 0.75, 1.0), "energy": 2.6, "range": 14.0},
			{"pos": Vector3(0, ROOF_Y + 1.6, 0), "color": Color(0.6, 0.9, 1.0), "energy": 2.2, "range": 12.0},
			{"pos": Vector3(0, 2.8, 24), "color": Color(0.4, 0.72, 1.0), "energy": 1.8, "range": 9.0},
			{"pos": Vector3(0, 2.8, -24), "color": Color(1.0, 0.58, 0.4), "energy": 1.8, "range": 9.0},
		],
	}


func map_spec() -> Dictionary:
	return spec_data()


func _brushes() -> Array:
	var b: Array = []
	var half := Vector2(HX, HZ)

	# --- floor: four strips around the comms well -------------------------------
	# The well is the only opening in the ground: it is the roof over the basement, and its
	# east lip is where the two flights start.
	b.append(Blueprint.slab(-26, 0, 4, HZ * 2.0))
	b.append(Blueprint.slab(9, 0, 38, HZ * 2.0))
	b.append(Blueprint.slab(-17, -18.5, 14, 19))
	b.append(Blueprint.slab(-17, 18.5, 14, 19))
	b.append_array(Blueprint.perimeter(half))

	# --- tower core -------------------------------------------------------------
	b.append(Blueprint.block(0, 0, CORE_HALF * 2.0, CORE_HALF * 2.0, 0.0, ROOF_Y, "panel"))
	# Roof parapet, open on the east side where the flight lands.
	b.append(Blueprint.rail(-CORE_HALF, 0, 0.25, CORE_HALF * 2.0, ROOF_Y))
	b.append(Blueprint.rail(0, CORE_HALF, CORE_HALF * 2.0, 0.25, ROOF_Y))
	# The north parapet is split where the roof flight lands, or it walls the stair off.
	b.append(Blueprint.rail(-3.5, -CORE_HALF, 3.0, 0.25, ROOF_Y))
	b.append(Blueprint.rail(3.5, -CORE_HALF, 3.0, 0.25, ROOF_Y))
	b.append(Blueprint.rail(CORE_HALF, -3.0, 0.25, 4.0, ROOF_Y))

	# --- deck ring at +2.4 ------------------------------------------------------
	# 0.1 m decks: the ground under them has to keep the bake's full agent height, and a thick
	# slab turns the whole floor beneath the ring into a nav dead zone.
	b.append(Blueprint.slab(-9, 0, 8, 10, DECK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(9, 0, 8, 10, DECK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(0, 9, 26, 8, DECK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(0, -10, 26, 10, DECK_Y, "catwalk", 0.1))
	# Columns under the ring: the deck has to read as carried, not floating.
	for x in [-12.2, 12.2]:
		for z in [-12.2, 12.2]:
			b.append(Blueprint.block(x, z, 0.7, 0.7, 0.0, DECK_Y, "panel"))
	# Ground ramps to the deck. Fine treads bake as one slope, so the deck is a walk, not a jump.
	b.append_array(Blueprint.ramp(Vector3(0, 0, 18.0), Vector3(0, 0, -1), 5.2, 4.0, 0.0, DECK_Y))
	b.append_array(Blueprint.ramp(Vector3(0, 0, -20.0), Vector3(0, 0, 1), 5.2, 4.0, 0.0, DECK_Y))
	# The tower itself is a landmark, not a floor: a roof at 7.2 m over a 10 m core needs a
	# 15 m ramp, and every version of it left the roof an island in the nav bake. The recon
	# perch is the catwalk's north-east platform instead (same level, no link to miss).

	# --- catwalk ring at +4.8 ---------------------------------------------------
	b.append(Blueprint.slab(14.25, 0, 2.5, 31, CATWALK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(-14.25, 0, 2.5, 31, CATWALK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(0, -14.25, 26, 2.5, CATWALK_Y, "catwalk", 0.1))
	b.append(Blueprint.slab(0, 14.25, 26, 2.5, CATWALK_Y, "catwalk", 0.1))
	for x in [-14.2, 14.2]:
		for z in [-14.2, 14.2]:
			b.append(Blueprint.block(x, z, 0.6, 0.6, 0.0, CATWALK_Y, "panel"))
	# Outer rails; the south-west run is split so the loop keeps a deliberate drop.
	b.append(Blueprint.rail(CATWALK_OUT, 2.75, 0.2, 25.5, CATWALK_Y))
	b.append(Blueprint.rail(-CATWALK_OUT, 0, 0.2, 31, CATWALK_Y))
	b.append(Blueprint.rail(0, -CATWALK_OUT, 26, 0.2, CATWALK_Y))
	b.append(Blueprint.rail(6.5, CATWALK_OUT, 13, 0.2, CATWALK_Y))
	b.append(Blueprint.rail(-11.5, CATWALK_OUT, 4, 0.2, CATWALK_Y))
	# Antenna roost: the catwalk's north-east platform, widened and railed, one long look
	# down the dish lane and one rail to fight over.
	b.append(Blueprint.slab(14.25, -12.5, 6, 5, CATWALK_Y, "catwalk", 0.1))
	b.append(Blueprint.rail(17.3, -12.5, 0.2, 5, CATWALK_Y))
	b.append(Blueprint.rail(14.25, -15.4, 6, 0.2, CATWALK_Y))
	b.append(Blueprint.block(14.25, -12.5, 0.5, 0.5, 0.0, CATWALK_Y, "panel"))
	# Deck -> catwalk ramp on the east side.
	b.append_array(Blueprint.ramp(Vector3(8.5, 0, 0), Vector3(1, 0, 0), 5.0, 3.0, DECK_Y, CATWALK_Y))

	# --- comms basement ---------------------------------------------------------
	b.append(Blueprint.slab(-17, 0, 18, 20, UNDER_Y))
	b.append(Blueprint.block(-17, -9.75, 18, 0.5, UNDER_Y, 3.0, "wall"))
	b.append(Blueprint.block(-17, 9.75, 18, 0.5, UNDER_Y, 3.0, "wall"))
	b.append(Blueprint.block(-26.25, 0, 0.5, 20, UNDER_Y, 3.0, "wall"))
	b.append(Blueprint.block(-7.75, 0, 0.5, 20, UNDER_Y, 3.0, "wall"))
	# Two ramps down, landing on the basement floor between the cover. Each one runs into the
	# floor edge by half a metre, so the two surfaces overlap instead of butting.
	b.append_array(Blueprint.ramp(Vector3(-16.5, 0, -7), Vector3(1, 0, 0), 7.0, 3.0, UNDER_Y, 0.0))
	b.append_array(Blueprint.ramp(Vector3(-16.5, 0, 7), Vector3(1, 0, 0), 7.0, 3.0, UNDER_Y, 0.0))
	# Ground-level rails around the well, with gaps only at the two flights.
	b.append(Blueprint.rail(-17, 9.1, 14, 0.2, 0.0))
	b.append(Blueprint.rail(-17, -9.1, 14, 0.2, 0.0))
	b.append(Blueprint.rail(-24.1, 0, 0.2, 18, 0.0))
	b.append(Blueprint.rail(-10.1, 0, 0.2, 11, 0.0))

	# --- east service lane wall -------------------------------------------------
	# Two long segments with a 16 m opening onto the centre: the lane is a lane, not a tunnel.
	b.append(Blueprint.block(15, -16, 0.8, 16.0, 0.0, 4.0, "panel"))
	b.append(Blueprint.block(15, 16, 0.8, 16.0, 0.0, 4.0, "panel"))

	# --- wayfinding ------------------------------------------------------------
	b.append(Blueprint.trim(0, 12.0, 52, 0.25))
	b.append(Blueprint.trim(0, -12.0, 52, 0.25))
	b.append(Blueprint.trim(19, 0, 0.2, 40, 0.02, "guide"))

	# --- spawn bays -------------------------------------------------------------
	b.append_array(Blueprint.spawn_room(half, 0, 1.0)["brushes"])
	b.append_array(Blueprint.spawn_room(half, 1, -1.0)["brushes"])

	b.append_array(cover_data())
	return b
