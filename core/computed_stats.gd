class_name ComputedStats
extends RefCounted
## Final weapon numbers after attachments and the chosen passive.
## Resolution order: base -> multiplicative factors -> additive bonuses -> clamps.
## This is pure math on purpose: the TTK test asserts it headlessly.

var weapon_id: String = ""
var display_name: String = ""
var archetype: String = ""
var damage: float = 30.0
var headshot_mult: float = 1.8
var rpm: float = 440.0
var automatic: bool = true
var pellets: int = 1
var penetration: int = 1
var falloff_start: float = 15.0
var falloff_end: float = 45.0
var falloff_min: float = 0.6
## Damage factor against shield constructs: the sidearm's 2x shield-breaking bonus.
var shield_damage_mult: float = 1.0
var mag_size: int = 30
var reserve_ammo: int = 180
var reload_time: float = 2.2
var ads_time: float = 0.26
var hip_spread: float = 1.3
var ads_spread: float = 0.25
var bloom_per_shot: float = 0.24
var bloom_max: float = 2.8
var bloom_recovery: float = 5.0
var recoil_vertical: float = 0.9
var recoil_horizontal: float = 0.35
var recoil_recovery: float = 9.0
var move_mult: float = 1.0
var zoom: float = 1.5
## Hit points restored per pellet on a teammate. 0 means an ordinary damaging weapon.
var heal: float = 0.0
## What is mounted in each slot (slot -> look), recorded while the modifiers are
## applied. The weapon models read this to pick the shape each option shows, so the
## first- and third-person models stay in sync without a second lookup.
var attachment_looks: Dictionary = {}

var fire_sound: String = "shot_ar"
var barrel_len: float = 0.55
var body_scale: Vector3 = Vector3(0.07, 0.11, 0.42)
var emissive: Color = Color(0, 0, 0)


static func build(def: WeaponDef, attachments: Array, passive: String = "") -> ComputedStats:
	var s := ComputedStats.new()
	s.weapon_id = def.id
	s.display_name = def.display_name
	s.archetype = def.archetype
	s.damage = def.damage
	s.heal = def.heal
	s.headshot_mult = def.headshot_mult
	s.rpm = def.rpm
	s.automatic = def.automatic
	s.pellets = def.pellets
	s.penetration = def.penetration
	s.falloff_start = def.falloff_start
	s.falloff_end = def.falloff_end
	s.falloff_min = def.falloff_min
	s.shield_damage_mult = maxf(0.0, def.shield_damage_mult)
	s.mag_size = def.mag_size
	s.reserve_ammo = def.reserve_ammo
	s.reload_time = def.reload_time
	s.ads_time = def.ads_time
	s.hip_spread = def.hip_spread
	s.ads_spread = def.ads_spread
	s.bloom_per_shot = def.bloom_per_shot
	s.bloom_max = def.bloom_max
	s.bloom_recovery = def.bloom_recovery
	s.recoil_vertical = def.recoil_vertical
	s.recoil_horizontal = def.recoil_horizontal
	s.recoil_recovery = def.recoil_recovery
	s.move_mult = def.move_mult
	s.zoom = def.zoom
	s.fire_sound = def.fire_sound
	s.barrel_len = def.barrel_len
	s.body_scale = def.body_scale
	s.emissive = def.emissive

	var adds: Dictionary = {}
	var mults: Dictionary = {}
	for raw in attachments:
		var a := raw as AttachmentDef
		if a == null:
			continue
		for key in a.mult.keys():
			mults[key] = float(mults.get(key, 1.0)) * float(a.mult[key])
		for key in a.add.keys():
			adds[key] = float(adds.get(key, 0.0)) + float(a.add[key])
		if a.look != "":
			s.attachment_looks[a.slot] = a.look
		if a.slot == "optic" and a.zoom > 0.0:
			s.zoom = a.zoom

	match passive:
		"reloader":
			mults["reload_time"] = float(mults.get("reload_time", 1.0)) * 0.85
		"quickdraw":
			mults["ads_time"] = float(mults.get("ads_time", 1.0)) * 0.8
		"ghost":
			mults["move_mult"] = float(mults.get("move_mult", 1.0)) * 1.03

	s.damage = _apply(s.damage, "damage", mults, adds)
	s.rpm = _apply(s.rpm, "rpm", mults, adds)
	s.falloff_start = _apply(s.falloff_start, "falloff_start", mults, adds)
	s.falloff_end = _apply(s.falloff_end, "falloff_end", mults, adds)
	s.falloff_min = _apply(s.falloff_min, "falloff_min", mults, adds)
	s.mag_size = int(round(_apply(float(s.mag_size), "mag_size", mults, adds)))
	s.reserve_ammo = int(round(_apply(float(s.reserve_ammo), "reserve_ammo", mults, adds)))
	s.reload_time = _apply(s.reload_time, "reload_time", mults, adds)
	s.ads_time = _apply(s.ads_time, "ads_time", mults, adds)
	s.hip_spread = _apply(s.hip_spread, "hip_spread", mults, adds)
	s.ads_spread = _apply(s.ads_spread, "ads_spread", mults, adds)
	s.bloom_per_shot = _apply(s.bloom_per_shot, "bloom_per_shot", mults, adds)
	s.bloom_max = _apply(s.bloom_max, "bloom_max", mults, adds)
	s.recoil_vertical = _apply(s.recoil_vertical, "recoil_vertical", mults, adds)
	s.recoil_horizontal = _apply(s.recoil_horizontal, "recoil_horizontal", mults, adds)
	s.move_mult = _apply(s.move_mult, "move_mult", mults, adds)
	s.headshot_mult = _apply(s.headshot_mult, "headshot_mult", mults, adds)

	# Clamps keep a stack of modifiers from producing unusable weapons.
	s.damage = maxf(1.0, s.damage)
	s.heal = maxf(0.0, s.heal)
	s.rpm = clampf(s.rpm, 30.0, 1400.0)
	s.mag_size = maxi(1, s.mag_size)
	s.reserve_ammo = maxi(0, s.reserve_ammo)
	s.reload_time = clampf(s.reload_time, 0.4, 8.0)
	s.ads_time = clampf(s.ads_time, 0.05, 1.6)
	s.hip_spread = maxf(0.0, s.hip_spread)
	s.ads_spread = maxf(0.0, s.ads_spread)
	s.falloff_min = clampf(s.falloff_min, 0.1, 1.0)
	s.falloff_end = maxf(s.falloff_end, s.falloff_start + 1.0)
	s.move_mult = clampf(s.move_mult, 0.6, 1.3)
	s.zoom = clampf(s.zoom, 1.0, 6.0)
	return s


static func _apply(base: float, key: String, mults: Dictionary, adds: Dictionary) -> float:
	return base * float(mults.get(key, 1.0)) + float(adds.get(key, 0.0))


## Damage of a single bullet at a distance, after range falloff.
func damage_at(distance: float) -> float:
	if distance <= falloff_start:
		return damage
	if distance >= falloff_end:
		return damage * falloff_min
	var t := (distance - falloff_start) / maxf(0.01, falloff_end - falloff_start)
	return damage * lerpf(1.0, falloff_min, t)


## True for a support weapon: its shots mend teammates and never hurt anyone.
func is_healing() -> bool:
	return heal > 0.0


## Healing of a single pellet at a distance, after the same range falloff as damage.
func heal_at(distance: float) -> float:
	if not is_healing():
		return 0.0
	if distance <= falloff_start:
		return heal
	if distance >= falloff_end:
		return heal * falloff_min
	var t := (distance - falloff_start) / maxf(0.01, falloff_end - falloff_start)
	return heal * lerpf(1.0, falloff_min, t)


func shots_to_kill(hp: float, distance: float, headshot := false) -> int:
	var per := damage_at(distance) * (headshot_mult if headshot else 1.0) * float(maxi(1, pellets))
	return maxi(1, int(ceil(hp / maxf(0.01, per))))


func time_to_kill(hp: float, distance: float, headshot := false) -> float:
	var shots := shots_to_kill(hp, distance, headshot)
	return float(shots - 1) * (60.0 / rpm)


func spread_degrees(bloom: float, aiming: bool) -> float:
	var base := ads_spread if aiming else hip_spread
	return maxf(0.0, base + bloom)


func fps_cooldown() -> float:
	return 60.0 / maxf(30.0, rpm)
