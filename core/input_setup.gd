class_name InputSetup
extends RefCounted
## Input actions are created in code rather than stored in project.godot.
## One source of truth, identical in every build, and safe to run in headless tests.

const KEYMAP := {
	"move_forward": [KEY_W, KEY_UP],
	"move_back": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"jump": [KEY_SPACE],
	"sprint": [KEY_SHIFT],
	"crouch": [KEY_CTRL],
	"slide": [KEY_C],
	"reload": [KEY_R],
	"ability_1": [KEY_Q],
	"ability_2": [KEY_E],
	"ability_3": [KEY_V],
	"ultimate": [KEY_G],
	"weapon_swap": [KEY_X],
	"weapon_primary": [KEY_1],
	"weapon_secondary": [KEY_2],
	"scoreboard": [KEY_TAB],
	"pause": [KEY_ESCAPE],
	"toggle_debug": [KEY_F3],
	"interact": [KEY_F],
}

const MOUSEMAP := {
	"fire": MOUSE_BUTTON_LEFT,
	"ads": MOUSE_BUTTON_RIGHT,
	# A callout goes on the wheel: it is the one thing on the mouse that is not a weapon
	# control, and it never conflicts with a shot or a sight.
	"ping": MOUSE_BUTTON_MIDDLE,
}


static func ensure() -> void:
	for action in KEYMAP.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for key in KEYMAP[action]:
			if not _has_key(action, key):
				var ev := InputEventKey.new()
				ev.physical_keycode = key
				InputMap.action_add_event(action, ev)
	for action in MOUSEMAP.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		var btn: int = int(MOUSEMAP[action])
		if not _has_mouse(action, btn):
			var ev := InputEventMouseButton.new()
			ev.button_index = btn
			InputMap.action_add_event(action, ev)


static func _has_key(action: String, key: int) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey and ev.physical_keycode == key:
			return true
	return false


static func _has_mouse(action: String, button: int) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventMouseButton and ev.button_index == button:
			return true
	return false
