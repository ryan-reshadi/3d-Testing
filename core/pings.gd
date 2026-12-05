extends Node
## Team pings: the one callout a squad shares — a spot to look at, or an enemy to take.
##
## A ping is drawn twice. In the world it is a beam, a diamond and a name plate with depth
## testing off, so it reads through a wall; on the HUD it is a screen marker pinned to the
## point (or to the edge of the frame when the point is behind the player). Both carry the
## name of the pawn who placed it, which is what makes it communication rather than a
## waypoint: the squad can see who is calling and what they are calling about.
##
## A ping is cosmetic, so it is placed immediately and then mirrored: the authority checks
## that the sender owns the pawn and that the point is within reach of it, stores it and
## tells every peer. Each peer draws only its own team's callouts.
##
## Bots place them too (BotBrain._maybe_ping): a contact the squad has not already been told
## about, at most one every few seconds. The dedupe below is the shared guard, so a player
## holding the key and four bots calling the same enemy all collapse to one callout.

## How long a marker stays on screen. The window the squad answers it for is the director's
## (SquadDirector.PING_WINDOW): a marker outlives the order, so a squad that is still
## forming up does not lose the ground it was told about.
const LIFE := 7.0
## A callout on the same body, or on the same patch of ground, inside these numbers is
## already made. This is the anti-spam rule for players and bots alike.
const DEDUPE_TIME := 4.0
const DEDUPE_RADIUS := 5.0
## How far from the sender a callout may point, in metres.
const MAX_RANGE := 120.0
## How long the squad treats a callout as an order to answer. The marker stays up longer.
const ACTION_WINDOW := 5.0
## A team keeps its newest calls: the list is short so the HUD can never fill up with them.
const MAX_PER_TEAM := 4
## Where the beam ends and the diamond and the name plate hang, in metres.
const MARK_HEIGHT := 2.2


## One callout. `enemy_slot` names the body it is about, or -1 for a piece of ground; it is
## only a name — the marker stays on `pos`, the point the call was placed at.
class Ping:
	var team: int = 0
	var slot: int = -1
	var placer: String = ""
	var pos := Vector3.ZERO
	var enemy_slot: int = -1
	var placed_at: float = 0.0
	var color := Color.WHITE
	var marker: Node3D = null
	var mat: StandardMaterial3D = null
	var label: Label3D = null
	var diamond: MeshInstance3D = null

	func age() -> float:
		return Time.get_ticks_msec() / 1000.0 - placed_at

	func is_enemy() -> bool:
		return enemy_slot >= 0

	## Where the callout is: the spot the call was made on. A callout on a body names that body
	## but does not follow it, so the squad is sent to the contact's last reported position
	## instead of a marker that chases the target across the map.
	func position_of() -> Vector3:
		return pos


var items: Array = []                ## Array[Ping], every team, oldest first
var _root: Node3D = null
var _clock: float = 0.0


func _ready() -> void:
	process_priority = 2


func clear() -> void:
	for ping in items:
		_free_marker(ping)
	items.clear()
	if _root != null and not is_instance_valid(_root):
		_root = null


# --- placing -----------------------------------------------------------------

## Places a callout, or refuses it because the squad already has one like it. Returns
## whether it landed, so a bot can tell a useful call from one nobody needed.
func place(team: int, slot: int, placer: String, pos: Vector3, enemy_slot: int = -1) -> bool:
	if _duplicate(team, pos, enemy_slot):
		return false
	var ping := Ping.new()
	ping.team = team
	ping.slot = slot
	ping.placer = placer
	ping.pos = pos
	ping.enemy_slot = enemy_slot
	ping.placed_at = Time.get_ticks_msec() / 1000.0
	items.append(ping)
	_trim_team(team)
	_spawn_marker(ping)
	Events.ping_placed.emit(team, pos, slot, placer, enemy_slot)
	return true


func _duplicate(team: int, pos: Vector3, enemy_slot: int) -> bool:
	for ping in items:
		if ping.team != team or ping.age() > DEDUPE_TIME:
			continue
		if enemy_slot >= 0 and ping.enemy_slot == enemy_slot:
			return true
		if ping.position_of().distance_to(pos) <= DEDUPE_RADIUS:
			return true
	return false


func _trim_team(team: int) -> void:
	var mine: Array = []
	for ping in items:
		if ping.team == team:
			mine.append(ping)
	while mine.size() > MAX_PER_TEAM:
		var oldest: Ping = mine.pop_front()
		items.erase(oldest)
		_free_marker(oldest)


## What the local player is pointing at: the enemy under the crosshair, or the world point
## behind it. Returns { "pos": Vector3, "enemy_slot": int }, or an empty dictionary when the
## pawn has nothing to aim with (dead, no world).
static func aim_point(pawn: Pawn) -> Dictionary:
	if pawn == null or not pawn.is_alive or Game.world == null or not is_instance_valid(Game.world):
		return {}
	# The body itself is never what it calls: the ray starts inside its own capsule.
	var ignore: Array[RID] = [pawn.get_rid()]
	return _trace_aim(pawn.get_eye_position(), pawn.get_aim_direction(), pawn.team, ignore)


## What a dead player is pointing at through the spectator camera: riding a living teammate
## is the only aim a body in the ground has. The body being ridden is left out of the ray —
## the camera sits just behind its head, so without that every call would land on the back
## of its helmet. Same rule as `aim_point`, so a call means the same thing however it was
## made.
static func spectate_aim_point(pawn: Pawn) -> Dictionary:
	if pawn == null or Game.world == null or not is_instance_valid(Game.world):
		return {}
	var cam: Camera3D = Game.spectator
	if cam == null or not is_instance_valid(cam) or not cam.is_inside_tree():
		return {}
	var ignore: Array[RID] = []
	if pawn.is_inside_tree():
		ignore.append(pawn.get_rid())
	var ridden := Game.spectate_target
	if ridden != null and is_instance_valid(ridden) and ridden.is_inside_tree():
		ignore.append(ridden.get_rid())
	return _trace_aim(cam.global_position, -cam.global_transform.basis.z.normalized(), pawn.team, ignore)


## One ray along an aim, resolved to the point a callout hangs on and the enemy it names
## (-1 for a piece of ground). Shared by the living crosshair and the spectate camera.
static func _trace_aim(eye: Vector3, dir: Vector3, team: int, ignore: Array[RID]) -> Dictionary:
	if dir.length() < 0.01:
		return {}
	var end := eye + dir.normalized() * MAX_RANGE
	var q := PhysicsRayQueryParameters3D.create(eye, end, Kit.AIM_MASK, ignore)
	var hit := Game.world.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return { "pos": end, "enemy_slot": -1 }
	var collider: Variant = hit.get("collider")
	if collider is Pawn and (collider as Pawn).team != team:
		return { "pos": (collider as Pawn).get_chest_position(), "enemy_slot": (collider as Pawn).slot }
	return { "pos": hit.get("position", end), "enemy_slot": -1 }


## The local player's ping key. Offline and hosting place it at once; a client asks the
## authority, which places it once and mirrors that one callout to everyone. Not static:
## the network decision needs this node's `multiplayer`.
##
## A dead player still calls in what the squad's spectator camera is watching: losing the
## body costs the crosshair, not the squad's eyes. That player has no body of their own to
## aim from, so the call goes through the camera instead (`spectate_aim_point`).
func request_ping(pawn: Pawn) -> bool:
	if pawn == null:
		return false
	var aim := aim_point(pawn)
	if aim.is_empty():
		aim = spectate_aim_point(pawn)
	if aim.is_empty():
		return false
	var enemy_slot := int(aim["enemy_slot"])
	if Net.online and not multiplayer.is_server():
		Net.send_ping(pawn.slot, aim["pos"], enemy_slot)
		return true
	return Game.place_ping(pawn.team, pawn.slot, pawn.display_name, aim["pos"], enemy_slot, true)


## A callout the authority resolved, applied on a peer. Same path as a local one, so the
## markers, the dedupe and the squad's notification cannot differ between peers.
func apply(team: int, slot: int, placer: String, pos: Vector3, enemy_slot: int) -> void:
	place(team, slot, placer, pos, enemy_slot)


# --- queries -----------------------------------------------------------------

## Whose callouts a viewer is allowed to see: a living local pawn's team, or a team no
## callout can have (-99) when there is nobody to draw for. Every path that draws callouts
## filters through this, which is what keeps the enemy squad's markers off the screen.
static func viewer_team(pawn: Pawn) -> int:
	if pawn == null or not is_instance_valid(pawn) or not pawn.is_alive:
		return -99
	return pawn.team


## Whether a callout is drawn for the local viewer. This is the whole visibility rule —
## a marker exists for the squad that placed it and for nobody else — kept out of the
## frame loop so it can be asserted without waiting for a frame.
func shown_to_local(ping: Ping) -> bool:
	return ping != null and ping.team == viewer_team(Game.local_pawn)


## The callouts still on screen for a team, oldest first. Expired ones are dropped here
## rather than on a timer, so no caller can ever read a stale callout.
func visible_for(team: int) -> Array:
	_expire()
	var out: Array = []
	for ping in items:
		if ping.team == team:
			out.append(ping)
	return out


## The newest callout a squad should act on, or null. This is what the bots read: the marker
## is still on screen for a couple of seconds after the squad stops answering it.
func actionable(team: int) -> Ping:
	_expire()
	var best: Ping = null
	for ping in items:
		if ping.team != team or ping.age() > ACTION_WINDOW:
			continue
		best = ping
	return best


func _expire() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for i in range(items.size() - 1, -1, -1):
		var ping: Ping = items[i]
		if now - ping.placed_at > LIFE:
			_free_marker(ping)
			items.remove_at(i)


# --- markers -----------------------------------------------------------------

func _ensure_root() -> Node3D:
	if _root != null and is_instance_valid(_root) and _root.is_inside_tree():
		return _root
	var parent: Node3D = null
	if Game.world != null and is_instance_valid(Game.world):
		parent = Game.world
	elif is_inside_tree():
		parent = get_tree().current_scene as Node3D
	if parent == null:
		return null
	_root = Node3D.new()
	_root.name = "Pings"
	parent.add_child(_root)
	return _root


func _free_marker(ping: Ping) -> void:
	if ping.marker != null and is_instance_valid(ping.marker):
		ping.marker.queue_free()
	ping.marker = null


## The callout in the world: a beam off the ground, a diamond above it, a ring on the floor
## and the placer's name. Every part draws without depth testing, which is the point — the
## squad is told about something it may not be able to see.
func _spawn_marker(ping: Ping) -> void:
	var root := _ensure_root()
	if root == null:
		return
	# A callout belongs to the squad that placed it, so it always wears that squad's colour:
	# ENEMY or RALLY on the plate is what says whether it is about a body or the ground.
	ping.color = Game.team_color(ping.team)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.albedo_color = Color(ping.color.r, ping.color.g, ping.color.b, 0.85)

	var node := Node3D.new()
	node.name = "Ping"
	root.add_child(node)
	# Nothing is drawn until `_process` has said whose callout this is: a marker the other
	# squad placed is never on screen, not even for the frame it is spawned in.
	node.visible = false

	var beam := Kit.make_box(Vector3(0.06, MARK_HEIGHT, 0.06), mat)
	beam.position.y = MARK_HEIGHT * 0.5
	node.add_child(beam)

	var diamond := Kit.make_box(Vector3(0.16, 0.16, 0.16), mat)
	diamond.rotation_degrees = Vector3(0.0, 45.0, 45.0)
	diamond.position.y = MARK_HEIGHT
	node.add_child(diamond)

	var ring := Kit.make_bezel(0.55, 0.05, mat, 24)
	ring.position.y = 0.05
	node.add_child(ring)

	var label := Label3D.new()
	label.text = "%s\n%s" % [ping.placer, "ENEMY" if ping.is_enemy() else "RALLY"]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.fixed_size = true
	label.pixel_size = 0.0012
	label.font_size = 14
	label.modulate = ping.color
	label.outline_size = 4
	label.outline_modulate = Color(0, 0, 0, 0.75)
	# The name plate goes through a wall like the rest of the callout.
	label.no_depth_test = true
	# Above the diamond, not across the beam: the name has to stay readable at a glance, and
	# the plate is kept small so a squad's callouts do not cover what they are pointing at.
	label.position.y = MARK_HEIGHT + 0.35
	node.add_child(label)

	ping.marker = node
	ping.mat = mat
	ping.label = label
	ping.diamond = diamond
	node.global_position = ping.position_of()


## The markers breathe, fade out over their last second and hold the spot they name. Only
## the viewer's own squad's callouts are drawn: a ping is team communication.
func _process(delta: float) -> void:
	_expire()
	if items.is_empty():
		return
	_clock += delta
	var own_team := viewer_team(Game.local_pawn)
	for ping in items:
		if ping.marker == null or not is_instance_valid(ping.marker):
			continue
		var shown: bool = own_team >= 0 and ping.team == own_team
		ping.marker.visible = shown
		if not shown:
			continue
		ping.marker.global_position = ping.position_of()
		var fade: float = clampf((LIFE - ping.age()) / 1.2, 0.0, 1.0)
		if ping.mat != null:
			ping.mat.albedo_color = Color(ping.color.r, ping.color.g, ping.color.b, 0.85 * fade)
		if ping.label != null:
			ping.label.modulate = Color(ping.color.r, ping.color.g, ping.color.b, fade)
		if ping.diamond != null:
			var pulse := 1.0 + 0.12 * sin(_clock * 6.0)
			ping.diamond.scale = Vector3.ONE * pulse
			ping.diamond.rotation.y += delta * 2.4
