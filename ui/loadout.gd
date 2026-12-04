extends Control
## Between-round loadout. Class, ultimate, two of three abilities, passive, a
## primary and a secondary weapon each with their own five attachment slots, and
## a live stat readout. One set of attachment rows is retargeted between the two
## weapons, so both can be edited without growing the fixed-height panel.

var loadout: Loadout
var _class_row: HFlowContainer
var _weapon_option: OptionButton
var _passive_option: OptionButton
var _ultimate_option: OptionButton
var _ultimate_desc: Label
## Rows built once and reused: a class offers at most four abilities.
const MAX_ABILITIES := 4
var _ability_checks: Array = []
var _ability_descs: Array = []
var _ability_hint: Label
var _attach_options: Dictionary = {}
## One shared line under the five rows: the attachment last hovered or edited, and
## what it does. Five extra rows would not fit the fixed panel, so one line serves them.
var _attach_desc: Label
var _stats_label: Label
var _header: Label
var _deploy: Button
var _class_buttons: Dictionary = {}
var _role_line: Label
var _primary_tab: Button
var _secondary_tab: Button
var _editing_secondary: bool = false

## What each empty slot means, so the description line never goes blank.
const SLOT_FALLBACK := {
	"optic": "no optic. The weapon keeps its default sight.",
	"muzzle": "no muzzle device. The report is unmasked.",
	"grip": "no grip. The weapon keeps its stock hold.",
	"mag": "the standard magazine.",
	"barrel": "the standard barrel.",
}

## Smallest change worth printing. A float that differs in its last bit is not a balance
## change, and "2.20 -> 2.20s" would read as one.
const DELTA_EPS := 0.005


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	visible = false


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.03, 0.04, 0.82)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := UIStyle.make_panel(0.98, true)
	panel.custom_minimum_size = Vector2(1060, 600)
	center.add_child(panel)

	var root := VBoxContainer.new()
	# Tighter than the 12 px it used: the description line and the stats diff need
	# rows of their own inside the fixed 1060x600 panel.
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)

	_header = UIStyle.make_label("LOADOUT", 24, UIStyle.ACCENT)
	root.add_child(_header)
	root.add_child(UIStyle.make_label("One life per round. Pick the kit you want to lose it with.", 12, UIStyle.DIM))
	root.add_child(UIStyle.separator())

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 24)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(cols)

	# --- left column: class + abilities + ultimate + passive ----------------
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(440, 0)
	left.add_theme_constant_override("separation", 8)
	cols.add_child(left)
	left.add_child(UIStyle.make_label("OPERATOR CLASS", 13, UIStyle.DIM))
	# Flow, not a row: five class names cannot share one line inside this column, and a
	# squeezed button clips its own name.
	_class_row = HFlowContainer.new()
	_class_row.add_theme_constant_override("h_separation", 6)
	_class_row.add_theme_constant_override("v_separation", 6)
	left.add_child(_class_row)
	# The class *is* the squad role: this line is how a player knows which job they are
	# taking and that the bots will cover the ones they leave open.
	_role_line = UIStyle.make_label("", 11, UIStyle.ACCENT)
	_role_line.clip_text = true
	left.add_child(_role_line)
	left.add_child(UIStyle.separator())
	left.add_child(UIStyle.make_label("ABILITIES  (pick 2 — click again to clear)", 13, UIStyle.DIM))
	var abilities_box := VBoxContainer.new()
	abilities_box.add_theme_constant_override("separation", 6)
	left.add_child(abilities_box)
	for i in MAX_ABILITIES:
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 0)
		abilities_box.add_child(row)
		var cb := CheckBox.new()
		cb.add_theme_font_size_override("font_size", 13)
		cb.add_theme_color_override("font_color", UIStyle.TEXT)
		cb.clip_text = true
		cb.toggled.connect(func(_pressed: bool) -> void: _on_ability_toggled(i))
		row.add_child(cb)
		_ability_checks.append(cb)
		# The description sits under its own checkbox and wraps, instead of being glued
		# onto the check label where it used to run past the column edge.
		var desc := UIStyle.make_wrapped_label("", 11, UIStyle.DIM)
		desc.custom_minimum_size = Vector2(0, 0)
		desc.visible = false
		row.add_child(desc)
		_ability_descs.append(desc)
	# Says what is missing when a slot is open, because Deploy is disabled until both are
	# filled and a greyed button on its own does not explain itself.
	_ability_hint = UIStyle.make_label("", 11, UIStyle.WARN)
	_ability_hint.visible = false
	left.add_child(_ability_hint)

	left.add_child(UIStyle.separator())
	left.add_child(UIStyle.make_label("ULTIMATE  (pick 1)", 13, UIStyle.DIM))
	_ultimate_option = OptionButton.new()
	_ultimate_option.item_selected.connect(_on_ultimate_selected)
	left.add_child(_ultimate_option)
	_ultimate_desc = UIStyle.make_wrapped_label("", 11, UIStyle.DIM)
	left.add_child(_ultimate_desc)

	left.add_child(UIStyle.separator())
	left.add_child(UIStyle.make_label("PASSIVE", 13, UIStyle.DIM))
	_passive_option = OptionButton.new()
	_passive_option.add_item("Reloader  (-15% reload)", 0)
	_passive_option.add_item("Quickdraw  (-20% ADS time)", 1)
	_passive_option.add_item("Ghost  (-35% footstep noise)", 2)
	_passive_option.item_selected.connect(func(idx: int) -> void:
		loadout.passive = Loadout.PASSIVES[idx]
		_update_stats()
	)
	left.add_child(_passive_option)

	# --- right column: weapons + attachments + stats ------------------------
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	cols.add_child(right)

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	right.add_child(tabs)
	_primary_tab = UIStyle.make_button("PRIMARY", true, 10)
	_primary_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_primary_tab.add_theme_font_size_override("font_size", 12)
	_primary_tab.pressed.connect(func() -> void: _set_editing_secondary(false))
	tabs.add_child(_primary_tab)
	_secondary_tab = UIStyle.make_button("SECONDARY", false, 10)
	_secondary_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_secondary_tab.add_theme_font_size_override("font_size", 12)
	_secondary_tab.pressed.connect(func() -> void: _set_editing_secondary(true))
	tabs.add_child(_secondary_tab)

	# The picker and its heading share one row: the heading used to be a row of its own,
	# and the line under the attachment rows needs that height.
	var weapon_row := HBoxContainer.new()
	weapon_row.add_theme_constant_override("separation", 8)
	right.add_child(weapon_row)
	var weapon_label := UIStyle.make_label("WEAPON", 13, UIStyle.DIM)
	weapon_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	weapon_row.add_child(weapon_label)
	_weapon_option = OptionButton.new()
	_weapon_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_option.item_selected.connect(_on_weapon_selected)
	weapon_row.add_child(_weapon_option)

	right.add_child(UIStyle.separator())
	right.add_child(UIStyle.make_label("ATTACHMENTS  (to the weapon being edited)", 13, UIStyle.DIM))
	for slot in Loadout.SLOTS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.mouse_entered.connect(func() -> void: _show_attachment_desc(str(slot)))
		right.add_child(row)
		var label := UIStyle.make_label(slot.capitalize(), 12, UIStyle.DIM)
		label.custom_minimum_size = Vector2(80, 0)
		row.add_child(label)
		var opt := OptionButton.new()
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		opt.item_selected.connect(func(idx: int) -> void: _on_attachment_selected(slot, idx))
		row.add_child(opt)
		_attach_options[slot] = opt
	# Description of the row last hovered or edited, directly under the five rows.
	_attach_desc = UIStyle.make_label("", 11, UIStyle.DIM)
	_attach_desc.clip_text = true
	right.add_child(_attach_desc)

	right.add_child(UIStyle.separator())
	_stats_label = UIStyle.make_label("", 13, UIStyle.TEXT)
	_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_stats_label)

	root.add_child(UIStyle.separator())
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)
	_deploy = UIStyle.make_button("DEPLOY  [ENTER]", true)
	_deploy.custom_minimum_size = Vector2(220, 44)
	_deploy.pressed.connect(_deploy_pressed)
	footer.add_child(_deploy)
	var hint := UIStyle.make_label("Bots fill any empty slot. A player who joins mid-round spectates until the next round.", 12, UIStyle.DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(hint)


func refresh() -> void:
	if Game.local_loadout == null:
		Game.local_loadout = Db.default_loadout("ranger")
	loadout = Game.local_loadout.duplicate_loadout()
	loadout.sanitize()
	_editing_secondary = false
	_build_class_buttons()
	_update_role_line()
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_rebuild_ability_checks()
	_rebuild_ultimate_list()
	_passive_option.select(Loadout.PASSIVES.find(loadout.passive))
	var sv := Game.mode.rounds_to_win if Game.mode != null else 4
	_header.text = "LOADOUT  —  ROUND %d  ·  FIRST TO %d" % [maxi(1, Game.round_index + 1), sv]
	_update_stats()


func _build_class_buttons() -> void:
	for c in _class_row.get_children():
		c.queue_free()
	_class_buttons.clear()
	for cid in Db.class_order:
		var cls: ClassDef = Db.classes[cid]
		var label := cls.display_name.to_upper()
		var b := UIStyle.make_button(label, false, 8)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 12)
		b.add_theme_color_override("font_color", cls.color)
		b.custom_minimum_size = Vector2(UIStyle.text_width(label, 12) + 34.0, 50)
		var selected: bool = str(cid) == loadout.class_id
		if selected:
			UIStyle.style_button(b, true, 8)
		b.pressed.connect(func() -> void: _select_class(str(cid)))
		_class_row.add_child(b)
		_class_buttons[cid] = b


## The class the player picks is the role they take; the bots fill the three it leaves
## open. Shown as one line so the pick is legible without a second screen.
func _update_role_line() -> void:
	if _role_line == null or loadout == null:
		return
	var mine := SquadDirector.role_for_class(loadout.class_id)
	var cls: ClassDef = Db.classes.get(loadout.class_id, null)
	var class_name_text := loadout.class_id.capitalize()
	if cls != null:
		class_name_text = cls.display_name
	var bots: Array = []
	for role in SquadDirector.ROLE_ORDER:
		if str(role) != mine:
			bots.append(str(role).to_upper())
	_role_line.text = "SQUAD ROLE — %s (%s)  ·  bots fill %s" % [
		mine.to_upper(), class_name_text, ", ".join(PackedStringArray(bots))
	]


func _select_class(class_id: String) -> void:
	if loadout.class_id == class_id:
		return
	var cls: ClassDef = Db.classes[class_id]
	loadout.class_id = class_id
	if not cls.weapons.has(loadout.weapon_id):
		loadout.weapon_id = str(cls.weapons[0])
	loadout.attachments.clear()
	loadout.secondary_id = Db.default_secondary(class_id, loadout.weapon_id)
	loadout.secondary_attachments.clear()
	loadout.ability_ids = cls.abilities.slice(0, 2)
	loadout.ultimate_id = Db.default_ultimate(class_id)
	_editing_secondary = false
	Audio.play_ui("ui_click")
	_refresh_controls()


func _refresh_controls() -> void:
	_build_class_buttons()
	_update_role_line()
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_rebuild_ability_checks()
	_rebuild_ultimate_list()
	_update_stats()


func _set_editing_secondary(value: bool) -> void:
	if _editing_secondary == value:
		return
	_editing_secondary = value
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_update_stats()
	Audio.play_ui("ui_click")


func _update_weapon_tabs() -> void:
	if _primary_tab == null or _secondary_tab == null:
		return
	UIStyle.style_button(_primary_tab, not _editing_secondary, 10)
	UIStyle.style_button(_secondary_tab, _editing_secondary, 10)
	_primary_tab.add_theme_font_size_override("font_size", 12)
	_secondary_tab.add_theme_font_size_override("font_size", 12)


func _weapon_ids() -> Array:
	if _editing_secondary:
		return Db.secondaries_for_class(loadout.class_id)
	return Db.weapons_for_class(loadout.class_id)


func _editing_weapon_id() -> String:
	return loadout.weapon_id_for(_editing_secondary)


func _editing_dict() -> Dictionary:
	return loadout.attachments_for(_editing_secondary)


func _rebuild_weapon_list() -> void:
	_weapon_option.clear()
	var ids := _weapon_ids()
	for i in ids.size():
		var def: WeaponDef = Db.weapons[str(ids[i])]
		if def == null:
			continue
		_weapon_option.add_item("%s  ·  %s" % [def.display_name, def.archetype.to_upper()], i)
	var current := _editing_weapon_id()
	var idx := maxi(0, ids.find(current))
	_weapon_option.select(idx)
	if idx < ids.size():
		if _editing_secondary:
			loadout.secondary_id = str(ids[idx])
		else:
			loadout.weapon_id = str(ids[idx])


func _on_weapon_selected(index: int) -> void:
	var ids := _weapon_ids()
	if index < 0 or index >= ids.size():
		return
	var wid := str(ids[index])
	if _editing_secondary:
		loadout.secondary_id = wid
		loadout.secondary_attachments.clear()
	else:
		loadout.weapon_id = wid
		loadout.attachments.clear()
	# A weapon cannot be both primary and secondary; sanitize repairs the other slot.
	loadout.sanitize()
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_update_stats()
	Audio.play_ui("ui_click")


func _rebuild_attachments() -> void:
	var dict := _editing_dict()
	for slot in Loadout.SLOTS:
		var opt: OptionButton = _attach_options[slot]
		opt.clear()
		opt.add_item("None", 0)
		var list := Db.attachments_for(_editing_weapon_id(), slot)
		for i in list.size():
			var a: AttachmentDef = list[i]
			opt.add_item(a.display_name, i + 1)
		var current := str(dict.get(slot, ""))
		var selected := 0
		for i in list.size():
			if (list[i] as AttachmentDef).id == current:
				selected = i + 1
		opt.select(selected)
		if selected == 0:
			dict.erase(slot)
	# Default to the first row with something mounted, else the optic row, so the line
	# never opens blank.
	var first := ""
	for slot in Loadout.SLOTS:
		if dict.has(slot):
			first = slot
			break
	_show_attachment_desc(first if first != "" else "optic")


## One line for the row last hovered or edited: what is mounted there and what it does.
## A slot with nothing mounted explains what nothing means instead of going blank.
func _show_attachment_desc(slot: String) -> void:
	if _attach_desc == null or loadout == null:
		return
	var current := str(_editing_dict().get(slot, ""))
	var att: AttachmentDef = Db.attachments.get(current, null)
	if att == null:
		_attach_desc.text = "%s · None — %s" % [slot.to_upper(), str(SLOT_FALLBACK.get(slot, "Nothing mounted."))]
		return
	_attach_desc.text = "%s · %s — %s" % [slot.to_upper(), att.display_name, att.description]


func _on_attachment_selected(slot: String, index: int) -> void:
	var dict := _editing_dict()
	if index <= 0:
		dict.erase(slot)
		_show_attachment_desc(slot)
		_update_stats()
		return
	var list := Db.attachments_for(_editing_weapon_id(), slot)
	if index - 1 < list.size():
		dict[slot] = (list[index - 1] as AttachmentDef).id
	_show_attachment_desc(slot)
	_update_stats()
	Audio.play_ui("ui_click")


func _rebuild_ability_checks() -> void:
	var cls: ClassDef = Db.classes[loadout.class_id]
	for i in _ability_checks.size():
		var cb: CheckBox = _ability_checks[i]
		var desc: Label = _ability_descs[i]
		if i < cls.abilities.size():
			var g: GadgetDef = Db.gadget(str(cls.abilities[i]))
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
		else:
			cb.visible = false
			desc.visible = false
	_apply_ability_state()


func _on_ability_toggled(index: int) -> void:
	var cls: ClassDef = Db.classes[loadout.class_id]
	if index >= cls.abilities.size():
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
	_apply_ability_state()
	Audio.play_ui("ui_click")


## Paints the boxes from the chosen list and keeps the rest of the panel honest about it:
## a loadout with one ability cannot be deployed, so the button is disabled and the hint
## says which slot is open.
func _apply_ability_state() -> void:
	var cls: ClassDef = Db.classes[loadout.class_id]
	if cls == null:
		return
	for i in _ability_checks.size():
		var g: GadgetDef = Db.gadget(str(cls.abilities[i])) if i < cls.abilities.size() else null
		if g != null:
			(_ability_checks[i] as CheckBox).set_pressed_no_signal(loadout.ability_ids.has(g.id))
	var open := 2 - loadout.ability_ids.size()
	if _ability_hint != null:
		_ability_hint.visible = open > 0
		var word := "ability" if open == 1 else "abilities"
		_ability_hint.text = "Pick %d more %s to deploy." % [open, word]
	if _deploy != null:
		_deploy.disabled = loadout.ability_ids.size() != 2


func _rebuild_ultimate_list() -> void:
	_ultimate_option.clear()
	var ids := Db.ultimates_for_class(loadout.class_id)
	for i in ids.size():
		var u: UltimateDef = Db.ultimate(str(ids[i]))
		if u == null:
			continue
		_ultimate_option.add_item("%s  ·  %.0fs" % [u.display_name, u.charge_time], i)
	var idx := maxi(0, ids.find(loadout.ultimate_id))
	_ultimate_option.select(idx)
	if idx < ids.size():
		loadout.ultimate_id = str(ids[idx])
	_update_ultimate_desc()


func _on_ultimate_selected(index: int) -> void:
	var ids := Db.ultimates_for_class(loadout.class_id)
	if index < 0 or index >= ids.size():
		return
	loadout.ultimate_id = str(ids[index])
	_update_ultimate_desc()
	Audio.play_ui("ui_click")


func _update_ultimate_desc() -> void:
	var u: UltimateDef = Db.ultimate(loadout.ultimate_id)
	if u == null:
		_ultimate_desc.text = ""
		return
	var per_100 := int(round(u.charge_per_damage * 10000.0))
	_ultimate_desc.text = "%s\n%.0fs alone · +%d%% per 100 damage" % [u.description, u.charge_time, per_100]


## The same weapon and passive with nothing mounted: the diff is exactly the set the
## player chose, so a number can only move because of the option that moves it.
func _baseline(def: WeaponDef) -> ComputedStats:
	if def == null:
		return null
	return ComputedStats.build(def, [], loadout.passive if loadout != null else "")


## One stat: base -> current when the option moved it, today's single value when not.
## Only a changed number carries an arrow, so an unmounted weapon reads as it always did.
func _cell(label: String, before: float, now: float, fmt: String, unit: String = "") -> String:
	if absf(now - before) < DELTA_EPS:
		return "%s %s%s" % [label, fmt % now, unit]
	return "%s %s→%s%s" % [label, fmt % before, fmt % now, unit]


## Range falloff is two numbers on one line: each half moves on its own.
func _falloff(before: ComputedStats, now: ComputedStats) -> String:
	var start := "%dm" % int(now.falloff_start)
	if absf(now.falloff_start - before.falloff_start) >= 0.5:
		start = "%d→%dm" % [int(before.falloff_start), int(now.falloff_start)]
	var end := "%dm" % int(now.falloff_end)
	if absf(now.falloff_end - before.falloff_end) >= 0.5:
		end = "%d→%dm" % [int(before.falloff_end), int(now.falloff_end)]
	return "FALLOFF %s, %s" % [start, end]


func _update_stats() -> void:
	if loadout == null:
		return
	var stats := loadout.computed(_editing_secondary)
	if stats == null:
		_stats_label.text = "No weapon equipped."
		return
	var before := _baseline(Db.weapons.get(stats.weapon_id, null))
	if before == null:
		before = stats
	var primary := loadout.computed(false)
	var secondary := loadout.computed(true)
	var mate := ""
	if primary != null and secondary != null:
		mate = "PRIMARY %s · %d   |   SECONDARY %s · %d" % [
			primary.display_name.to_upper(), primary.mag_size,
			secondary.display_name.to_upper(), secondary.mag_size,
		]
	if stats.is_healing():
		_stats_label.text = "%s   ·   %s   ·   %s\n%s   ·   %s\n%s   ·   %s\n%s\nSUPPORT FIRE — teammates are mended, enemies take no damage." % [
			_cell("HEAL", before.heal, stats.heal, "%d", " per hit"),
			_cell("RPM", before.rpm, stats.rpm, "%d"),
			_cell("MAG", float(before.mag_size), float(stats.mag_size), "%d"),
			_cell("RELOAD", before.reload_time, stats.reload_time, "%.2f", "s"),
			_cell("ADS", before.ads_time, stats.ads_time, "%.2f", "s"),
			_falloff(before, stats),
			_cell("MOVE", before.move_mult, stats.move_mult, "x%.2f"),
			mate,
		]
		return
	var ttk := stats.time_to_kill(100.0, 30.0)
	_stats_label.text = "%s   ·   %s   ·   %s\n%s   ·   %s   ·   %s\n%s   ·   %s   ·   %s\n%s\n%s" % [
		_cell("DAMAGE", before.damage, stats.damage, "%d"),
		_cell("RPM", before.rpm, stats.rpm, "%d"),
		_cell("MAG", float(before.mag_size), float(stats.mag_size), "%d"),
		_cell("RELOAD", before.reload_time, stats.reload_time, "%.2f", "s"),
		_cell("ADS", before.ads_time, stats.ads_time, "%.2f", "s"),
		_cell("ZOOM", before.zoom, stats.zoom, "%.1f", "x"),
		_cell("TTK", before.time_to_kill(100.0, 30.0), ttk, "%.2f", "s @30m (body)"),
		_cell("HEADSHOT", before.headshot_mult, stats.headshot_mult, "x%.1f"),
		_cell("MOVE", before.move_mult, stats.move_mult, "x%.2f"),
		_falloff(before, stats),
		mate,
	]


func _deploy_pressed() -> void:
	if Game.phase != Game.Phase.LOADOUT:
		return
	# Deploying with a slot open would let sanitize() pick the second ability for the
	# player, which is exactly the choice this panel exists to hand over. The Enter key
	# path lands here too, so the guard has to live in the handler, not on the button.
	if loadout.ability_ids.size() != 2:
		return
	loadout.sanitize()
	Game.local_loadout = loadout.duplicate_loadout()
	Audio.play_ui("ui_click")
	visible = false
	Game.request_deploy(loadout)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_ENTER or (event as InputEventKey).keycode == KEY_KP_ENTER:
			_deploy_pressed()
			get_viewport().set_input_as_handled()
