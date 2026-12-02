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
@export var description: String = ""
