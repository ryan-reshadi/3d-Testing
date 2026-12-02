class_name GadgetDef
extends Resource
## A class ability. Charges reset every round, so one-life rounds stay readable.

@export var id: String = ""
@export var display_name: String = ""
@export var kind: String = "barrier"   ## barrier|slam|adrenaline|dash|knife|pod|drone|pulse|stance
@export var charges: int = 2
@export var radius: float = 6.0
@export var duration: float = 8.0
@export var power: float = 40.0
@export var description: String = ""
@export var color: Color = Color(0.2, 0.9, 1.0)
