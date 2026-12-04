extends Control
## Weapon customisation for the loadout: the primary and the secondary, each with their
## own five attachment slots, and a live stat readout. One set of attachment rows is
## retargeted between the two weapons, so both can be edited without a second copy of
## the screen. This page replaces the loadout hub, so the header, the deploy button and
## the open-slot warning stay with the shell.

signal changed

var loadout: Loadout

var _weapon_option: OptionButton
var _attach_options: Dictionary = {}
## One shared line under the five rows: the attachment last hovered or edited, and
## what it does. Five extra rows would not fit the panel, so one line serves them.
var _attach_desc: Label
var _stats_label: Label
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
	_build()


func _build() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	# Tabs and the picker share one row: the five attachment rows and the readout need
	# the height, and the tab already says which weapon the rows below are editing.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	root.add_child(top)
	_primary_tab = UIStyle.make_button("PRIMARY", true, 10)
	_primary_tab.custom_minimum_size = Vector2(150, 0)
	_primary_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_primary_tab.add_theme_font_size_override("font_size", 12)
	_primary_tab.pressed.connect(func() -> void: set_editing_secondary(false))
	top.add_child(_primary_tab)
	_secondary_tab = UIStyle.make_button("SECONDARY", false, 10)
	_secondary_tab.custom_minimum_size = Vector2(150, 0)
	_secondary_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_secondary_tab.add_theme_font_size_override("font_size", 12)
	_secondary_tab.pressed.connect(func() -> void: set_editing_secondary(true))
	top.add_child(_secondary_tab)
	var weapon_label := UIStyle.make_label("WEAPON", 13, UIStyle.DIM)
	weapon_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(weapon_label)
	_weapon_option = OptionButton.new()
	_weapon_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_option.item_selected.connect(_on_weapon_selected)
	top.add_child(_weapon_option)

	root.add_child(UIStyle.separator())
	for slot in Loadout.SLOTS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.mouse_entered.connect(func() -> void: _show_attachment_desc(str(slot)))
		root.add_child(row)
		var label := UIStyle.make_label(str(slot).capitalize(), 12, UIStyle.DIM)
		label.custom_minimum_size = Vector2(80, 0)
		row.add_child(label)
		var opt := OptionButton.new()
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		opt.item_selected.connect(func(idx: int) -> void: _on_attachment_selected(str(slot), idx))
		row.add_child(opt)
		_attach_options[slot] = opt
	# Description of the row last hovered or edited, directly under the five rows.
	_attach_desc = UIStyle.make_label("", 11, UIStyle.DIM)
	_attach_desc.clip_text = true
	root.add_child(_attach_desc)

	root.add_child(UIStyle.separator())
	_stats_label = UIStyle.make_label("", 13, UIStyle.TEXT)
	_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_stats_label)


func refresh() -> void:
	if loadout == null:
		return
	# Opening the section always starts on the primary, so the rows and the readout agree.
	_editing_secondary = false
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_update_stats()


## The tab also decides which weapon the five rows and the readout speak about, so both
## are rebuilt together rather than drifting apart.
func set_editing_secondary(value: bool) -> void:
	if loadout == null or _editing_secondary == value:
		return
	_editing_secondary = value
	_update_weapon_tabs()
	_rebuild_weapon_list()
	_rebuild_attachments()
	_update_stats()
	changed.emit()
	Audio.play_ui("ui_click")


func _update_weapon_tabs() -> void:
	if _primary_tab == null or _secondary_tab == null:
		return
	UIStyle.style_button(_primary_tab, not _editing_secondary, 10)
	UIStyle.style_button(_secondary_tab, _editing_secondary, 10)
	_primary_tab.add_theme_font_size_override("font_size", 12)
	_secondary_tab.add_theme_font_size_override("font_size", 12)


func _weapon_ids() -> Array:
	if loadout == null:
		return []
	if _editing_secondary:
		return Db.secondaries_for_class(loadout.class_id)
	return Db.weapons_for_class(loadout.class_id)


func _editing_weapon_id() -> String:
	if loadout == null:
		return ""
	return loadout.weapon_id_for(_editing_secondary)


func _editing_dict() -> Dictionary:
	if loadout == null:
		return {}
	return loadout.attachments_for(_editing_secondary)


func _rebuild_weapon_list() -> void:
	_weapon_option.clear()
	var ids := _weapon_ids()
	for i in ids.size():
		var def: WeaponDef = Db.weapons.get(str(ids[i]), null)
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
	changed.emit()
	Audio.play_ui("ui_click")


func _rebuild_attachments() -> void:
	var dict := _editing_dict()
	for slot in Loadout.SLOTS:
		var opt: OptionButton = _attach_options[slot]
		opt.clear()
		opt.add_item("None", 0)
		var list := Db.attachments_for(_editing_weapon_id(), str(slot))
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
			first = str(slot)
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
		changed.emit()
		return
	var list := Db.attachments_for(_editing_weapon_id(), slot)
	if index - 1 < list.size():
		dict[slot] = (list[index - 1] as AttachmentDef).id
	_show_attachment_desc(slot)
	_update_stats()
	changed.emit()
	Audio.play_ui("ui_click")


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
