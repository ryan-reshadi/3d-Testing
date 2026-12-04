class_name GadgetDef
extends Resource
## A class ability. A slot runs on its own cooldown instead of spending charges, so how
## often an ability comes back is a property of the ability rather than of the round.

@export var id: String = ""
@export var display_name: String = ""
@export var kind: String = "barrier"   ## barrier|slam|adrenaline|dash|knife|pod|drone|pulse|stance
## Seconds before the slot may be used again after a cast. Everything sits around 20 s.
@export var cooldown: float = 20.0
@export var radius: float = 6.0
@export var duration: float = 8.0
@export var power: float = 40.0
@export var description: String = ""
@export var color: Color = Color(0.2, 0.9, 1.0)
