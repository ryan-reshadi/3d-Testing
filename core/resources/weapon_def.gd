class_name WeaponDef
extends Resource
## Static definition of a weapon archetype. Instances live in data/weapons.tres.

@export var id: String = ""
@export var display_name: String = ""
@export var archetype: String = "ar"

@export_group("Ballistics")
@export var damage: float = 30.0
@export var headshot_mult: float = 1.8
@export var rpm: float = 440.0
@export var automatic: bool = true
@export var pellets: int = 1
@export var penetration: int = 1
@export var falloff_start: float = 15.0
@export var falloff_end: float = 45.0
@export var falloff_min: float = 0.6
## Multiplier applied to this weapon's damage against shield constructs (carried shields).
## The sidearm carries 2.0, which is what makes it the shield-breaker.
@export var shield_damage_mult: float = 1.0

@export_group("Support")
## Hit points restored per pellet when the shot lands on a living teammate. Above
## zero the weapon is a healing weapon: it mends allies and deals no damage at all.
@export var heal: float = 0.0

@export_group("Handling")
@export var mag_size: int = 30
@export var reserve_ammo: int = 180
@export var reload_time: float = 2.2
@export var ads_time: float = 0.26
@export var hip_spread: float = 1.3
@export var ads_spread: float = 0.25
@export var bloom_per_shot: float = 0.24
@export var bloom_max: float = 2.8
@export var bloom_recovery: float = 5.0
@export var recoil_vertical: float = 0.9
@export var recoil_horizontal: float = 0.35
@export var recoil_recovery: float = 9.0
@export var move_mult: float = 1.0

@export_group("Optic")
## Base magnification of the weapon's standard sight. An optic attachment overrides it.
@export var zoom: float = 1.5

@export_group("Loadout")
@export var classes: Array = []   ## empty = available to every class

@export_group("Presentation")
@export var fire_sound: String = "shot_ar"
@export var barrel_len: float = 0.55
@export var body_scale: Vector3 = Vector3(0.07, 0.11, 0.42)
@export var emissive: Color = Color(0, 0, 0)
