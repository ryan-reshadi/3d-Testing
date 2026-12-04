extends Control
## The class's ability pool: four options, two slots. The rules live here so the hub can
## stay a summary screen — a cleared slot stays open for another pick, and a third pick
## evicts the ability chosen first rather than being ignored by a full set.

signal changed

## Rows built once and reused: a class offers at most four abilities.
const MAX_ABILITIES := 4

var loadout: Loadout

var _ability_checks: Array = []
var _ability_descs: Array = []
var _slots: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	root.add_child(head)
	var title := UIStyle.make_label("CLASS ABILITIES  (pick 2 — click again to clear)", 13, UIStyle.DIM)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_slots = UIStyle.make_label("", 13, UIStyle.ACCENT)
	head.add_child(_slots)
	root.add_child(UIStyle.separator())

	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 8)
	rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(rows)
	for i in MAX_ABILITIES:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		rows.add_child(row)
		var cb := CheckBox.new()
		cb.add_theme_font_size_override("font_size", 14)
		cb.add_theme_color_override("font_color", UIStyle.TEXT)
		cb.clip_text = true
		cb.toggled.connect(func(_pressed: bool) -> void: _on_ability_toggled(i))
		row.add_child(cb)
		_ability_checks.append(cb)
		# The description sits under its own checkbox and wraps, instead of being glued
		# onto the check label where it would run past the panel edge.
		var desc := UIStyle.make_wrapped_label("", 11, UIStyle.DIM)
		desc.custom_minimum_size = Vector2(0, 0)
		desc.visible = false
		row.add_child(desc)
		_ability_descs.append(desc)


func refresh() -> void:
	if loadout == null:
		return
	var cls: ClassDef = Db.classes.get(loadout.class_id, null)
	for i in _ability_checks.size():
		var cb: CheckBox = _ability_checks[i]
		var desc: Label = _ability_descs[i]
		var g: GadgetDef = null if cls == null or i >= cls.abilities.size() else Db.gadget(str(cls.abilities[i]))
		if g == null:
			cb.visible = false
			desc.visible = false
			continue
		cb.visible = true
		cb.text = g.display_name
		cb.set_pressed_no_signal(loadout.ability_ids.has(g.id))
		desc.visible = true
		# Charge abilities have no cooldown worth printing; what a player needs to know
		# is how long the bar takes to come back.
		var timing := "%d s cooldown" % int(round(g.cooldown))
		if g.kind == "medbeam":
			timing = "charge · %.0f s to full" % g.charge_time
		desc.text = "%s   ·   %s" % [g.description, timing]
	_apply_state()


func _on_ability_toggled(index: int) -> void:
	if loadout == null:
		return
	var cls: ClassDef = Db.classes.get(loadout.class_id, null)
	if cls == null or index >= cls.abilities.size():
		return
	var gid := str(cls.abilities[index])
	var cb: CheckBox = _ability_checks[index]
	if cb.button_pressed:
		if not loadout.ability_ids.has(gid):
			loadout.ability_ids.append(gid)
		# A third pick evicts the ability chosen first, so the newest click always wins
		# rather than being silently ignored by a full set.
		while loadout.ability_ids.size() > 2:
			var dropped: String = loadout.ability_ids.pop_front()
			for i in _ability_checks.size():
				var other: GadgetDef = Db.gadget(str(cls.abilities[i])) if i < cls.abilities.size() else null
				if other != null and other.id == dropped:
					(_ability_checks[i] as CheckBox).set_pressed_no_signal(false)
	else:
		# A cleared ability stays cleared: the slot is left open for the player to fill
		# with one of the others. Refilling it here re-ticked the same box — the pool loop
		# reached the ability just removed first — so unselecting looked like a no-op and
		# the class was stuck with its default pair.
		loadout.ability_ids.erase(gid)
	_apply_state()
	changed.emit()
	Audio.play_ui("ui_click")


## Paints the boxes from the chosen list and keeps the slot counter honest about it. What
## an open slot does to deploy is the shell's business, through `changed`.
func _apply_state() -> void:
	if loadout == null:
		return
	var cls: ClassDef = Db.classes.get(loadout.class_id, null)
	for i in _ability_checks.size():
		var g: GadgetDef = null if cls == null or i >= cls.abilities.size() else Db.gadget(str(cls.abilities[i]))
		if g != null:
			(_ability_checks[i] as CheckBox).set_pressed_no_signal(loadout.ability_ids.has(g.id))
	_slots.text = "%d / 2 EQUIPPED" % loadout.ability_ids.size()
