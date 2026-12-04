class_name GadgetDef
extends Resource
## A class ability. A slot runs on its own cooldown instead of spending charges, so how
## often an ability comes back is a property of the ability rather than of the round.
## Charge abilities (Med Beam) replace the cooldown with `charge_time`; kinds that own a
## second timer (Static Blink's zone) use `secondary_cooldown`.

@export var id: String = ""
@export var display_name: String = ""
## barrier|slam|adrenaline|dash|knife|pod|drone|pulse|stance|shield|deflect|blight|medbeam|blink
@export var kind: String = "barrier"
## Seconds before the slot may be used again after a cast. 0 on a charge ability.
@export var cooldown: float = 20.0
## Seconds for a charge ability's bar to refill from empty while it is not being used.
@export var charge_time: float = 0.0
## A second, independent timer for kinds that own one (the lightning zone of a blink).
@export var secondary_cooldown: float = 0.0
@export var radius: float = 6.0
@export var duration: float = 8.0
@export var power: float = 40.0
## Hit points of the shield construct a kind builds (shield, deflect). 0 for kinds that
## build no pane, and for a pane that cannot be broken (deflect, whose mirror shrugs off
## fire). A depleted construct closes early and starts its slot's cooldown.
@export var health: float = 0.0
## Kind-specific second magnitude: blight tick damage, blink path damage.
@export var amount: float = 0.0
@export var description: String = ""
@export var color: Color = Color(0.2, 0.9, 1.0)
