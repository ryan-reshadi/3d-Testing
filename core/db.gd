extends Node
## Content registry. Loads every definition once, validates it, and hands out
## typed lookups. Everything gameplay-facing goes through here.

const WEAPONS_PATH := "res://data/weapons.tres"
const ATTACHMENTS_PATH := "res://data/attachments.tres"
const CLASSES_PATH := "res://data/classes.tres"
const GADGETS_PATH := "res://data/gadgets.tres"
const ULTIMATES_PATH := "res://data/ultimates.tres"
const MODES_PATH := "res://data/modes.tres"

var weapons: Dictionary = {}
var weapon_order: Array = []
var attachments: Dictionary = {}
var attachment_order: Array = []
var classes: Dictionary = {}
var class_order: Array = []
var gadgets: Dictionary = {}
var gadget_order: Array = []
var ultimates: Dictionary = {}
var ultimate_order: Array = []
var modes: Dictionary = {}
var mode_order: Array = []

var load_errors: Array = []


func _ready() -> void:
	load_all()


func load_all() -> void:
	load_errors.clear()
	weapons.clear(); weapon_order.clear()
	attachments.clear(); attachment_order.clear()
	classes.clear(); class_order.clear()
	gadgets.clear(); gadget_order.clear()
	ultimates.clear(); ultimate_order.clear()
	modes.clear(); mode_order.clear()

	_load_category(WEAPONS_PATH, "id", weapons, weapon_order, "WeaponDef")
	_load_category(ATTACHMENTS_PATH, "id", attachments, attachment_order, "AttachmentDef")
	_load_category(CLASSES_PATH, "id", classes, class_order, "ClassDef")
	_load_category(GADGETS_PATH, "id", gadgets, gadget_order, "GadgetDef")
	_load_category(ULTIMATES_PATH, "id", ultimates, ultimate_order, "UltimateDef")
	_load_category(MODES_PATH, "id", modes, mode_order, "GameModeDef")
	_validate()


func _load_category(path: String, key: String, into: Dictionary, order: Array, label: String) -> void:
	if not ResourceLoader.exists(path):
		load_errors.append("%s: missing %s" % [label, path])
		return
	var res: Resource = load(path)
	if res == null:
		load_errors.append("%s: could not load %s" % [label, path])
		return
	var items: Array = []
	if res is ResourceCollection:
		items = (res as ResourceCollection).items
	else:
		load_errors.append("%s: %s is not a ResourceCollection" % [label, path])
		return
	for raw in items:
		if raw == null:
			load_errors.append("%s: null entry in %s" % [label, path])
			continue
		var id := str(raw.get(key))
		if id == "":
			load_errors.append("%s: entry without %s" % [label, key])
			continue
		if into.has(id):
			load_errors.append("%s: duplicate id '%s'" % [label, id])
			continue
		into[id] = raw
		order.append(id)
	if order.is_empty():
		load_errors.append("%s: no entries loaded from %s" % [label, path])


func _validate() -> void:
	for cls_id in class_order:
		var cls: ClassDef = classes[cls_id]
		if cls.abilities.size() < 3 or cls.abilities.size() > 4:
			load_errors.append("class '%s' needs 3 or 4 abilities" % cls_id)
		for gid in cls.abilities:
			if not gadgets.has(gid):
				load_errors.append("class '%s' references unknown gadget '%s'" % [cls_id, gid])
		if cls.weapons.is_empty():
			load_errors.append("class '%s' has no weapons" % cls_id)
		for wid in cls.weapons:
			if not weapons.has(wid):
				load_errors.append("class '%s' references unknown weapon '%s'" % [cls_id, wid])
		if cls.secondaries.is_empty():
			load_errors.append("class '%s' has no secondary weapons" % cls_id)
		for sid in cls.secondaries:
			if not weapons.has(sid):
				load_errors.append("class '%s' references unknown secondary '%s'" % [cls_id, sid])
		if cls.ultimates.size() < 2:
			load_errors.append("class '%s' needs at least 2 ultimate options" % cls_id)
		for uid in cls.ultimates:
			var u: UltimateDef = ultimates.get(uid, null)
			if u == null:
				load_errors.append("class '%s' references unknown ultimate '%s'" % [cls_id, uid])
			elif u.class_id != "" and u.class_id != cls_id:
				load_errors.append("ultimate '%s' belongs to class '%s', not '%s'" % [uid, u.class_id, cls_id])
	for aid in attachment_order:
		var a: AttachmentDef = attachments[aid]
		if not SLOTS.has(a.slot):
			load_errors.append("attachment '%s' has invalid slot '%s'" % [aid, a.slot])
			continue
		# The look names the model the option mounts. Db rejects one the builder does
		# not know instead of silently falling back to the weapon's base shape.
		if not GunModel.LOOKS[a.slot].has(a.look):
			load_errors.append("attachment '%s' has invalid look '%s' for slot '%s'" % [aid, a.look, a.slot])
	for gid in gadget_order:
		var g: GadgetDef = gadgets[gid]
		# A charge ability has no cooldown: its bar is the limit.
		if g.cooldown <= 0.0 and g.charge_time <= 0.0:
			load_errors.append("gadget '%s' has no cooldown" % gid)
		if g.kind == "blink" and g.secondary_cooldown <= 0.0:
			load_errors.append("gadget '%s' needs a secondary cooldown" % gid)
	for uid in ultimate_order:
		var u: UltimateDef = ultimates[uid]
		if u.charge_time <= 0.0 or u.charge_per_damage < 0.0:
			load_errors.append("ultimate '%s' has invalid charge values" % uid)


const SLOTS := ["optic", "muzzle", "grip", "mag", "barrel"]


func mode(id: String = "elimination") -> GameModeDef:
	if modes.has(id):
		return modes[id]
	if mode_order.is_empty():
		return GameModeDef.new()
	return modes[mode_order[0]]


func weapons_for_class(class_id: String) -> Array:
	var cls: ClassDef = classes.get(class_id, null)
	if cls == null:
		return weapon_order.duplicate()
	return cls.weapons.duplicate()


func secondaries_for_class(class_id: String) -> Array:
	var cls: ClassDef = classes.get(class_id, null)
	if cls == null:
		return []
	return cls.secondaries.duplicate()


func ultimates_for_class(class_id: String) -> Array:
	var cls: ClassDef = classes.get(class_id, null)
	if cls == null:
		return []
	return cls.ultimates.duplicate()


func attachments_for(weapon_id: String, slot: String) -> Array:
	var out: Array = []
	for aid in attachment_order:
		var a: AttachmentDef = attachments[aid]
		if a.slot != slot:
			continue
		if a.archetypes.is_empty() or a.archetypes.has(weapon_id):
			out.append(a)
	return out


func attachment_valid_for(weapon_id: String, slot: String, attachment_id: String) -> bool:
	var a: AttachmentDef = attachments.get(attachment_id, null)
	if a == null or a.slot != slot:
		return false
	return a.archetypes.is_empty() or a.archetypes.has(weapon_id)


func gadget(id: String) -> GadgetDef:
	return gadgets.get(id, null)


func ultimate(id: String) -> UltimateDef:
	return ultimates.get(id, null)


func default_secondary(class_id: String, exclude: String = "") -> String:
	var cls: ClassDef = classes.get(class_id, null)
	if cls == null:
		return ""
	for sid in cls.secondaries:
		var id := str(sid)
		if id != exclude and weapons.has(id):
			return id
	return ""


func default_ultimate(class_id: String) -> String:
	var cls: ClassDef = classes.get(class_id, null)
	if cls == null or cls.ultimates.is_empty():
		return ""
	return str(cls.ultimates[0])


func default_loadout(class_id: String) -> Loadout:
	var cid: String = class_id if classes.has(class_id) else str(class_order[0])
	var cls: ClassDef = classes[cid]
	var l := Loadout.new(cid, cls.weapons[0])
	l.secondary_id = default_secondary(cid, l.weapon_id)
	l.ultimate_id = default_ultimate(cid)
	l.passive = Loadout.PASSIVES[0]
	return l
