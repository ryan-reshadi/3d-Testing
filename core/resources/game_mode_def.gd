class_name GameModeDef
extends Resource
## Round rules. One-life elimination, best of N rounds.

@export var id: String = "elimination"
@export var display_name: String = "Last Team Standing"
@export var rounds_to_win: int = 4
@export var max_rounds: int = 7
@export var round_time: float = 150.0
@export var freeze_time: float = 3.0
@export var round_end_time: float = 4.0
@export var team_size: int = 4
@export var bot_fill: bool = true
@export var description: String = ""
