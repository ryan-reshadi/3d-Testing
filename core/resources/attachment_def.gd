class_name AttachmentDef
extends Resource
## A weapon attachment. Modifiers are applied multiplicatively first, then additively.

@export var id: String = ""
@export var display_name: String = ""
@export var slot: String = "optic"      ## optic | muzzle | grip | mag | barrel
@export var zoom: float = 0.0           ## only meaningful for optics
@export var add: Dictionary = {}        ## stat name -> additive delta
@export var mult: Dictionary = {}       ## stat name -> multiplicative factor
@export var archetypes: Array = []      ## empty = every weapon
## Model variant this option mounts (see GunModel.LOOKS). Data, not an id lookup:
## the model builder switches on the look, so a new attachment only needs its own row.
@export var look: String = ""
@export var description: String = ""
