extends Control
## Between-round loadout. The hub shows the whole kit at a glance — class, both
## abilities, ultimate, passive and both weapons — and each section opens its own screen
## that replaces the hub rather than crowding it: class, abilities, weapon
## customisation. The header, the deploy button and the open-slot warning stay on every
## page, so deploying is never more than one click away.

## Page ids, used as the keys of `_pages` and in `_show_page()`.
const PAGE_MAIN := "main"
const PAGE_CLASS := "class"
const PAGE_ABILITIES := "abilities"
const PAGE_WEAPONS := "weapons"

const PAGE_TITLES := {
	PAGE_MAIN: "LOADOUT",
	PAGE_CLASS: "SELECT CLASS",
	PAGE_ABILITIES: "ABILITIES",
	PAGE_WEAPONS: "WEAPON CUSTOMISATION",
}

const PAGE_SUBTITLES := {
	PAGE_MAIN: "One life per round. Pick the kit you want to lose it with.",
	PAGE_CLASS: "The class is the squad role you take. Bots fill the ones you leave open.",
	PAGE_ABILITIES: "Two of the class's four abilities. A third pick makes room for itself.",
	PAGE_WEAPONS: "A primary and a secondary, each with its own five attachment slots.",
}

## The passives are a fixed list rather than content data, so their labels live here.
const PASSIVE_LABELS := [
	"Reloader  (-15% reload)",
	"Quickdraw  (-20% ADS time)",
	"Ghost  (-35% footstep noise)",
]

var loadout: Loadout

var _page_host: Control
var _pages: Dictionary = {}
var _page: String = PAGE_MAIN
## The game phase seen last frame, so entering LOADOUT can be told from staying in it.
var _phase: int = -1
var _header: Label
var _subtitle: Label
var _back: Button
var _round_line: String = ""

# --- hub -------------------------------------------------------------------
var _class_summary: Label
var _role_line: Label
var _abilities_summary: Label
var _weapons_summary: Label
var _class_action: Button
var _abilities_action: Button
var _weapons_action: Button
var _ultimate_option: OptionButton
var _ultimate_desc: Label
var _passive_option: OptionButton

# --- section screens -------------------------------------------------------
var _main_page: Control
var _class_page: Control
var _abilities_page: Control
var _weapons_page: Control

# --- footer ----------------------------------------------------------------
var _deploy: Button
var _ability_hint: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	visible = false


## Every loadout phase opens on the hub: the first round of a match, the next round, and
## a new match after leaving one. Each of those is a LOADOUT entry, and the draft is
## rebound to the kit the match is actually carrying, so a pick that was never deployed
## does not come back with the next round. Pausing is not a phase change, so a section
## that was open — and the edits in it — survive a trip through the pause menu.
func _process(_delta: float) -> void:
	if Game.phase == Game.Phase.LOADOUT and _phase != Game.Phase.LOADOUT:
		refresh()
	_phase = Game.phase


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
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)

	# --- header: the page title, the round, and the way back -----------------
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 12)
	root.add_child(header_row)
	_header = UIStyle.make_label("LOADOUT", 24, UIStyle.ACCENT)
	_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_child(_header)
	_back = UIStyle.make_button("BACK  [BACKSPACE]", false, 10)
	_back.add_theme_font_size_override("font_size", 12)
	_back.custom_minimum_size = Vector2(UIStyle.text_width("BACK  [BACKSPACE]", 12) + 28.0, 30)
	_back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_back.pressed.connect(func() -> void: _show_page(PAGE_MAIN))
	_back.visible = false
	header_row.add_child(_back)
	_subtitle = UIStyle.make_wrapped_label("", 12, UIStyle.DIM)
	root.add_child(_subtitle)
	root.add_child(UIStyle.separator())

	# --- the page that is showing -------------------------------------------
	_page_host = Control.new()
	_page_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_page_host)

	_main_page = _build_main_page()
	_class_page = load("res://ui/loadout_class_page.gd").new()
	_abilities_page = load("res://ui/loadout_abilities_page.gd").new()
	_weapons_page = load("res://ui/loadout_weapons_page.gd").new()
	_pages = {
		PAGE_MAIN: _main_page,
		PAGE_CLASS: _class_page,
		PAGE_ABILITIES: _abilities_page,
		PAGE_WEAPONS: _weapons_page,
	}
	for key in _pages:
		var page: Control = _pages[key]
		page.visible = false
		_page_host.add_child(page)
	_class_page.class_picked.connect(_select_class)
	_abilities_page.changed.connect(_on_page_changed)
	_weapons_page.changed.connect(_on_page_changed)

	# --- footer: deploy and what is stopping it ------------------------------
	root.add_child(UIStyle.separator())
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	root.add_child(footer)
	_deploy = UIStyle.make_button("DEPLOY  [ENTER]", true)
	_deploy.custom_minimum_size = Vector2(220, 44)
	_deploy.pressed.connect(_deploy_pressed)
	footer.add_child(_deploy)
	var notes := VBoxContainer.new()
	notes.add_theme_constant_override("separation", 2)
	notes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notes.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(notes)
	# Says what is missing when a slot is open, because Deploy is disabled until both are
	# filled and a greyed button on its own does not explain itself.
	_ability_hint = UIStyle.make_label("", 11, UIStyle.WARN)
	_ability_hint.visible = false
	notes.add_child(_ability_hint)
	notes.add_child(UIStyle.make_wrapped_label("Bots fill any empty slot. A player who joins mid-round spectates until the next round.", 12, UIStyle.DIM))


## The hub: one card per section with the live pick on it. Every card comes from
## `_add_hub_card`, so a fifth section later is a single call and it inherits the layout.
func _build_main_page() -> Control:
	var page := Control.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var cols := HBoxContainer.new()
	cols.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cols.add_theme_constant_override("separation", 20)
	page.add_child(cols)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(520, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 10)
	cols.add_child(left)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 10)
	cols.add_child(right)

	# The class *is* the squad role: the second line is how a player knows which job they
	# are taking and that the bots will cover the ones they leave open.
	var class_card := _add_hub_card(left, "OPERATOR CLASS", 2, "CHANGE CLASS", func() -> void: _show_page(PAGE_CLASS))
	_class_summary = class_card["lines"][0]
	_role_line = class_card["lines"][1]
	_role_line.add_theme_color_override("font_color", UIStyle.ACCENT)
	_class_action = class_card["button"]

	var abilities_card := _add_hub_card(left, "ABILITIES", 1, "EDIT ABILITIES", func() -> void: _show_page(PAGE_ABILITIES))
	abilities_card["card"].size_flags_vertical = Control.SIZE_EXPAND_FILL
	_abilities_summary = abilities_card["lines"][0]
	_abilities_action = abilities_card["button"]

	var weapons_card := _add_hub_card(left, "WEAPONS", 1, "CUSTOMISE WEAPONS", func() -> void: _show_page(PAGE_WEAPONS))
	_weapons_summary = weapons_card["lines"][0]
	_weapons_action = weapons_card["button"]

	# Ultimate and passive are picked here, not behind a section: they are one choice
	# each, and the hub is where the kit is read.
	var ultimate_card := UIStyle.make_panel(0.75, false)
	right.add_child(ultimate_card)
	var ultimate_box := VBoxContainer.new()
	ultimate_box.add_theme_constant_override("separation", 6)
	ultimate_card.add_child(ultimate_box)
	ultimate_box.add_child(UIStyle.make_label("ULTIMATE  (pick 1)", 11, UIStyle.DIM))
	_ultimate_option = OptionButton.new()
	_ultimate_option.item_selected.connect(_on_ultimate_selected)
	ultimate_box.add_child(_ultimate_option)
	_ultimate_desc = UIStyle.make_wrapped_label("", 11, UIStyle.DIM)
	ultimate_box.add_child(_ultimate_desc)

	var passive_card := UIStyle.make_panel(0.75, false)
	right.add_child(passive_card)
	var passive_box := VBoxContainer.new()
	passive_box.add_theme_constant_override("separation", 6)
	passive_card.add_child(passive_box)
	passive_box.add_child(UIStyle.make_label("PASSIVE", 11, UIStyle.DIM))
	_passive_option = OptionButton.new()
	_passive_option.item_selected.connect(_on_passive_selected)
	passive_box.add_child(_passive_option)

	# Room for the sections that come later (unlocks, cosmetics, comms): the card holds
	# the space now so adding one will not re-lay-out the hub around it.
	var reserved := UIStyle.make_panel(0.5, false)
	reserved.custom_minimum_size = Vector2(0, 96)
	reserved.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(reserved)
	var reserved_box := VBoxContainer.new()
	reserved_box.add_theme_constant_override("separation", 4)
	reserved.add_child(reserved_box)
	reserved_box.add_child(UIStyle.make_label("MORE OPTIONS", 11, UIStyle.DIM))
	reserved_box.add_child(UIStyle.make_wrapped_label("Space reserved for later loadout sections.", 11, Color(0.4, 0.46, 0.52)))

	return page


## One hub card: a kicker, N lines of live summary and the button that opens the section.
## `lines[0]` is the main readout; any further lines are quieter detail.
func _add_hub_card(parent: Control, kicker: String, summary_lines: int, action_text: String, action: Callable) -> Dictionary:
	var card := UIStyle.make_panel(0.75, false)
	parent.add_child(card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)
	box.add_child(UIStyle.make_label(kicker, 11, UIStyle.DIM))
	var lines: Array = []
	for i in summary_lines:
		var line := UIStyle.make_wrapped_label("", 13 if i == 0 else 11, UIStyle.TEXT if i == 0 else UIStyle.DIM)
		box.add_child(line)
		lines.append(line)
	var row := HBoxContainer.new()
	box.add_child(row)
	var button := UIStyle.make_button(action_text, true, 10)
	button.add_theme_font_size_override("font_size", 12)
	button.custom_minimum_size = Vector2(UIStyle.text_width(action_text, 12) + 28.0, 30)
	button.pressed.connect(action)
	row.add_child(button)
	return {"card": card, "box": box, "lines": lines, "button": button}


func refresh() -> void:
	if Game.local_loadout == null:
		Game.local_loadout = Db.default_loadout("ranger")
	var sv := Game.mode.rounds_to_win if Game.mode != null else 4
	_round_line = "ROUND %d  ·  FIRST TO %d" % [maxi(1, Game.round_index + 1), sv]
	_bind_loadout(Game.local_loadout.duplicate_loadout())
	_show_page(PAGE_MAIN, false)


## Points the whole screen at one kit. The pages hold the same object, so an edit made on a
## section screen and the hub summary can never disagree; repainting them all here is also
## what makes a class switch show the kit that class was left with.
func _bind_loadout(lo: Loadout) -> void:
	loadout = lo
	loadout.sanitize()
	_class_page.loadout = loadout
	_abilities_page.loadout = loadout
	_weapons_page.loadout = loadout
	_rebuild_ultimate_list()
	_rebuild_passive_list()
	for key in _pages:
		var page: Control = _pages[key]
		if page.has_method("refresh"):
			page.refresh()
	_refresh_derived()


## Shows one page and hides the rest: the section screens replace the hub rather than
## opening over it. `click` is off for refreshes, which are not the player's doing.
func _show_page(page_name: String, click: bool = true) -> void:
	if not _pages.has(page_name):
		return
	_page = page_name
	for key in _pages:
		(_pages[key] as Control).visible = str(key) == page_name
	var current: Control = _pages[page_name]
	if page_name != PAGE_MAIN and current.has_method("refresh"):
		current.refresh()
	var title := str(PAGE_TITLES[page_name])
	_header.text = "%s  —  %s" % [title, _round_line] if _round_line != "" else title
	_subtitle.text = str(PAGE_SUBTITLES[page_name])
	_back.visible = page_name != PAGE_MAIN
	_refresh_derived()
	if click:
		Audio.play_ui("ui_click")


func _on_page_changed() -> void:
	_persist_draft()
	_refresh_derived()


## Everything the hub and the footer read off the loadout. Any page can change the kit,
## so this runs after every one of them.
func _refresh_derived() -> void:
	if loadout == null:
		return
	_refresh_hub()
	_apply_ability_state()


func _refresh_hub() -> void:
	if _class_summary == null:
		return
	var cls: ClassDef = Db.classes.get(loadout.class_id, null)
	var class_name_text := loadout.class_id.capitalize()
	if cls != null:
		class_name_text = cls.display_name
	_class_summary.text = "%s\n%d armour  ·  x%.2f speed" % [
		class_name_text.to_upper(),
		cls.armor if cls != null else 0,
		cls.speed_mult if cls != null else 1.0,
	]
	_update_role_line()

	var names: Array = []
	for gid in loadout.ability_ids:
		var g: GadgetDef = Db.gadget(str(gid))
		names.append(g.display_name if g != null else str(gid).capitalize())
	var open := 2 - loadout.ability_ids.size()
	if open > 0:
		_abilities_summary.text = "%s   ·   %d of 2 equipped — %s open" % [
			", ".join(PackedStringArray(names)) if not names.is_empty() else "nothing equipped",
			loadout.ability_ids.size(),
			"one slot" if open == 1 else "%d slots" % open,
		]
	else:
		_abilities_summary.text = "%s   ·   2 of 2 equipped" % ", ".join(PackedStringArray(names))

	var primary := loadout.computed(false)
	var secondary := loadout.computed(true)
	if primary == null or secondary == null:
		_weapons_summary.text = "No weapon equipped."
	else:
		_weapons_summary.text = "PRIMARY %s  ·  %d rnd\nSECONDARY %s  ·  %d rnd" % [
			primary.display_name.to_upper(), primary.mag_size,
			secondary.display_name.to_upper(), secondary.mag_size,
		]


## The class the player picks is the role they take; the bots fill the three it leaves
## open. Shown as one line so the pick is legible without opening the class screen.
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


## A class keeps its own kit. Leaving one writes the draft back under the class being left,
## so coming back to it later finds the same weapons, attachments, abilities, ultimate and
## passive instead of the class defaults; the class being opened brings what was saved for
## it, or its defaults the first time it is ever picked.
func _select_class(class_id: String) -> void:
	if loadout == null or not Db.classes.has(class_id):
		return
	if loadout.class_id != class_id:
		_persist_draft()
		_bind_loadout(Profile.loadout_for_class(class_id))
		_persist_draft()
	_show_page(PAGE_MAIN)


## Writes the draft back under its own class as the player changes it, so a kit survives a
## class switch, a relaunch and a crash before deploy. The profile is keyed by class, so no
## two classes ever write over each other; deploy saves the sanitised kit once more, which
## is what the next match actually carries.
func _persist_draft() -> void:
	if loadout == null:
		return
	Profile.save_loadout(loadout)


## Kept whole so an open slot always disables the same button, wherever the kit was edited.
func _apply_ability_state() -> void:
	if loadout == null:
		return
	var open := 2 - loadout.ability_ids.size()
	if _ability_hint != null:
		_ability_hint.visible = open > 0
		var word := "ability" if open == 1 else "abilities"
		_ability_hint.text = "Pick %d more %s to deploy." % [open, word]
	if _deploy != null:
		_deploy.disabled = loadout.ability_ids.size() != 2


func _rebuild_ultimate_list() -> void:
	if _ultimate_option == null or loadout == null:
		return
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
	if loadout == null:
		return
	var ids := Db.ultimates_for_class(loadout.class_id)
	if index < 0 or index >= ids.size():
		return
	loadout.ultimate_id = str(ids[index])
	_update_ultimate_desc()
	_persist_draft()
	Audio.play_ui("ui_click")


func _update_ultimate_desc() -> void:
	if _ultimate_desc == null or loadout == null:
		return
	var u: UltimateDef = Db.ultimate(loadout.ultimate_id)
	if u == null:
		_ultimate_desc.text = ""
		return
	var per_100 := int(round(u.charge_per_damage * 10000.0))
	_ultimate_desc.text = "%s\n%.0fs alone · +%d%% per 100 damage" % [u.description, u.charge_time, per_100]


func _rebuild_passive_list() -> void:
	if _passive_option == null or loadout == null:
		return
	if _passive_option.item_count != Loadout.PASSIVES.size():
		_passive_option.clear()
		for i in Loadout.PASSIVES.size():
			_passive_option.add_item(str(PASSIVE_LABELS[i]), i)
	_passive_option.select(maxi(0, Loadout.PASSIVES.find(loadout.passive)))


func _on_passive_selected(index: int) -> void:
	if loadout == null or index < 0 or index >= Loadout.PASSIVES.size():
		return
	loadout.passive = Loadout.PASSIVES[index]
	_persist_draft()
	_refresh_derived()
	Audio.play_ui("ui_click")


func _deploy_pressed() -> void:
	if Game.phase != Game.Phase.LOADOUT:
		return
	# Deploying with a slot open would let sanitize() pick the second ability for the
	# player, which is exactly the choice this screen exists to hand over. The Enter key
	# path lands here too, so the guard has to live in the handler, not on the button.
	if loadout == null or loadout.ability_ids.size() != 2:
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
		var key := (event as InputEventKey).keycode
		# Enter deploys from every page; Backspace walks back to the hub. Escape is left
		# alone so it still opens the pause menu as it always has.
		if key == KEY_ENTER or key == KEY_KP_ENTER:
			_deploy_pressed()
			get_viewport().set_input_as_handled()
		elif key == KEY_BACKSPACE and _page != PAGE_MAIN:
			_show_page(PAGE_MAIN)
			get_viewport().set_input_as_handled()
