class_name MapCatalog
extends RefCounted
## Shipped and planned arenas. Foundry is fully built; the other two are designed
## in docs/maps.md and only need a builder + spawn/lane data to go live.

const ENTRIES := [
	{
		"id": "foundry",
		"name": "Foundry",
		"size": Vector2(64, 64),
		"lanes": 3,
		"status": "shipped",
		"brief": "Industrial three-lane arena over a centre deck, catwalk above and underpass below.",
	},
	{
		"id": "relay_station",
		"name": "Relay Station",
		"size": Vector2(56, 56),
		"lanes": 2,
		"status": "planned",
		"brief": "Vertical multi-floor comms tower. Two hard lanes, heavy vertical play.",
	},
	{
		"id": "dune_vault",
		"name": "Dune Vault",
		"size": Vector2(80, 80),
		"lanes": 3,
		"status": "planned",
		"brief": "Open desert vault. Long sightlines broken by buried containers.",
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
