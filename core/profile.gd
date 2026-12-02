extends Node
## Persistent player profile: XP, level, unlocks and saved loadouts.

const PATH := "user://profile.json"

var xp: int = 0
var level: int = 1
var kills: int = 0
var deaths: int = 0
var rounds_won: int = 0
var unlocked: Dictionary = {}       ## attachment id -> true
var saved_loadouts: Dictionary = {} ## class id -> loadout dictionary


func _ready() -> void:
	_load()


func add_match_result(kills_delta: int, deaths_delta: int, won: bool) -> void:
	kills += kills_delta
	deaths += deaths_delta
	if won:
		rounds_won += 1
	xp += kills_delta * 25 + (120 if won else 40)
	while xp >= xp_for_next_level():
		xp -= xp_for_next_level()
		level += 1
	save()


func xp_for_next_level() -> int:
	return 600 + (level - 1) * 250


func is_unlocked(attachment_id: String) -> bool:
	if unlocked.is_empty():
		return true
	return unlocked.has(attachment_id)


func save_loadout(loadout: Loadout) -> void:
	saved_loadouts[loadout.class_id] = loadout.to_dict()
	save()


func saved_loadout(class_id: String) -> Loadout:
	if saved_loadouts.has(class_id):
		return Loadout.from_dict(saved_loadouts[class_id])
	return null


func save() -> void:
	var data := {
		"xp": xp,
		"level": level,
		"kills": kills,
		"deaths": deaths,
		"rounds_won": rounds_won,
		"unlocked": unlocked,
		"saved_loadouts": saved_loadouts,
	}
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		push_warning("Profile: cannot write %s" % PATH)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


func _load() -> void:
	if not FileAccess.file_exists(PATH):
		return
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	xp = int(parsed.get("xp", 0))
	level = int(parsed.get("level", 1))
	kills = int(parsed.get("kills", 0))
	deaths = int(parsed.get("deaths", 0))
	rounds_won = int(parsed.get("rounds_won", 0))
	unlocked = parsed.get("unlocked", {})
	saved_loadouts = parsed.get("saved_loadouts", {})
