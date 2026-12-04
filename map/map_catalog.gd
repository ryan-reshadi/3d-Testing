class_name MapCatalog
extends RefCounted
## The arena roster. Each entry is the single place a map is described for the UI, the
## factory and the verifier: a shipped entry must have a script that builds, five named
## segments (one per playstyle), and a size/theme that matches its builder.
##
## `segments` is design data, not decoration: `tests/run_tests.gd` proves every segment
## anchor is reachable from both spawns, that every class is favoured somewhere on the map,
## and that a health pack sits near each segment.

const ENTRIES := [
	{
		"id": "foundry",
		"name": "Foundry",
		"size": Vector2(64, 64),
		"lanes": 3,
		"status": "shipped",
		"theme": "",
		"script": "res://map/foundry.gd",
		"brief": "Industrial three-lane arena over a centre deck, catwalk above and underpass below.",
	},
	{
		"id": "relay_station",
		"name": "Relay Station",
		"size": Vector2(56, 56),
		"lanes": 3,
		"status": "shipped",
		"theme": "relay",
		"script": "res://map/relay_station.gd",
		"brief": "Vertical comms tower: dish lane, tower deck, ring catwalk, basement, antenna roost.",
	},
	{
		"id": "dune_vault",
		"name": "Dune Vault",
		"size": Vector2(80, 80),
		"lanes": 3,
		"status": "shipped",
		"theme": "dune",
		"script": "res://map/dune_vault.gd",
		"brief": "Open desert vault, long ridgeline, buried container maze and a trench crossing.",
	},
	{
		"id": "cold_storage",
		"name": "Cold Storage",
		"size": Vector2(64, 56),
		"lanes": 3,
		"status": "shipped",
		"theme": "cold",
		"script": "res://map/cold_storage.gd",
		"brief": "Freezer aisle, blast freezer room, dock offices and a low cold corridor.",
	},
	{
		"id": "transit_hub",
		"name": "Transit Hub",
		"size": Vector2(72, 48),
		"lanes": 3,
		"status": "shipped",
		"theme": "transit",
		"script": "res://map/transit_hub.gd",
		"brief": "Platform and sunken track bed under a mezzanine, joined by a service stair.",
	},
	{
		"id": "vertigo_shaft",
		"name": "Vertigo Shaft",
		"size": Vector2(56, 56),
		"lanes": 3,
		"status": "shipped",
		"theme": "vertigo",
		"script": "res://map/vertigo_shaft.gd",
		"brief": "Open shaft with bridges on two levels, a tight gallery and a pump-room basement.",
	},
	{
		"id": "solar_array",
		"name": "Solar Array",
		"size": Vector2(72, 72),
		"lanes": 3,
		"status": "shipped",
		"theme": "solar",
		"script": "res://map/solar_array.gd",
		"brief": "Panel aisles with long sightlines, a shed, an inverter yard and a cooling trench.",
	},
	{
		"id": "reactor_ring",
		"name": "Reactor Ring",
		"size": Vector2(64, 64),
		"lanes": 3,
		"status": "shipped",
		"theme": "reactor",
		"script": "res://map/reactor_ring.gd",
		"brief": "Sealed core inside an eight-metre ring corridor, gallery above, pump basement below.",
	},
	{
		"id": "skyline_terrace",
		"name": "Skyline Terrace",
		"size": Vector2(60, 60),
		"lanes": 3,
		"status": "shipped",
		"theme": "skyline",
		"script": "res://map/skyline_terrace.gd",
		"brief": "Rooftop high walks over a plaza, a terrace nest and a service deck underneath.",
	},
	{
		"id": "icebreaker",
		"name": "Icebreaker",
		"size": Vector2(72, 60),
		"lanes": 3,
		"status": "shipped",
		"theme": "ice",
		"script": "res://map/icebreaker.gd",
		"brief": "Ship deck: bow lane past the funnel, engine room, below-deck hold and bridge.",
	},
	{
		"id": "signal_trench",
		"name": "Signal Trench",
		"size": Vector2(68, 68),
		"lanes": 3,
		"status": "shipped",
		"theme": "trench",
		"script": "res://map/signal_trench.gd",
		"brief": "Serpentine trench under a ridge line, with a bunker and an antenna field.",
	},
]


static func get_map(id: String) -> Dictionary:
	for entry in ENTRIES:
		if str(entry["id"]) == id:
			return entry
	return {}


static func shipped() -> Array:
	var out: Array = []
	for entry in ENTRIES:
		if str(entry["status"]) == "shipped":
			out.append(entry)
	return out


static func ids() -> Array:
	var out: Array = []
	for entry in shipped():
		out.append(str(entry["id"]))
	return out


static func default_id() -> String:
	return "foundry"


## The world node for a map id, or null when the entry has no buildable script yet.
static func create(id: String) -> Node3D:
	var entry := get_map(id)
	if entry.is_empty():
		return null
	var path := str(entry.get("script", ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	var script: Script = load(path)
	if script == null:
		return null
	var node: Node3D = script.new()
	node.name = str(entry["name"]).replace(" ", "")
	return node
