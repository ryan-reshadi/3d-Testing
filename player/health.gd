class_name Health
extends Node
## Hit points plus a small temporary armour pool (adrenaline, supply pod).
## One life: death is terminal until the next round.

signal damaged(amount: float, remaining: float, headshot: bool, source: Node)
signal died(killer: Node)

var max_hp: float = 100.0
var hp: float = 100.0
var bonus: float = 0.0
var bonus_cap: float = 25.0
var alive: bool = true
var last_attacker: Node = null
var last_damage_time: float = -100.0

var _bonus_tokens: Dictionary = {}


func setup(maximum: float) -> void:
	max_hp = maximum
	hp = maximum
	bonus = 0.0
	alive = true


func total() -> float:
	return hp + bonus


func ratio() -> float:
	return clampf(total() / maxf(1.0, max_hp), 0.0, 1.0)


func is_alive() -> bool:
	return alive and hp > 0.0


func add_bonus(amount: float, duration: float = 0.0) -> void:
	bonus = minf(bonus_cap, bonus + amount)
	if duration > 0.0:
		var token := Time.get_ticks_msec()
		_bonus_tokens[token] = amount
		var timer := get_tree().create_timer(duration)
		timer.timeout.connect(func() -> void:
			if not _bonus_tokens.has(token):
				return
			_bonus_tokens.erase(token)
			bonus = maxf(0.0, bonus - amount)
		)


func clear_bonus() -> void:
	bonus = 0.0
	_bonus_tokens.clear()


## Restores hit points up to max_hp (never armour). Returns the amount restored,
## or 0 when already dead.
func heal(amount: float) -> float:
	if not is_alive() or amount <= 0.0:
		return 0.0
	var before := hp
	hp = minf(max_hp, hp + amount)
	return hp - before


## Returns the damage the body actually took, or 0 when already dead. Armour absorbed counts
## as taken, but hit points the body did not have do not: an overkill shot reports the pool it
## emptied, not the number the trigger asked for. The damage totals, the ultimate meter and
## the mirrored hurt all read this, so none of them can count damage that never landed.
func apply_damage(amount: float, source: Node = null, headshot: bool = false) -> float:
	if not is_alive() or amount <= 0.0:
		return 0.0
	var remaining := amount
	var absorbed := 0.0
	if bonus > 0.0:
		absorbed = minf(bonus, remaining)
		bonus -= absorbed
		remaining -= absorbed
	var before := hp
	hp = maxf(0.0, hp - remaining)
	last_attacker = source
	last_damage_time = Time.get_ticks_msec() / 1000.0
	damaged.emit(amount, total(), headshot, source)
	if hp <= 0.0 and alive:
		alive = false
		died.emit(source)
	return absorbed + (before - hp)


func kill(source: Node = null) -> void:
	if not alive:
		return
	hp = 0.0
	bonus = 0.0
	alive = false
	died.emit(source)
