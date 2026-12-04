class_name IntentSource
extends RefCounted
## Anything that can drive a pawn. Humans read devices, bots run a brain.
## Both produce the same struct, so server validation and the pawn controller
## never need to know which one is in the seat.

var move_dir := Vector2.ZERO          ## x = right, y = back
var look_delta := Vector2.ZERO        ## pixels of look this tick (human only)
var absolute_aim := false             ## bots steer the view directly
var aim_yaw := 0.0
var aim_pitch := 0.0
var aim_speed := 9.0

var wish_jump := false
var wish_sprint := false
var wish_crouch := false
var wish_slide := false
var wish_fire := false
var wish_fire_pressed := false
var wish_ads := false
var wish_reload := false
var wish_ability := -1                ## 0, 1 or 2 (the med kit), -1 = none
## Whether each ability key is being held. Charge abilities (Med Beam) read this every
## tick; a cooldown ability only ever looks at the press edge above.
var ability_held: Array = [false, false, false]
var wish_weapon := -1                 ## WEAPON_PRIMARY/SECONDARY/SWAP, -1 = none
var wish_ultimate := false
## A squad callout this tick: "look at what I am aiming at". An edge, not a hold — a ping
## fired every frame would be the spam the dedupe exists to stop.
var wish_ping := false

const WEAPON_PRIMARY := 0
const WEAPON_SECONDARY := 1
const WEAPON_SWAP := 2

var wants_interact := false


func update(_delta: float) -> void:
	pass


func reset_edges() -> void:
	wish_fire_pressed = false
	wish_reload = false
	wish_ability = -1
	wish_weapon = -1
	wish_ultimate = false
	wish_ping = false


func clear() -> void:
	move_dir = Vector2.ZERO
	look_delta = Vector2.ZERO
	ability_held = [false, false, false]
	wish_jump = false
	wish_sprint = false
	wish_crouch = false
	wish_slide = false
	wish_fire = false
	wish_fire_pressed = false
	wish_ads = false
	wish_reload = false
	wish_ability = -1
	wish_weapon = -1
	wish_ultimate = false
	wish_ping = false
