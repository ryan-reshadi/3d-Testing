extends Control
## The class picker: one card per operator, showing the squad role the class takes, its
## armour and speed, and the weapons it may carry. Picking one only reports the id — the
## loadout shell owns the reset rules for a new class and returns to the hub with it.

signal class_picked(class_id: String)

var loadout: Loadout

var _list: GridContainer
var _class_buttons: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)
	add_child(root)
	root.add_child(UIStyle.make_label("OPERATOR CLASS  (the role you take — bots fill the other three)", 13, UIStyle.DIM))
	root.add_child(UIStyle.separator())
	# Two columns: five full cards stacked in one column overrun the panel, and the
	# panel's height is what keeps the deploy footer where the player expects it.
	_list = GridContainer.new()
	_list.columns = 2
	_list.add_theme_constant_override("h_separation", 10)
	_list.add_theme_constant_override("v_separation", 8)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_list)


func refresh() -> void:
	# Detach before freeing: the rebuilt cards land this frame, and a deferred free would
	# otherwise leave the old ones counted alongside them.
	for card in _list.get_children():
		_list.remove_child(card)
		card.queue_free()
	_class_buttons.clear()
	if loadout == null:
		return
	for cid in Db.class_order:
		_add_class_card(str(cid))


func _add_class_card(class_id: String) -> void:
	var cls: ClassDef = Db.classes.get(class_id, null)
	if cls == null:
		return
	var selected: bool = class_id == loadout.class_id
	var card := UIStyle.make_panel(1.0 if selected else 0.7, selected)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_child(card)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	card.add_child(row)

	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", 2)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(text)
	text.add_child(UIStyle.make_label(cls.display_name.to_upper(), 16, cls.color))
	text.add_child(UIStyle.make_label("%s   ·   %d armour   ·   x%.2f speed" % [
		SquadDirector.role_for_class(class_id).to_upper(), cls.armor, cls.speed_mult
	], 11, UIStyle.ACCENT))
	text.add_child(UIStyle.make_label("PRIMARY   %s" % _weapon_names(cls.weapons), 11, UIStyle.DIM))
	text.add_child(UIStyle.make_label("SECONDARY   %s" % _weapon_names(cls.secondaries), 11, UIStyle.DIM))

	# Every card carries the same width of button, so a selected card does not shift the
	# column when its label changes to SELECTED.
	var pick := UIStyle.make_button("SELECTED" if selected else "SELECT", selected, 10)
	pick.add_theme_font_size_override("font_size", 12)
	pick.custom_minimum_size = Vector2(UIStyle.text_width("SELECTED", 12) + 28.0, 32)
	pick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pick.disabled = selected
	pick.pressed.connect(func() -> void: class_picked.emit(class_id))
	row.add_child(pick)
	_class_buttons[class_id] = pick


func _weapon_names(ids: Array) -> String:
	var names: Array = []
	for wid in ids:
		var def: WeaponDef = Db.weapons.get(str(wid), null)
		names.append(def.display_name.to_upper() if def != null else str(wid).to_upper())
	return ", ".join(PackedStringArray(names))
