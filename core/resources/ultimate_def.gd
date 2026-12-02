class_name UltimateDef
extends Resource
## A class ultimate: one selectable option per loadout, charged per round by time
## on the clock and by damage actually dealt.
##
## `power` is the main magnitude for the kind (wall HP, AoE damage, damage bonus,
## armour per second); `speed`, `bonus` and `reach` are the second numbers the few
## kinds that need them use.

@export var id: String = ""
@export var display_name: String = ""
@export var class_id: String = ""
@export var description: String = ""
@export var kind: String = "bastion"   ## bastion|quake|rush|deadeye|resupply|swarm|oracle|rail

@export_group("Charge")
@export var charge_time: float = 140.0        ## seconds alone on the clock to reach full
@export var charge_per_damage: float = 0.0011 ## meter fraction gained per point of damage dealt

@export_group("Effect")
@export var duration: float = 0.0
@export var radius: float = 0.0
@export var power: float = 0.0
@export var speed: float = 0.0
@export var bonus: float = 0.0
@export var reach: float = 0.0
@export var color: Color = Color(0.2, 0.9, 1.0)
