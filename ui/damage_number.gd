class_name DamageNumber
extends RefCounted
## Floating damage text at the point a shot landed, and the one colour scheme the
## hitmarker shares with it: white for a body hit, yellow for a headshot, red for the
## hit that finished the target. Statics only, and everything is built in code, so a
## number needs no scene or imported font.

const HIT := Color(1, 1, 1)
const HEADSHOT := Color(1.0, 0.86, 0.24)
const KILL := Color(1.0, 0.55, 0.4)
const LIFE := 0.85
const RISE := 0.55


static func color_for(headshot: bool, killed: bool) -> Color:
	if killed:
		return KILL
	return HEADSHOT if headshot else HIT


## Spawns the number at `pos` (the ray's impact point) under the match's effects root.
## `side` is a unit direction to push the text along, so a number lands beside the target
## instead of on the crosshair or on the name plate over its head. Returns the label so a
## caller or a test can read what was drawn.
static func spawn(pos: Vector3, amount: float, headshot: bool, killed: bool, side: Vector3 = Vector3.ZERO) -> Label3D:
	var root: Node3D = Game.effects_root
	if root == null:
		return null
	var color := color_for(headshot, killed)
	var label := Label3D.new()
	label.text = str(maxi(1, int(round(amount))))
	label.font_size = 48
	label.outline_size = 14
	label.pixel_size = 0.0045
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.shaded = false
	# Depth tested: a number on the far side of a crate stays behind it.
	label.no_depth_test = false
	label.modulate = color
	label.outline_modulate = Color(0.02, 0.03, 0.05, 0.9)
	label.render_priority = 2
	root.add_child(label)
	# A hair off the surface and off the last number's spot, so a burst does not stack
	# into one unreadable pile.
	# Beside and slightly above the impact: clear of the crosshair and of the name plate
	# centered over a head, and small enough at range that it still reads as "there".
	var lateral := Vector3.ZERO
	if side.length() > 0.01:
		lateral = side.normalized() * randf_range(0.34, 0.5)
	label.global_position = pos + lateral + Vector3.UP * randf_range(0.14, 0.24)
	label.scale = Vector3.ONE * 0.6
	var tw := label.create_tween()
	tw.set_parallel(true)
	tw.tween_property(label, "global_position", label.global_position + Vector3.UP * RISE, LIFE) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "scale", Vector3.ONE, 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "modulate:a", 0.0, LIFE * 0.55).set_delay(LIFE * 0.45)
	tw.chain().tween_callback(label.queue_free)
	return label
