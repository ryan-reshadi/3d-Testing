class_name ClassDef
extends Resource
## An operator class: armour pool, movement profile, ability options, ultimate
## options and weapon access.

@export var id: String = ""
@export var display_name: String = ""
@export var description: String = ""
@export var armor: int = 100
@export var speed_mult: float = 1.0
@export var color: Color = Color(0.4, 0.7, 1.0)
@export var accent: Color = Color(0.1, 0.9, 1.0)
@export var abilities: Array = []   ## gadget ids, choose 2 of 3
@export var ultimates: Array = []   ## ultimate ids, choose 1
@export var weapons: Array = []     ## primary weapon ids this class may carry
@export var secondaries: Array = [] ## secondary weapon ids this class may carry
