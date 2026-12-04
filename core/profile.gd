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
## The class the player last set up or deployed with. A relaunch opens that class's kit.
var last_class: String = "ranger"
## Where the profile is written. The test scenes point this at a scratch file, so a suite
## run never reads or writes the player's own progress and saved kits.
var path: String = PATH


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


## A kit is stored under its own class, so no two classes ever write over each other and
## picking a class back up finds the kit it was left with.
func save_loadout(loadout: Loadout) -> void:
	if loadout == null:
		return
	saved_loadouts[loadout.class_id] = loadout.to_dict()
	last_class = loadout.class_id
	save()


func saved_loadout(class_id: String) -> Loadout:
	if saved_loadouts.has(class_id):
		return Loadout.from_dict(saved_loadouts[class_id])
	return null


## The kit to open for a class: what the player last left there, or that class's defaults
## the first time it is picked. Sanitised on the way out, so a profile written before a
## weapon or attachment was removed from the content still opens a kit the class can carry.
func loadout_for_class(class_id: String) -> Loadout:
	var kit := saved_loadout(class_id)
	if kit == null:
		kit = Db.default_loadout(class_id)
	kit.sanitize()
	return kit


## Points the profile at a scratch file and blanks the in-memory copy. Test scenes call this
## before anything reads progress, so a suite run starts from a fresh player and its saves
## never land on the real profile.
func use_scratch(scratch_path: String, fresh_class: String = "ranger") -> void:
	path = scratch_path
	xp = 0
	level = 1
	kills = 0
	deaths = 0
	rounds_won = 0
	unlocked = {}
	saved_loadouts = {}
	last_class = fresh_class


func save() -> void:
	var data := {
		"xp": xp,
		"level": level,
		"kills": kills,
		"deaths": deaths,
		"rounds_won": rounds_won,
		"unlocked": unlocked,
		"saved_loadouts": saved_loadouts,
		"last_class": last_class,
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("Profile: cannot write %s" % path)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


func _load() -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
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
	last_class = str(parsed.get("last_class", "ranger"))
