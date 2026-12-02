class_name BotIntent
extends IntentSource
## Intent source backed by a BotBrain. From the pawn's point of view this is
## indistinguishable from a human: same fields, same movement, same validation.

var pawn: Pawn
var brain: BotBrain
var director: SquadDirector


func _init(p_pawn: Pawn, p_director: SquadDirector) -> void:
	pawn = p_pawn
	director = p_director
	absolute_aim = true
	brain = BotBrain.new(p_pawn, p_director)


func update(delta: float) -> void:
	if pawn == null or not pawn.is_alive:
		return
	brain.think(delta, self)


func set_director(p_director: SquadDirector) -> void:
	director = p_director
	brain.director = p_director
