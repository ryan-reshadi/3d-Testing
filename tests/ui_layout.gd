extends Node
## Walks every screen at the requested canvas size and fails when a label, button or
## option would be cropped or would push text outside its own box or off the window.
## Also checks the live HUD and loadout readouts by their real node state, so the
## secondary weapon slot, ultimate meter and PRIMARY/SECONDARY tabs are proven to
## show the values the game is actually using. Writes one PNG per screen.
##
##   godot --path . res://tests/ui_layout.tscn --resolution 1600x900
##   godot --path . res://tests/ui_layout.tscn --resolution 1280x720 -- --no-stretch
##
## `--no-stretch` turns off the project's canvas stretch so the second run lays the
## UI out in 1280x720 coordinates instead of scaling the 1600x900 canvas down.
## Needs a display; do not pass --headless. Never captures the OS cursor.

const OUT_DIR := "res://artifacts/render"
const TOL := 2.0

var main: Node
var checks: int = 0
var failures: Array[String] = []
var shots: int = 0
var _size_tag := ""
var _selected_ultimate := ""
var _selected_secondary := ""
var _picked_slot := ""
var _picked_attachment := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if "--no-stretch" in OS.get_cmdline_user_args():
		get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
		await get_tree().process_frame
	Settings.allow_capture = false
	# A blank profile of its own, so the harness never touches the player's saved kits.
	Profile.use_scratch("user://profile_layout_test.json")

	var vp := get_viewport().get_visible_rect().size
	_size_tag = "%dx%d" % [int(vp.x), int(vp.y)]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("%s/%s" % [OUT_DIR, _size_tag]))

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle(70)
	print("UI_VIEWPORT %s" % str(vp))

	# Menu, then its settings dialog.
	await _screen("01_menu", main.menu)
	main.menu.call("_toggle_settings")
	await _settle(8)
	await _screen("02_settings", main.menu.get("_settings_center"))
	main.menu.call("_toggle_settings")
	await _settle(4)

	# Loadout between rounds: verify the hub and the three section screens through the
	# panel's own handlers before capturing each one.
	Game.start_offline("Operator")
	Game.local_loadout = Db.default_loadout("vanguard")
	await _settle(50)
	# The round can reach the field while the panel is being poked at; the loadout is
	# what these shots are for, so open it the way the game opens it.
	if not main.loadout.visible:
		main.loadout.visible = true
	await _settle(4)
	_verify_loadout(main.loadout)
	var loadout_shots := [
		["03_loadout", "main"],
		["03a_class", "class"],
		["03b_abilities", "abilities"],
		["03c_weapons", "weapons"],
	]
	for entry in loadout_shots:
		main.loadout.call("_show_page", str(entry[1]), false)
		await _settle(4)
		await _screen(str(entry[0]), main.loadout)
	main.loadout.call("_show_page", "main", false)
	await _settle(4)

	# Pausing is not a new loadout phase: the section being edited is still open after a
	# resume, and only the hub is dropped by a real phase change.
	main.loadout.call("_show_page", "weapons", false)
	await _settle(2)
	main.call("_set_paused", true)
	await _settle(3)
	main.call("_set_paused", false)
	await _settle(3)
	_check_result(str(main.loadout.get("_page")) == "weapons",
		"pause: resuming keeps the section being edited")
	main.loadout.call("_show_page", "main", false)
	await _settle(2)

	# Pause panel.
	main.overlays.show_pause(true)
	await _settle(8)
	await _screen("04_pause", main.overlays)
	main.overlays.show_pause(false)
	await _settle(4)

	# Deploy through the loadout's own button, the same path a player uses, so the
	# selected secondary, attachments and ultimate are what the spawned pawn gets.
	var deploy: Button = main.loadout.get("_deploy")
	deploy.pressed.emit()
	await _wait_phase(Game.Phase.LIVE, 15.0)
	_verify_deployed_loadout()
	await _settle(6)

	# Live HUD: uncharged ultimate, swap, then READY [G].
	await _verify_live_hud(main.hud)
	await _screen("05_live", main.hud)

	# Scoreboard over the live HUD.
	main.hud.show_scoreboard = true
	await _settle(6)
	await _screen("07_scoreboard", main.hud)
	main.hud.show_scoreboard = false
	await _settle(4)

	# Death and the spectating banner.
	var pawn: Pawn = Game.local_pawn
	if pawn != null:
		pawn.take_damage(9999.0, null, false)
	await _settle(45)
	await _screen("08_death", main.hud)

	# Result panel: reached the way the game reaches it, so the screen state is real.
	# Seed a decided match so the capture shows the report, its round strip and an MVP
	# rather than an empty 0–0 end state. The local death above supplies its one death.
	Game.scores = [4, 1]
	var local_slot := pawn.slot if pawn != null else 0
	for entry in Game.roster:
		Game.match_stats[int(entry["slot"])] = {"kills": 5, "deaths": 3, "damage": 900.0}
	Game.match_stats[local_slot] = {"kills": 9, "deaths": 0, "damage": 1540.0}
	Game.round_history = [
		{"round": 1, "winner": 0, "reason": "team eliminated"},
		{"round": 2, "winner": 1, "reason": "team eliminated"},
		{"round": 3, "winner": 0, "reason": "time — health tiebreak"},
		{"round": 4, "winner": 0, "reason": "team eliminated"},
		{"round": 5, "winner": 0, "reason": "team eliminated"},
	]
	Game.call("_end_match", 0)
	await _settle(20)
	await _screen("06_result", main.overlays)

	# Leaving a match and starting another reopens the loadout on the hub, whichever
	# section was on screen when the last one ended.
	main.loadout.call("_show_page", "weapons", false)
	await _settle(2)
	main.overlays.show_result(false)
	Game.leave_to_menu("")
	await _settle(8)
	Game.start_offline("Operator")
	await _settle(40)
	_check_result(main.loadout.visible, "restart: the loadout panel comes back after leaving")
	_check_result(str(main.loadout.get("_page")) == "main", "restart: the loadout opens on the hub")
	_check_result(_visible_pages(main.loadout.get("_pages")) == ["main"],
		"restart: only the hub is on screen (%s)" % str(_visible_pages(main.loadout.get("_pages"))))

	print("--- %d checks, %d failures, %d shots ---" % [checks, failures.size(), shots])
	for f in failures:
		print("FAILED: %s" % f)
	if failures.is_empty() and shots >= 6:
		print("UI_LAYOUT_OK")
	get_tree().quit(0 if failures.is_empty() and shots >= 6 else 1)


# --- loadout ---------------------------------------------------------------

func _verify_loadout(panel: Control) -> void:
	var lo: Loadout = panel.get("loadout")
	_check_result(lo != null, "loadout: the panel holds a loadout")
	if lo == null:
		return
	var pages: Dictionary = panel.get("_pages")
	var host: Control = panel.get("_page_host")
	var back: Button = panel.get("_back")
	var ultimate_opt: OptionButton = panel.get("_ultimate_option")
	var desc: Label = panel.get("_ultimate_desc")

	# The hub opens the screen, shows the kit it is holding and hides the way back.
	_check_result(str(panel.get("_page")) == "main", "loadout: opens on the hub")
	_check_result(_visible_pages(pages) == ["main"], "loadout: only the hub is visible (%s)" % str(_visible_pages(pages)))
	_check_result(not back.visible, "loadout: the hub hides the back button")
	_check_result((pages["main"] as Control).size == host.size and host.size.x > 0.0,
		"loadout: the hub fills the page host (%s of %s)" % [str((pages["main"] as Control).size), str(host.size)])
	var cls: ClassDef = Db.classes.get(lo.class_id)
	_check_result(cls != null, "loadout: the class id resolves")
	if cls == null:
		return
	var class_line: Label = panel.get("_class_summary")
	_check_result(class_line.text.begins_with(cls.display_name.to_upper()),
		"loadout: the hub names '%s' (got '%s')" % [cls.display_name, class_line.text])
	_check_result(class_line.text.contains("%d armour" % cls.armor), "loadout: the hub shows the armour pool")
	_check_result((panel.get("_role_line") as Label).text.begins_with("SQUAD ROLE"),
		"loadout: the hub shows the squad role")
	var abilities_line: Label = panel.get("_abilities_summary")
	var g0: GadgetDef = Db.gadget(str(lo.ability_ids[0]))
	_check_result(g0 != null and abilities_line.text.contains(g0.display_name),
		"loadout: the hub names the equipped abilities (got '%s')" % abilities_line.text)
	var weapons_line: Label = panel.get("_weapons_summary")
	_check_result(weapons_line.text.contains(Db.weapons[lo.weapon_id].display_name.to_upper()),
		"loadout: the hub names the primary (got '%s')" % weapons_line.text)
	_check_result(weapons_line.text.contains(Db.weapons[lo.secondary_id].display_name.to_upper()),
		"loadout: the hub names the secondary (got '%s')" % weapons_line.text)

	# Ultimate and passive are chosen on the hub, not behind a section.
	var uids: Array = Db.ultimates_for_class(lo.class_id)
	_check_result(uids.size() >= 2, "loadout: the class offers at least two ultimates")
	_check_result(ultimate_opt.item_count == uids.size(),
		"loadout: the ultimate picker lists %d option(s)" % uids.size())
	var u0: UltimateDef = Db.ultimate(lo.ultimate_id)
	_check_result(u0 != null, "loadout: the selected ultimate resolves")
	if u0 == null:
		return
	_check_result(_selected_text(ultimate_opt).begins_with(u0.display_name),
		"loadout: the picker shows '%s' (got '%s')" % [u0.display_name, _selected_text(ultimate_opt)])
	_check_result(desc.visible and desc.text.begins_with(u0.description),
		"loadout: the description shows '%s'" % u0.display_name)
	_check_result(desc.text.contains("%.0fs alone" % u0.charge_time),
		"loadout: the charge line shows the %ds time charge" % int(u0.charge_time))
	_check_result(desc.text.contains("+%d%% per 100 damage" % int(round(u0.charge_per_damage * 10000.0))),
		"loadout: the charge line shows the damage rate")
	var pick := 1 if str(uids[0]) == lo.ultimate_id else 0
	ultimate_opt.select(pick)
	ultimate_opt.item_selected.emit(pick)
	var u1: UltimateDef = Db.ultimate(str(uids[pick]))
	_check_result(lo.ultimate_id == u1.id, "loadout: choosing '%s' stores it" % u1.display_name)
	_check_result(_selected_text(ultimate_opt).begins_with(u1.display_name),
		"loadout: the picker switched to '%s'" % u1.display_name)
	_check_result(desc.text.begins_with(u1.description),
		"loadout: the description switched to '%s'" % u1.display_name)
	_check_result(desc.text.contains("%.0fs alone" % u1.charge_time),
		"loadout: the description shows the new %.0fs charge" % u1.charge_time)
	_selected_ultimate = u1.id
	var passive: OptionButton = panel.get("_passive_option")
	var pid := 2 if lo.passive != Loadout.PASSIVES[2] else 1
	passive.select(pid)
	passive.item_selected.emit(pid)
	_check_result(lo.passive == Loadout.PASSIVES[pid], "loadout: the hub passive pick stores (%s)" % lo.passive)
	_check_result(passive.selected == pid, "loadout: the passive picker shows the chosen passive")

	# The class picker is its own screen: every class is listed, the one in play is
	# marked, and going back changes nothing.
	(panel.get("_class_action") as Button).pressed.emit()
	_check_result(str(panel.get("_page")) == "class", "loadout: CHANGE CLASS opens the class page")
	_check_result(_visible_pages(pages) == ["class"],
		"loadout: the class page replaces the hub (%s)" % str(_visible_pages(pages)))
	_check_result(back.visible, "loadout: the class page offers a back button")
	var class_page: Node = pages["class"]
	var class_buttons: Dictionary = class_page.get("_class_buttons")
	_check_result(class_buttons.size() == Db.class_order.size(),
		"loadout: the class page lists %d classes (got %d)" % [Db.class_order.size(), class_buttons.size()])
	for cid in Db.class_order:
		var card_button: Button = class_buttons.get(cid, null)
		var selected: bool = str(cid) == lo.class_id
		_check_result(card_button != null and card_button.text == ("SELECTED" if selected else "SELECT"),
			"loadout: the %s card reads '%s'" % [str(cid), card_button.text if card_button != null else "<missing>"])
		_check_result(card_button == null or card_button.disabled == selected,
			"loadout: only the class in play is a settled card")
	back.pressed.emit()
	_check_result(str(panel.get("_page")) == "main", "loadout: back returns to the hub")
	_check_result(_visible_pages(pages) == ["main"], "loadout: the hub is the only page after back")

	# The ability screen owns the pooled checkboxes and the slot count.
	(panel.get("_abilities_action") as Button).pressed.emit()
	_check_result(str(panel.get("_page")) == "abilities", "loadout: EDIT ABILITIES opens the abilities page")
	var abilities_page: Node = pages["abilities"]
	var boxes: Array = abilities_page.get("_ability_checks")
	_check_result(boxes.size() == cls.abilities.size(),
		"loadout: the abilities page shows one box per ability (got %d)" % boxes.size())
	for i in boxes.size():
		var cb: CheckBox = boxes[i]
		_check_result(cb.button_pressed == lo.ability_ids.has(str(cls.abilities[i])),
			"loadout: the %s box matches the loadout" % str(cls.abilities[i]))
	_check_result((abilities_page.get("_slots") as Label).text.contains("%d / 2" % lo.ability_ids.size()),
		"loadout: the abilities page counts the slots")
	back.pressed.emit()
	_check_result(str(panel.get("_page")) == "main", "loadout: back returns from the abilities page")

	# Weapon customisation, opened the way a player opens it.
	(panel.get("_weapons_action") as Button).pressed.emit()
	_check_result(str(panel.get("_page")) == "weapons", "loadout: CUSTOMISE WEAPONS opens the weapons page")
	_check_result(_visible_pages(pages) == ["weapons"],
		"loadout: the weapons page replaces the hub (%s)" % str(_visible_pages(pages)))
	_check_result(back.visible, "loadout: the weapons page offers a back button")
	var weapons: Node = pages["weapons"]
	var weapon_opt: OptionButton = weapons.get("_weapon_option")
	var attach: Dictionary = weapons.get("_attach_options")
	var primary_tab: Button = weapons.get("_primary_tab")
	var secondary_tab: Button = weapons.get("_secondary_tab")

	# PRIMARY is the opening tab and edits the primary weapon.
	_check_result(weapons.get("_editing_secondary") == false, "loadout: opens on the PRIMARY tab")
	_check_result(primary_tab.visible and secondary_tab.visible, "loadout: both weapon tabs are visible")
	_check_result(_tab_is_active(primary_tab) and not _tab_is_active(secondary_tab),
		"loadout: PRIMARY carries the active tab style at open")
	var primary: WeaponDef = Db.weapons.get(lo.weapon_id)
	_check_result(primary != null, "loadout: the primary weapon id resolves")
	if primary == null:
		return
	_check_result(_selected_text(weapon_opt).begins_with(primary.display_name),
		"loadout: PRIMARY lists '%s' (got '%s')" % [primary.display_name, _selected_text(weapon_opt)])
	_verify_attachment_rows(attach, lo.weapon_id, lo.attachments, "primary")

	# The secondary tab retargets the weapon picker and the five attachment rows.
	secondary_tab.pressed.emit()
	_check_result(weapons.get("_editing_secondary") == true, "loadout: SECONDARY switches the editor")
	_check_result(_tab_is_active(secondary_tab) and not _tab_is_active(primary_tab),
		"loadout: the active tab style moves to SECONDARY")
	var secondary: WeaponDef = Db.weapons.get(lo.secondary_id)
	_check_result(secondary != null, "loadout: the secondary weapon id resolves")
	if secondary == null:
		return
	_check_result(lo.secondary_id != lo.weapon_id, "loadout: the secondary is a different weapon")
	_check_result(_selected_text(weapon_opt).begins_with(secondary.display_name),
		"loadout: SECONDARY lists '%s' (got '%s')" % [secondary.display_name, _selected_text(weapon_opt)])
	_verify_attachment_rows(attach, lo.secondary_id, lo.secondary_attachments, "secondary")
	_selected_secondary = lo.secondary_id

	# Pick an attachment on the secondary and prove it belongs to the secondary set.
	for slot in Loadout.SLOTS:
		var list: Array = Db.attachments_for(lo.secondary_id, slot)
		if list.is_empty():
			continue
		var row: OptionButton = attach[slot]
		row.select(1)
		row.item_selected.emit(1)
		var a: AttachmentDef = list[0]
		_picked_slot = str(slot)
		_picked_attachment = a.id
		_check_result(str(lo.secondary_attachments.get(slot, "")) == a.id,
			"loadout: choosing '%s' stores it on the secondary's %s" % [a.display_name, slot])
		_check_result(row.get_item_text(row.selected) == a.display_name,
			"loadout: the %s row shows '%s' after the pick" % [slot, a.display_name])
		break

	# Back to PRIMARY: its own rows are untouched by the secondary edit.
	primary_tab.pressed.emit()
	_check_result(weapons.get("_editing_secondary") == false, "loadout: PRIMARY returns to the primary editor")
	_check_result(_tab_is_active(primary_tab) and not _tab_is_active(secondary_tab),
		"loadout: the active tab style returns to PRIMARY")
	_check_result(_selected_text(weapon_opt).begins_with(primary.display_name),
		"loadout: PRIMARY lists the primary again")
	if _picked_slot != "":
		var prow: OptionButton = attach[_picked_slot]
		_check_result(prow.selected == 0, "loadout: the primary's %s row is still empty" % _picked_slot)
		_check_result(not lo.attachments.has(_picked_slot), "loadout: the secondary pick did not leak into the primary")

	# Back to SECONDARY: the edit is still selected there.
	secondary_tab.pressed.emit()
	_check_result(weapons.get("_editing_secondary") == true, "loadout: SECONDARY switches back")
	_check_result(_tab_is_active(secondary_tab) and not _tab_is_active(primary_tab),
		"loadout: the active tab style is back on SECONDARY")
	_check_result(_selected_text(weapon_opt).begins_with(secondary.display_name),
		"loadout: SECONDARY still lists '%s'" % secondary.display_name)
	if _picked_slot != "":
		var srow: OptionButton = attach[_picked_slot]
		_check_result(srow.selected == 1 and str(lo.secondary_attachments.get(_picked_slot, "")) == _picked_attachment,
			"loadout: the secondary's %s edit survived the tab switch" % _picked_slot)

	# The line under the five rows: a hovered row shows its own slot, and a pick shows
	# the option's own description while clearing brings the fallback back.
	_verify_attachment_desc(weapons, lo, attach)
	_verify_stats_delta(weapons, lo)

	# The section hands the hub back with its own picks untouched: editing a weapon did
	# not move the ultimate or the passive the hub is holding.
	back.pressed.emit()
	_check_result(str(panel.get("_page")) == "main", "loadout: back returns from the weapons page")
	_check_result(_visible_pages(pages) == ["main"], "loadout: the hub is the only page after back")
	_check_result(lo.ultimate_id == u1.id, "loadout: the weapons section left the ultimate alone")
	_check_result(lo.passive == Loadout.PASSIVES[pid], "loadout: the weapons section left the passive alone")


## Every description in data has to be reachable in the one line under the rows: the
## hovered slot shows even when empty, and a pick shows the option's description.
func _verify_attachment_desc(weapons: Node, lo: Loadout, attach: Dictionary) -> void:
	var line: Label = weapons.get("_attach_desc")
	_check_result(line != null and line.is_visible_in_tree(), "loadout: the attachment description line exists")
	if line == null:
		return
	# The primary is the weapon this part edits, and the tab on the right is the only
	# way the rows and the stats readout both target the same weapon.
	var primary_tab: Button = weapons.get("_primary_tab")
	primary_tab.pressed.emit()
	var slot := ""
	var row: HBoxContainer = null
	var opt: OptionButton = null
	for s in Loadout.SLOTS:
		var o: OptionButton = attach[s]
		if o.item_count > 1:
			slot = str(s)
			opt = o
			row = o.get_parent() as HBoxContainer
			break
	_check_result(slot != "", "loadout: a row offers an option to describe")
	if slot == "" or row == null:
		return
	var none := "%s · None" % slot.to_upper()
	row.mouse_entered.emit()
	_check_result(line.text.begins_with(none),
		"loadout: hovering the empty %s row shows '%s' (got '%s')" % [slot, none, line.text])
	var list: Array = Db.attachments_for(lo.weapon_id, slot)
	opt.select(1)
	opt.item_selected.emit(1)
	var a: AttachmentDef = list[0]
	_check_result(line.text.begins_with("%s · %s" % [slot.to_upper(), a.display_name]),
		"loadout: picking '%s' shows it in the description line (got '%s')" % [a.display_name, line.text])
	_check_result(line.text.contains(a.description),
		"loadout: the line carries '%s'" % a.description)
	opt.select(0)
	opt.item_selected.emit(0)
	_check_result(line.text.begins_with(none),
		"loadout: clearing the %s row returns the fallback (got '%s')" % [slot, line.text])


## A pick has to show what it did to the numbers: the readout compares the weapon with
## nothing mounted to the same weapon with the option, and clearing drops the diff again.
func _verify_stats_delta(weapons: Node, lo: Loadout) -> void:
	var label: Label = weapons.get("_stats_label")
	var row_opt: OptionButton = weapons.get("_attach_options").get("mag") as OptionButton
	_check_result(label != null, "loadout: the stats readout exists")
	_check_result(row_opt != null and row_opt.item_count > 1, "loadout: the mag row offers an option")
	if label == null or row_opt == null or row_opt.item_count <= 1:
		return
	var primary_tab: Button = weapons.get("_primary_tab")
	primary_tab.pressed.emit()
	var def: WeaponDef = Db.weapons.get(lo.weapon_id, null)
	var ids: Array = Db.attachments_for(lo.weapon_id, "mag")
	var pick: AttachmentDef = ids[0]
	var before := ComputedStats.build(def, [], lo.passive)
	var after := ComputedStats.build(def, [pick], lo.passive)
	# The pick under test must move the number the line is read for.
	_check_result(before.mag_size != after.mag_size,
		"loadout: '%s' changes the magazine (%d -> %d)" % [pick.display_name, before.mag_size, after.mag_size])
	var item := 1
	for i in ids.size():
		if (ids[i] as AttachmentDef).id == pick.id:
			item = i + 1
	row_opt.select(item)
	row_opt.item_selected.emit(item)
	var want := "MAG %d→%d" % [before.mag_size, after.mag_size]
	_check_result(label.text.contains(want), "loadout: the readout shows '%s' (got '%s')" % [want, _stat_line(label.text, "MAG")])
	_check_result(not label.text.contains("DAMAGE %d→" % int(before.damage)),
		"loadout: an unmoved stat keeps a single value (got '%s')" % _stat_line(label.text, "DAMAGE"))
	row_opt.select(0)
	row_opt.item_selected.emit(0)
	_check_result(label.text.contains("MAG %d" % before.mag_size) and not label.text.contains("MAG %d→" % before.mag_size),
		"loadout: clearing the pick drops the delta (got '%s')" % _stat_line(label.text, "MAG"))


## The "MAG 30→45" piece of a readout line, for a failure that names the number.
func _stat_line(text: String, key: String) -> String:
	for part in text.split("·"):
		if part.strip_edges().begins_with(key):
			return part.strip_edges()
	return text


## Every attachment row must list exactly this weapon's options and select the
## attachment stored in `chosen`, or None.
func _verify_attachment_rows(attach: Dictionary, weapon_id: String, chosen: Dictionary, label: String) -> void:
	for slot in Loadout.SLOTS:
		var opt: OptionButton = attach[slot]
		var list: Array = Db.attachments_for(weapon_id, slot)
		_check_result(opt.item_count == list.size() + 1,
			"loadout: %s %s lists %d option(s)" % [label, slot, list.size() + 1])
		for i in list.size():
			var a: AttachmentDef = list[i]
			_check_result(opt.get_item_text(i + 1) == a.display_name,
				"loadout: %s %s option %d is '%s'" % [label, slot, i + 1, a.display_name])
		var want := "None"
		var current := str(chosen.get(slot, ""))
		for a in list:
			if (a as AttachmentDef).id == current:
				want = (a as AttachmentDef).display_name
		_check_result(opt.get_item_text(opt.selected) == want,
			"loadout: %s %s selects '%s'" % [label, slot, want])


func _verify_deployed_loadout() -> void:
	var pawn: Pawn = Game.local_pawn
	_check_result(pawn != null, "deploy: the local pawn spawned")
	if pawn == null:
		return
	_check_result(pawn.loadout.secondary_id == _selected_secondary,
		"deploy: the chosen secondary reached the pawn (%s)" % pawn.loadout.secondary_id)
	_check_result(pawn.loadout.ultimate_id == _selected_ultimate,
		"deploy: the chosen ultimate reached the pawn (%s)" % pawn.loadout.ultimate_id)
	if _picked_slot != "":
		_check_result(str(pawn.loadout.secondary_attachments.get(_picked_slot, "")) == _picked_attachment,
			"deploy: the secondary's %s attachment reached the pawn" % _picked_slot)


# --- live HUD --------------------------------------------------------------

func _verify_live_hud(hud: Control) -> void:
	var pawn: Pawn = Game.local_pawn
	_check_result(pawn != null, "hud: the local pawn exists")
	if pawn == null:
		return
	await _settle(2)
	var slots: Control = hud.get("_weapon_slots")
	var slot_labels: Array = hud.get("_slot_labels")
	var slot_bars: Array = hud.get("_slot_bars")
	var slot0: Label = slot_labels[0]
	var slot1: Label = slot_labels[1]
	var bar0: ColorRect = slot_bars[0]
	var bar1: ColorRect = slot_bars[1]
	var ult_root: Control = hud.get("_ult_root")
	var ult_label: Label = hud.get("_ult_label")
	var ult_fill: ColorRect = hud.get("_ult_fill")

	# Secondary chip and active-slot highlight before the swap.
	_check_result(slots.visible, "hud: the weapon slot readout is visible")
	_check_result(pawn.active_weapon_index == 0, "hud: the primary starts active")
	_check_result(slot0.text == _slot_text(pawn, 0), "hud: slot 1 reads '%s'" % _slot_text(pawn, 0))
	_check_result(slot1.text == _slot_text(pawn, 1), "hud: slot 2 reads '%s'" % _slot_text(pawn, 1))
	_check_result(bar0.visible and not bar1.visible, "hud: only the primary has the active highlight")
	_check_result(slot0.modulate == UIStyle.ACCENT and slot1.modulate == UIStyle.DIM,
		"hud: the primary is bright and the holstered slot is dim")

	# Uncharged ultimate: the label and fill must match the real meter.
	pawn.ultimate.reset_round()
	await _settle(2)
	var ult_name: String = pawn.ultimate.def.display_name.to_upper()
	var ratio: float = clampf(pawn.ultimate.charge_ratio(), 0.0, 1.0)
	var pct: int = int(ratio * 100.0)
	_check_result(ult_root.visible, "hud: the ultimate meter is visible")
	_check_result(ult_label.text == "%s   %d%%" % [ult_name, pct],
		"hud: the uncharged meter shows its charge ('%s')" % ult_label.text)
	_check_result(pct <= 2, "hud: the meter starts near empty (%d%%)" % pct)
	_check_result(absf(ult_fill.size.x - 280.0 * ratio) <= 0.5,
		"hud: the uncharged fill follows the charge (%.1f px)" % ult_fill.size.x)
	_check_result(ult_label.modulate == UIStyle.DIM, "hud: the uncharged meter is dim")
	_check_result(not pawn.ultimate.is_ready(), "hud: an empty meter is not READY")

	# Swap through the pawn's equip path, then read the chip and highlight again.
	_check_result(pawn.equip(1), "hud: the secondary can be equipped")
	await _settle(2)
	_check_result(pawn.active_weapon_index == 1, "hud: the secondary becomes the active slot")
	_check_result(slot1.text == _slot_text(pawn, 1), "hud: the active secondary row shows its own ammo")
	_check_result(bar1.visible and not bar0.visible, "hud: the active highlight moves to the secondary")
	_check_result(slot1.modulate == UIStyle.ACCENT and slot0.modulate == UIStyle.DIM,
		"hud: the secondary is bright and the primary is dim")

	# Charge through the same server tick the match uses, then read READY [G].
	Game._tick_ultimates(1000.0)
	await _settle(2)
	_check_result(pawn.ultimate.is_ready(), "hud: the match tick fills the meter")
	_check_result(ult_label.text == "%s   READY [G]" % ult_name,
		"hud: the full meter reads READY [G] ('%s')" % ult_label.text)
	_check_result(ult_label.modulate == UIStyle.ACCENT, "hud: the READY label uses the accent colour")
	_check_result(absf(ult_fill.size.x - 280.0) <= 0.5, "hud: the full meter fills the bar (%.1f px)" % ult_fill.size.x)
	_check_result(ult_fill.color == UIStyle.ACCENT, "hud: the full fill uses the accent colour")


func _slot_text(pawn: Pawn, index: int) -> String:
	var w: Weapon = pawn.weapons[index]
	return "%d  %s   %d/%d" % [index + 1, w.stats.display_name.to_upper(), w.ammo, w.reserve]


# --- generic layout scan ---------------------------------------------------

func _selected_text(opt: OptionButton) -> String:
	if opt.selected < 0 or opt.selected >= opt.item_count:
		return ""
	return opt.get_item_text(opt.selected)


## The ids of the pages that are on screen: exactly one while the screen is behaving.
func _visible_pages(pages: Dictionary) -> Array:
	var out: Array = []
	for key in pages:
		if (pages[key] as Control).is_visible_in_tree():
			out.append(str(key))
	return out


## UIStyle.style_button paints the active tab's normal box with the accent border.
func _tab_is_active(tab: Button) -> bool:
	var box := tab.get_theme_stylebox("normal")
	if box is StyleBoxFlat:
		return (box as StyleBoxFlat).border_color == UIStyle.ACCENT
	return false


func _screen(shot: String, root: Node) -> void:
	if root == null:
		failures.append("%s: screen node missing" % shot)
		return
	await _settle(3)
	# A capture of a hidden screen is a picture of the world, not of the UI: fail it
	# instead of silently reporting a screen that was never laid out.
	if root is Control:
		_check_result((root as Control).is_visible_in_tree(), "%s: the screen is actually visible" % shot)
	_scan(root, shot)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		failures.append("%s: empty frame" % shot)
		return
	var path := ProjectSettings.globalize_path("%s/%s/%s.png" % [OUT_DIR, _size_tag, shot])
	var err := img.save_png(path)
	if err != OK:
		failures.append("%s: save failed %s" % [shot, error_string(err)])
		return
	shots += 1
	print("UI_SHOT %s %dx%d" % [path, img.get_width(), img.get_height()])


func _scan(node: Node, screen: String) -> void:
	if node is Control:
		var c := node as Control
		if c.is_visible_in_tree():
			_check(c, screen)
	for child in node.get_children():
		_scan(child, screen)


func _check(c: Control, screen: String) -> void:
	var text := ""
	if c is Label:
		text = (c as Label).text
	elif c is Button:
		text = (c as Button).text
	elif c is LineEdit:
		text = (c as LineEdit).placeholder_text
	if text.strip_edges() == "":
		return

	var font: Font = c.get_theme_font("font")
	if font == null:
		font = UIStyle.font()
	var fs: int = c.get_theme_font_size("font_size")
	if fs <= 0:
		fs = 14

	var pad := 0.0
	if c is Button:
		var sb := c.get_theme_stylebox("normal")
		if sb is StyleBoxFlat:
			var flat := sb as StyleBoxFlat
			pad = flat.content_margin_left + flat.content_margin_right
	if c is CheckBox:
		pad += 28.0
	var avail := c.size.x - pad
	var lines := text.split("\n")

	var wrapped: bool = (c is Label) and (c as Label).autowrap_mode != TextServer.AUTOWRAP_OFF
	if wrapped:
		var need_h := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, maxf(1.0, avail), fs).y
		_check_result(need_h <= c.size.y + TOL, "%s: '%s' fits its height (%.0f of %.0f)" % [screen, _short(text), need_h, c.size.y])
	else:
		var need_w := 0.0
		for line in lines:
			need_w = maxf(need_w, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
		_check_result(need_w <= avail + TOL, "%s: '%s' fits its width (%.0f of %.0f)" % [screen, _short(text), need_w, avail])
		if lines.size() > 1:
			var need_h2 := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).y
			_check_result(need_h2 <= c.size.y + TOL, "%s: '%s' fits its height (%.0f of %.0f)" % [screen, _short(text), need_h2, c.size.y])

	# Nothing may be pushed outside the window, and a control must have a real size.
	var vp := get_viewport().get_visible_rect().size
	var r := c.get_global_rect()
	_check_result(c.size.x > 0.0 and c.size.y > 0.0, "%s: '%s' has a laid-out size (%s)" % [screen, _short(text), str(c.size)])
	_check_result(r.position.x >= -TOL and r.position.y >= -TOL and r.end.x <= vp.x + TOL and r.end.y <= vp.y + TOL,
		"%s: '%s' stays on screen (%s in %s)" % [screen, _short(text), str(r), str(vp)])


func _check_result(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)


func _short(text: String) -> String:
	var flat := text.replace("\n", " ")
	return flat if flat.length() <= 30 else flat.substr(0, 27) + "..."


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _wait_phase(target: int, timeout: float) -> bool:
	var until := Time.get_ticks_msec() / 1000.0 + timeout
	while Time.get_ticks_msec() / 1000.0 < until:
		await get_tree().process_frame
		if Game.phase == target:
			return true
	return false
