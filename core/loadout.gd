class_name Loadout
extends RefCounted
## A player's chosen class, primary and secondary weapon, each with their own
## attachments, plus the passive, two class abilities and one ultimate.
## Pure data: no nodes, so it can be validated in headless tests and sent over RPC.

const SLOTS := ["optic", "muzzle", "grip", "mag", "barrel"]
const PASSIVES := ["reloader", "quickdraw", "ghost"]

var class_id: String = "ranger"
var weapon_id: String = "ar"
var attachments: Dictionary = {}            ## primary slot -> attachment id
var secondary_id: String = "pistol"
var secondary_attachments: Dictionary = {}  ## secondary slot -> attachment id
var passive: String = "reloader"
var ability_ids: Array = []                 ## the two of three class abilities equipped
var ultimate_id: String = ""                ## the one ultimate selected from the class pool


func _init(p_class: String = "ranger", p_weapon: String = "ar") -> void:
	class_id = p_class
	weapon_id = p_weapon
	var cls: ClassDef = Db.classes.get(p_class, null) if Db != null else null
	if cls != null:
		ability_ids = cls.abilities.slice(0, 2)
		secondary_id = Db.default_secondary(p_class, p_weapon)
		ultimate_id = Db.default_ultimate(p_class)


func weapon_id_for(secondary: bool) -> String:
	return secondary_id if secondary else weapon_id


func attachments_for(secondary: bool) -> Dictionary:
	return secondary_attachments if secondary else attachments


func get_attachment(slot: String, secondary: bool = false) -> AttachmentDef:
	var dict := attachments_for(secondary)
	if not dict.has(slot):
		return null
	return Db.attachments.get(dict[slot], null)


func set_attachment(slot: String, attachment_id: String, secondary: bool = false) -> void:
	var dict := attachments_for(secondary)
	if attachment_id == "":
		dict.erase(slot)
	else:
		dict[slot] = attachment_id


func attachment_list(secondary: bool = false) -> Array:
	var list: Array = []
	for slot in SLOTS:
		var a := get_attachment(slot, secondary)
		if a != null:
			list.append(a)
	return list


func computed(secondary: bool = false) -> ComputedStats:
	var def: WeaponDef = Db.weapons.get(weapon_id_for(secondary), null)
	if def == null:
		return null
	return ComputedStats.build(def, attachment_list(secondary), passive)


func secondary_computed() -> ComputedStats:
	return computed(true)


func duplicate_loadout() -> Loadout:
	var l := Loadout.new(class_id, weapon_id)
	l.attachments = attachments.duplicate()
	l.secondary_id = secondary_id
	l.secondary_attachments = secondary_attachments.duplicate()
	l.passive = passive
	l.ability_ids = ability_ids.duplicate()
	l.ultimate_id = ultimate_id
	return l


func to_dict() -> Dictionary:
	return {
		"class_id": class_id,
		"weapon_id": weapon_id,
		"attachments": attachments.duplicate(),
		"secondary_id": secondary_id,
		"secondary_attachments": secondary_attachments.duplicate(),
		"passive": passive,
		"ability_ids": ability_ids.duplicate(),
		"ultimate_id": ultimate_id,
	}


## Serialised loadouts from before secondaries and ultimates existed carry neither
## key. They fall back to the *loaded class's* own defaults rather than to the
## ranger's, so an old profile still loads as the operator it was saved as.
static func from_dict(d: Dictionary) -> Loadout:
	var l := Loadout.new()
	l.class_id = str(d.get("class_id", "ranger"))
	l.weapon_id = str(d.get("weapon_id", "ar"))
	l.attachments = (d.get("attachments", {}) as Dictionary).duplicate()
	l.passive = str(d.get("passive", "reloader"))
	l.ability_ids = (d.get("ability_ids", []) as Array).duplicate()

	var cls: ClassDef = Db.classes.get(l.class_id, null)
	l.secondary_id = str(d.get("secondary_id", ""))
	if l.secondary_id == "":
		l.secondary_id = Db.default_secondary(l.class_id, l.weapon_id)
	l.secondary_attachments = (d.get("secondary_attachments", {}) as Dictionary).duplicate()
	l.ultimate_id = str(d.get("ultimate_id", ""))
	if l.ultimate_id == "":
		l.ultimate_id = Db.default_ultimate(l.class_id)
	if l.ability_ids.is_empty() and cls != null:
		l.ability_ids = cls.abilities.slice(0, 2)
	return l


func is_valid() -> bool:
	if not Db.classes.has(class_id):
		return false
	if not Db.weapons.has(weapon_id) or not Db.weapons.has(secondary_id):
		return false
	if secondary_id == weapon_id:
		return false
	if not PASSIVES.has(passive):
		return false
	var cls: ClassDef = Db.classes[class_id]
	if not cls.weapons.has(weapon_id) or not cls.secondaries.has(secondary_id):
		return false
	for slot in attachments.keys():
		if not SLOTS.has(slot):
			return false
		if not Db.attachment_valid_for(weapon_id, slot, str(attachments[slot])):
			return false
	for slot in secondary_attachments.keys():
		if not SLOTS.has(slot):
			return false
		if not Db.attachment_valid_for(secondary_id, slot, str(secondary_attachments[slot])):
			return false
	if ability_ids.size() != 2:
		return false
	for gid in ability_ids:
		if not cls.abilities.has(gid):
			return false
	if ultimate_id == "" or not cls.ultimates.has(ultimate_id):
		return false
	return true


func sanitize() -> void:
	var cls: ClassDef = Db.classes.get(class_id, null)
	if cls == null:
		class_id = "ranger" if Db.classes.has("ranger") else str(Db.class_order[0])
		cls = Db.classes[class_id]
	if not cls.weapons.has(weapon_id):
		weapon_id = str(cls.weapons[0])
	if not PASSIVES.has(passive):
		passive = "reloader"
	_clean_attachments(attachments, weapon_id)

	# The primary is validated first, then the secondary is repaired around it, so
	# setting a weapon that is also the default secondary leaves the primary alone.
	if not cls.secondaries.has(secondary_id) or secondary_id == weapon_id:
		secondary_id = Db.default_secondary(class_id, weapon_id)
	if secondary_id == "" or secondary_id == weapon_id:
		for wid in Db.weapon_order:
			if str(wid) != weapon_id:
				secondary_id = str(wid)
				break
	if secondary_id == weapon_id:
		secondary_attachments.clear()
	_clean_attachments(secondary_attachments, secondary_id)

	# Exactly two abilities, both from the class pool.
	var chosen: Array = []
	for gid in ability_ids:
		if cls.abilities.has(gid) and not chosen.has(gid) and chosen.size() < 2:
			chosen.append(gid)
	var pool: Array = cls.abilities.duplicate()
	for gid in pool:
		if chosen.size() >= 2:
			break
		if not chosen.has(gid):
			chosen.append(gid)
	ability_ids = chosen

	if not cls.ultimates.has(ultimate_id):
		ultimate_id = Db.default_ultimate(class_id)


func _clean_attachments(dict: Dictionary, weapon: String) -> void:
	for slot in dict.keys():
		if not SLOTS.has(slot) or not Db.attachment_valid_for(weapon, str(slot), str(dict[slot])):
			dict.erase(slot)
