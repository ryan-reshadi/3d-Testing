class_name Pawn
extends CharacterBody3D
## The single pawn used by humans and bots alike. What differs is the IntentSource
## attached to it. Movement, camera, weapon handling and damage are identical, so a
## disconnected human can hand their pawn to a bot without a special case.

signal died(pawn: Pawn, killer: Pawn, cause: String)

const WALK_SPEED := 5.5
const SPRINT_SPEED := 7.2
const CROUCH_SPEED := 2.6
const ADS_MULT := 0.55
const SLIDE_SPEED := 10.5
const SLIDE_DURATION := 0.55
const SLIDE_COOLDOWN := 0.8
const JUMP_VELOCITY := 5.2
const GRAVITY := 22.0
## Height a walking body steps onto without leaving the floor: one riser of the arena's
## stairs. The bridge flights rise 0.6 m per tread and the stairwells 0.5 m, and a
## CharacterBody3D treats a riser as a wall, so every step had to be jumped. It is also the
## nav bake's climb (`agent_max_climb` in `map/foundry.gd`) and has to stay equal to it:
## the bots are routed up ledges the mesh says are walkable, so a pawn that cannot take
## that height follows a path it has no way to walk.
const STEP_HEIGHT := 0.75
## How fast the eye catches up with the body after a step, in 1/s. The collider snaps to
## the tread; the view does not, or every riser would read as a 0.6 m stutter.
const STEP_SMOOTH := 14.0
## How far past a riser's face the body lands when it steps up: enough of the foot over the
## tread that it does not work its way back off the edge, and inside the 0.75 m stairwell
## treads so the body clears the next riser. The landing is trimmed to the tread actually
## found, so this is an upper bound rather than a fixed stride.
const STEP_LAND := 0.15
## The shallowest angle at which a wall still counts as a riser to walk up. Facing it at less
## than this is sliding alongside it, not climbing it.
const STEP_FACING := 0.35
const ACCEL_GROUND := 58.0
const ACCEL_AIR := 14.0
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.2
const CAPSULE_RADIUS := 0.4
const EYE_STAND := 1.62
## How far below the head node a hit still counts as a head hit. The head node is the eye
## line; the band under it covers the neck and the top of the shoulders.
const HEAD_BAND := 0.18
const EYE_CROUCH := 1.02
const VOID_Y := -8.0
const SWAP_TIME := 0.35
## Every player's hit-point pool is this many times their class's `armor` figure. Health is
## scaled here instead of in the class data so the armour column keeps meaning what the
## catalogue and the body proportions in PawnModel read it as.
const HEALTH_SCALE := 2.0

var slot: int = 0
var team: int = 0
var peer_id: int = 1
var is_bot: bool = false
var is_local: bool = false
var display_name: String = "Operator"

var loadout: Loadout
var class_def: ClassDef
var stats_primary: ComputedStats
var stats_secondary: ComputedStats
var stats: ComputedStats          ## the active weapon's stats (movement, damage, sound)
var intent: IntentSource
var health: Health
var weapons: Array = []           ## [primary Weapon, secondary Weapon]
var weapon: Weapon                ## the active Weapon node
var active_weapon_index: int = 0
var swap_lock: float = 0.0
var viewmodels: Array = []        ## local only, one per weapon
var abilities: Abilities
var ultimate: Ultimate
var model: PawnModel
var head: Node3D
var camera: PawnCamera
var viewmodel: Viewmodel          ## the active viewmodel

var yaw: float = 0.0
var pitch: float = 0.0
var is_alive: bool = true
var crouch_frac: float = 0.0
var sprinting: bool = false
var slide_timer: float = 0.0
var slide_cooldown: float = 0.0
var slide_dir := Vector3.ZERO
var stance_until: float = 0.0
var marked_until: float = 0.0
var revealed_until: float = 0.0
## Blight pools share one tick per victim, however many circles overlap on them.
var blight_tick_until: float = 0.0
## Timed multiplicative modifiers, keyed by their source so a source can refresh its own
## entry without stacking with itself. Getters prune what has lapsed.
var _speed_mods: Dictionary = {}
var _fire_rate_mods: Dictionary = {}
var _damage_mods: Dictionary = {}

var kills: int = 0
var deaths: int = 0
var damage_dealt: float = 0.0

var _shape: CapsuleShape3D
var _collider: CollisionShape3D
var _jump_down: bool = false
var _slide_down: bool = false
var _recoil_recover := Vector2.ZERO
var _step_accum: float = 0.0
var _was_on_floor: bool = true
var _fall_speed: float = 0.0
var _current_speed: float = 0.0
## How long the body still owes for the ground its last step covered, in seconds. A step
## moves further than walking would have, so without this a fine tread is met again on the
## very next frame and the climb chains into a sprint up the ramp.
var _step_hold: float = 0.0
## How far the eye still trails the body after a step, in metres.
var _step_view: float = 0.0

## Debug/overlay hook set by the bot brain.
var aim_debug: Pawn = null
## Replication target for pawns simulated by another peer.
var net_target := Vector3.ZERO
var net_target_yaw: float = 0.0
var net_target_pitch: float = 0.0
var net_has_target: bool = false


func configure(p: Dictionary) -> void:
	slot = int(p.get("slot", 0))
	team = int(p.get("team", 0))
	peer_id = int(p.get("peer_id", 1))
	is_bot = bool(p.get("is_bot", true))
	display_name = str(p.get("display_name", "Operator"))
	loadout = p.get("loadout", Db.default_loadout("ranger"))
	intent = p.get("intent", null)


func is_controlled_here() -> bool:
	if is_bot:
		return multiplayer.is_server()
	return is_local


func _ready() -> void:
	set_multiplayer_authority(peer_id)
	name = "pawn_%d" % slot
	if loadout == null:
		loadout = Db.default_loadout("ranger")
	class_def = Db.classes.get(loadout.class_id, null)
	if class_def == null and not Db.class_order.is_empty():
		class_def = Db.classes[Db.class_order[0]]
	stats_primary = loadout.computed(false)
	stats_secondary = loadout.computed(true)
	if stats_primary == null:
		stats_primary = ComputedStats.build(Db.weapons[Db.weapon_order[0]], [], "reloader")
	if stats_secondary == null:
		stats_secondary = stats_primary
	stats = stats_primary

	_build_body()

	health = Health.new()
	health.name = "Health"
	add_child(health)
	health.setup(float(class_def.armor) * HEALTH_SCALE)
	health.died.connect(_on_health_died)

	model = PawnModel.new()
	model.name = "Model"
	add_child(model)
	model.build(class_def, Game.team_color(team), loadout, display_name)

	head = Node3D.new()
	head.name = "Head"
	head.position = Vector3(0, EYE_STAND, 0)
	add_child(head)

	camera = PawnCamera.new()
	camera.name = "Camera"
	camera.pawn = self
	head.add_child(camera)
	camera.current = false

	is_local = not is_bot and peer_id == multiplayer.get_unique_id()

	if is_local:
		# Both viewmodels exist from the start: a swap only toggles visibility, so it
		# cannot hitch on building a new gun in the middle of a fight.
		for i in 2:
			var vm := Viewmodel.new()
			vm.name = "Viewmodel%d" % i
			camera.add_child(vm)
			vm.build(self, stats_primary if i == 0 else stats_secondary)
			vm.visible = i == 0
			viewmodels.append(vm)
		viewmodel = viewmodels[0]

	for i in 2:
		var w := Weapon.new()
		w.name = "Weapon%d" % i
		add_child(w)
		w.setup(self, stats_primary if i == 0 else stats_secondary)
		weapons.append(w)
	weapon = weapons[0]

	abilities = Abilities.new()
	abilities.name = "Abilities"
	add_child(abilities)
	abilities.setup(self)

	ultimate = Ultimate.new()
	ultimate.name = "Ultimate"
	add_child(ultimate)
	ultimate.setup(self)

	model.set_name_tag_visible(not is_local)


func _build_body() -> void:
	collision_layer = Kit.PAWN_LAYER
	collision_mask = Kit.MOVE_MASK
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50.0)
	_shape = CapsuleShape3D.new()
	_shape.radius = CAPSULE_RADIUS
	_shape.height = STAND_HEIGHT
	_collider = CollisionShape3D.new()
	_collider.name = "Collider"
	_collider.shape = _shape
	_collider.position = Vector3(0, STAND_HEIGHT * 0.5, 0)
	add_child(_collider)


func apply_net_state(pos: Vector3, yaw_in: float, pitch_in: float) -> void:
	net_target = pos
	net_target_yaw = yaw_in
	net_target_pitch = pitch_in
	net_has_target = true


func _process(delta: float) -> void:
	_sync_presentation()
	if is_controlled_here() or not net_has_target:
		return
	var k := clampf(delta * 14.0, 0.0, 1.0)
	global_position = global_position.lerp(net_target, k)
	yaw = lerp_angle(yaw, net_target_yaw, k)
	rotation.y = yaw
	if head != null:
		head.rotation.x = lerpf(head.rotation.x, net_target_pitch, k)
	if model != null:
		model.set_aim_pitch(net_target_pitch)


func _unhandled_input(event: InputEvent) -> void:
	if not is_local or not is_alive:
		return
	if event is InputEventMouseMotion and Settings.is_mouse_captured():
		var motion := event as InputEventMouseMotion
		# `relative` is in canvas units, so it scales inversely with the window's
		# stretch transform: the same physical hand movement would turn faster in
		# a small window than in a large one. `screen_relative` is DPI-scaled screen
		# pixels, which keeps sensitivity constant across window sizes and displays.
		var look: Vector2 = motion.screen_relative
		if look == Vector2.ZERO:
			look = motion.relative
		if intent is HumanIntent:
			(intent as HumanIntent).feed_mouse(look)
		if viewmodel != null:
			viewmodel.add_look(look)


func _physics_process(delta: float) -> void:
	if not is_alive:
		return
	if not is_controlled_here():
		return
	if intent != null:
		intent.update(delta)
	else:
		intent = IntentSource.new()

	swap_lock = maxf(0.0, swap_lock - delta)
	_apply_look(delta)
	_apply_movement(delta)
	_update_pose(delta)
	_handle_round_gates()
	_recover_recoil(delta)

	if global_position.y < VOID_Y:
		die(null, "void")


func _apply_look(delta: float) -> void:
	if intent.absolute_aim:
		var k := clampf(delta * maxf(0.5, intent.aim_speed), 0.0, 1.0)
		yaw = lerp_angle(yaw, intent.aim_yaw, k)
		pitch = lerpf(pitch, intent.aim_pitch, k)
	else:
		var fov_scale := 1.0
		if camera != null and camera.fov > 1.0:
			fov_scale = camera.fov / maxf(1.0, Settings.fov_base)
		var sens := Settings.sensitivity * fov_scale
		yaw -= intent.look_delta.x * sens
		var dy := intent.look_delta.y * sens
		if Settings.invert_y:
			pitch += dy
		else:
			pitch -= dy
		pitch = clampf(pitch, -1.45, 1.45)
	rotation.y = yaw
	if head != null:
		head.rotation.x = pitch


func _apply_movement(delta: float) -> void:
	var frozen := Game.is_frozen()
	var move_input: Vector2 = Vector2.ZERO if frozen else intent.move_dir
	var wish := Vector3(move_input.x, 0.0, move_input.y).rotated(Vector3.UP, yaw)
	if wish.length() > 1.0:
		wish = wish.normalized()

	var want_crouch := (intent.wish_crouch and not frozen) or is_sliding()
	var ads := ads_frac()
	sprinting = (intent.wish_sprint and move_input.y < -0.1 and not want_crouch and ads < 0.4
		and is_on_floor() and not is_sliding() and not frozen)

	if not frozen and intent.wish_slide and not _slide_down and is_on_floor() and slide_cooldown <= 0.0:
		var hs := Vector2(velocity.x, velocity.z).length()
		if hs > 4.0 or sprinting:
			_start_slide()
	_slide_down = intent.wish_slide

	# The speed the intent is steering for, before the solver gets a say. A body pressed against
	# a riser resolves to almost no velocity, and a step paced off that figure holds it there
	# for half a second at a time, which stops the climb altogether.
	var want_speed := 0.0
	if slide_timer > 0.0:
		slide_timer = maxf(0.0, slide_timer - delta)
		var t := clampf(1.0 - slide_timer / SLIDE_DURATION, 0.0, 1.0)
		var spd := lerpf(SLIDE_SPEED, CROUCH_SPEED, t)
		velocity.x = slide_dir.x * spd
		velocity.z = slide_dir.z * spd
		want_speed = spd
	else:
		var speed_scale := class_def.speed_mult * stats.move_mult * speed_multiplier()
		var target := WALK_SPEED * speed_scale
		if sprinting:
			target = SPRINT_SPEED * speed_scale
		elif want_crouch:
			target = CROUCH_SPEED * speed_scale
		if ads > 0.2:
			target *= ADS_MULT
		want_speed = target * wish.length()
		var accel := ACCEL_GROUND if is_on_floor() else ACCEL_AIR
		var horiz := Vector3(velocity.x, 0.0, velocity.z)
		horiz = horiz.move_toward(wish * target, accel * delta)
		velocity.x = horiz.x
		velocity.z = horiz.z
	slide_cooldown = maxf(0.0, slide_cooldown - delta)

	if not frozen and intent.wish_jump and not _jump_down and is_on_floor() and not want_crouch:
		velocity.y = JUMP_VELOCITY
		if slide_timer > 0.0:
			slide_timer = 0.0
	_jump_down = intent.wish_jump

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
		_fall_speed = maxf(_fall_speed, -velocity.y)

	# The run the body asked for, read before the slide: it is the direction a riser has to
	# stand across to be a step rather than a wall to slide along.
	var asked := Vector3(velocity.x, 0.0, velocity.z) * delta
	move_and_slide()
	# The balance of the last step is worked off while the body walks the tread.
	_step_hold = maxf(0.0, _step_hold - delta)
	if is_on_floor():
		_step_up(asked, want_speed)

	if is_on_floor() and not _was_on_floor:
		if _fall_speed > 5.0 and camera != null:
			camera.add_trauma(clampf(_fall_speed * 0.02, 0.0, 0.3))
		if _fall_speed > 3.5:
			Audio.play_3d("land", global_position, -10.0)
		_fall_speed = 0.0
	_was_on_floor = is_on_floor()

	_current_speed = Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and _current_speed > 0.6 and slide_timer <= 0.0:
		_step_accum += _current_speed * delta
		var stride := 2.4 if sprinting else 3.2
		if _step_accum >= stride:
			_step_accum = 0.0
			_play_footstep()


## Walks up a riser instead of stopping dead against it, which is what lets a body climb a
## flight of stairs without jumping. The trigger is the riser itself: a body walking at an
## angle only loses the part of its run that goes into the wall, so no measure of "did the
## solver cut this frame short" fires, and steering at the stairs (or along a stairwell,
## where the flight itself runs across the view) left the body sliding along the face and
## never climbing at all. What is measured instead is the wall the body ran into: if it
## stands across the run, the body rises clear of it, lands just past the face, and settles
## onto the surface found there.
##
## The landing is taken from the contact point, not from the frame's motion, so it is the
## same small step onto the tread however obliquely the riser was met. The lift and the
## stride both have to be clear, which is what keeps a chest-high wall a wall.
func _step_up(asked: Vector3, speed: float) -> void:
	var flat := Vector3(asked.x, 0.0, asked.z)
	if flat.length() < 0.0005 or _step_hold > 0.0:
		return
	var riser := _riser_under(flat.normalized())
	if riser.is_empty():
		return
	var out: Vector3 = riser["normal"]
	var contact: Vector3 = riser["position"]
	var start := global_transform
	var into := Vector3(-out.x, 0.0, -out.z).normalized()
	# The contact sits on the capsule's skin, so this is how far the face still is; the floor
	# of a radius keeps the landing on the tread even when the contact is reported short.
	var gap := maxf(0.0, Vector2(global_position.x - contact.x, global_position.z - contact.z).dot(Vector2(out.x, out.z)))
	var land := maxf(gap, CAPSULE_RADIUS) + STEP_LAND
	var step := into * land
	# The tread is found before the body moves: only the height actually being stepped has to
	# be clear, and lifting a whole STEP_HEIGHT under a low ceiling (the relay ramps come up
	# under the deck and the catwalk) refuses steps the body has room for.
	var probe := start.origin + Vector3.UP * STEP_HEIGHT + step
	var rise := _step_rise(probe, start.origin.y)
	if is_nan(rise):
		return
	# Only the riser actually being stepped has to fit over the body's head; the relay ramps
	# come up under the deck and the catwalk, where a whole STEP_HEIGHT of lift does not fit.
	if test_move(start, Vector3.UP * (rise + 0.02)):
		return
	var lifted := Transform3D(start.basis, start.origin + Vector3.UP * STEP_HEIGHT)
	# Clear on the way in at step height, or the body is being asked to step into something
	# taller than it can climb. This sweep stays at the full height, not the landing's: on a
	# narrow tread the capsule is wider than the step and would graze the riser ahead.
	if test_move(lifted, step):
		return
	var spot := start.origin + Vector3.UP * (rise + 0.02) + step
	# Stay on the tread: a landing that reaches into the riser ahead leaves the capsule inside
	# it, and the solver answers by shoving the body back off the step. The room still in front
	# is measured rather than assumed, so the landing follows the tread it lands on. Treads
	# narrower than the body have no such landing, and there the hold below sets the pace.
	var room := _step_room(spot, start.origin.y + rise, into)
	var trimmed := land + room - CAPSULE_RADIUS - 0.02
	if trimmed < land and trimmed >= CAPSULE_RADIUS + 0.04:
		step = into * trimmed
		spot = lifted.origin + step
		rise = _step_rise(spot, start.origin.y)
		if is_nan(rise) or test_move(lifted, step):
			return
	global_position = Vector3(spot.x, start.origin.y + rise + 0.02, spot.z)
	velocity.y = 0.0
	# The body takes the whole step at once; the eye is left behind for the camera to follow.
	_step_view = clampf(_step_view + rise, 0.0, STEP_HEIGHT)
	# And it pays for the ground it covered without walking it. A 0.35 m tread is met again on
	# the next frame otherwise, which is how the ramps came to be climbed at twice walking pace.
	# The cap keeps a creep into a stair from freezing the body for a second at a time.
	_step_hold = clampf(step.length() / maxf(speed, 0.5), 0.0, 0.25)


## How far the surface under a probe spot is above the feet, or NAN when there is no step
## there. A millimetre of it is the floor we came from, and anything above STEP_HEIGHT is a
## wall the body has no business climbing.
func _step_rise(spot: Vector3, feet: float) -> float:
	var query := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 0.02, spot - Vector3.UP * (STEP_HEIGHT + 0.02), Kit.WORLD_LAYER)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return NAN
	var rise: float = (hit["position"] as Vector3).y - feet
	if rise <= 0.01 or rise > STEP_HEIGHT:
		return NAN
	return rise


## How much tread is left in front of a landing spot, as the distance to the next riser. INF
## when the tread runs on further than the body is wide, because such a landing is clear.
func _step_room(spot: Vector3, surface: float, into: Vector3) -> float:
	var from := Vector3(spot.x, surface + 0.05, spot.z)
	var query := PhysicsRayQueryParameters3D.create(from, from + into * (CAPSULE_RADIUS + 0.1), Kit.WORLD_LAYER)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return INF
	return ((hit["position"] as Vector3) - from).length()


## The wall this frame's run ran into, or empty when the body is not pressed against one
## that stands across it. Sliding along a face gives a normal almost square to the run, which
## is the difference between walking up a stair and brushing past a wall.
func _riser_under(dir: Vector3) -> Dictionary:
	var best := {}
	var best_facing := STEP_FACING
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		var normal := col.get_normal()
		if normal.y < -0.9:
			continue
		# A riser is a surface with a horizontal part to it. A floor has almost none, and so
		# does the top edge of a tread, but the corner between a riser and a tread reads as an
		# edge contact on a capsule with a normal somewhere between the two — the ramps, whose
		# 0.35 m treads are narrower than the capsule, report 0.51 up and were being thrown out
		# as floors, which left the body pressed against a stair it would not climb.
		var flat := Vector3(normal.x, 0.0, normal.z)
		if flat.length() < 0.45:
			continue
		flat = flat.normalized()
		var facing := -flat.dot(dir)
		if facing > best_facing:
			best_facing = facing
			best = {"normal": flat, "position": col.get_position()}
	return best


func _start_slide() -> void:
	slide_timer = SLIDE_DURATION
	slide_cooldown = SLIDE_DURATION + SLIDE_COOLDOWN
	slide_dir = Vector3(velocity.x, 0.0, velocity.z).normalized()
	if slide_dir.length() < 0.1:
		slide_dir = -global_transform.basis.z
	velocity.x = slide_dir.x * SLIDE_SPEED
	velocity.z = slide_dir.z * SLIDE_SPEED
	Audio.play_3d("slide", global_position, -8.0)


## True when a standing capsule fits where the body is. Growing the collider inside
## geometry leaves the solver to resolve the overlap, and it resolves it by shoving the
## body: under a 1.5 m ceiling the pawn ended up 11 cm inside the floor slab, and in a
## tighter pocket it is dropped through the level. So the stance waits for headroom.
func has_headroom() -> bool:
	if not is_inside_tree() or not is_alive:
		return true
	var probe := CapsuleShape3D.new()
	# Slightly smaller than the body, so resting against a wall or a floor is not a hit.
	probe.radius = CAPSULE_RADIUS - 0.03
	probe.height = STAND_HEIGHT - 0.12
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = Transform3D(Basis.IDENTITY, global_position + Vector3.UP * (STAND_HEIGHT * 0.5))
	query.collision_mask = Kit.MOVE_MASK
	query.exclude = [get_rid()]
	query.margin = 0.01
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func _update_pose(delta: float) -> void:
	var want := 1.0 if (intent.wish_crouch or is_sliding()) else 0.0
	var target := want
	# Never stand up into a ceiling or a ledge: keep the crouched stance until the capsule
	# actually fits, then the usual rate carries it up.
	if want < crouch_frac and not has_headroom():
		target = crouch_frac
	crouch_frac = move_toward(crouch_frac, target, delta * 6.0)
	# The collider is rebuilt only when the height really changes: touching the shape every
	# physics frame made the physics server re-create it even while standing still.
	var height := lerpf(STAND_HEIGHT, CROUCH_HEIGHT, crouch_frac)
	if _shape != null and absf(_shape.height - height) > 0.0005:
		_shape.height = height
		if _collider != null:
			_collider.position.y = height * 0.5
	if head != null:
		head.position.y = lerpf(EYE_STAND, EYE_CROUCH, crouch_frac)
	# The view catches up with a step the collision body has already taken. The head node is
	# untouched, so the eye line, the aim ray and the headshot band stay on the body.
	_step_view = lerpf(_step_view, 0.0, 1.0 - exp(-STEP_SMOOTH * delta))
	if model != null:
		model.set_crouch(crouch_frac)
		model.set_aim_pitch(pitch)


func _handle_round_gates() -> void:
	# A callout is planning, not combat, so it goes out during the deploy freeze too: that is
	# when a squad most wants to say where it is going.
	if intent.wish_ping:
		intent.wish_ping = false
		Pings.request_ping(self)
	if abilities != null:
		# Held keys are fed every tick: the med beam is a channel, not a press.
		var held: Array = intent.ability_held
		var live := not Game.is_frozen()
		abilities.set_held(0, live and held.size() > 0 and bool(held[0]))
		abilities.set_held(1, live and held.size() > 1 and bool(held[1]))
		abilities.set_held(2, live and held.size() > 2 and bool(held[2]))
	if Game.is_frozen():
		return
	if intent.wish_ability >= 0:
		if abilities != null:
			abilities.use(intent.wish_ability)
		intent.wish_ability = -1
	if intent.wish_weapon >= 0:
		var index := int(intent.wish_weapon)
		if index == IntentSource.WEAPON_SWAP:
			index = 1 - active_weapon_index
		if equip(index) and Net.online and not multiplayer.is_server():
			Net.send_weapon(slot, index)
		intent.wish_weapon = -1
	if intent.wish_ultimate:
		if ultimate != null:
			ultimate.request()
		intent.wish_ultimate = false


func _recover_recoil(delta: float) -> void:
	if _recoil_recover.length() <= 0.01:
		return
	var step := _recoil_recover * minf(1.0, delta * 4.0)
	pitch = clampf(pitch - deg_to_rad(step.x), -1.45, 1.45)
	yaw -= deg_to_rad(step.y)
	_recoil_recover -= step


## Swaps the active weapon. Ammo, bloom and reload state belong to each Weapon, so
## holstering never refills or resets the gun you will come back to.
func equip(index: int) -> bool:
	if index < 0 or index >= weapons.size() or index == active_weapon_index:
		return false
	if not is_alive or Game.is_frozen():
		return false
	active_weapon_index = index
	stats = stats_primary if index == 0 else stats_secondary
	weapon = weapons[index]
	if weapon != null:
		weapon.ads_frac = 0.0
	swap_lock = SWAP_TIME
	for i in viewmodels.size():
		(viewmodels[i] as Node3D).visible = i == index
	if index < viewmodels.size():
		viewmodel = viewmodels[index]
	if model != null:
		model.set_weapon(stats)
	Events.weapon_swapped.emit(self, index)
	return true


func _play_footstep() -> void:
	var radius := 8.0
	if crouch_frac > 0.5:
		radius = 3.0
	elif sprinting:
		radius = 12.0
	if loadout != null and loadout.passive == "ghost":
		radius *= 0.65
	Game.report_noise(global_position, radius, self)
	Audio.play_3d("footstep", global_position, -18.0 if crouch_frac > 0.5 else -13.0, randf_range(0.9, 1.1))


# --- public interface used by weapons, abilities, AI and UI -------------------

func ads_frac() -> float:
	if weapon == null:
		return 0.0
	return weapon.ads_frac


func is_sliding() -> bool:
	return slide_timer > 0.0


func is_sprinting() -> bool:
	return sprinting


func is_crouching() -> bool:
	return crouch_frac > 0.5


## How far the camera should sit below the eye line while it catches up with a step.
func step_view_offset() -> float:
	return _step_view


func lateral_input() -> float:
	return intent.move_dir.x if intent != null else 0.0


func can_aim() -> bool:
	return is_alive and not is_sliding()


func stance_active() -> bool:
	return abilities != null and abilities.stance_active()


## Whether the current ability state forbids reloading (the mobile shield).
func reload_blocked() -> bool:
	return abilities != null and abilities.reload_blocked()


## Whether the current ability state forbids firing (precise deflection).
func firing_blocked() -> bool:
	return abilities != null and abilities.firing_blocked()


## Whether the carried weapon should be out of sight right now.
func gun_hidden() -> bool:
	return abilities != null and abilities.gun_hidden()


func add_speed_mod(id: String, mult: float, duration: float) -> void:
	_speed_mods[id] = {"mult": mult, "until": _now() + maxf(0.0, duration)}


func speed_multiplier() -> float:
	return _mod_product(_speed_mods)


func add_fire_rate_mod(id: String, mult: float, duration: float) -> void:
	_fire_rate_mods[id] = {"mult": mult, "until": _now() + maxf(0.0, duration)}


func fire_rate_multiplier() -> float:
	return _mod_product(_fire_rate_mods)


func add_damage_mod(id: String, mult: float, duration: float) -> void:
	_damage_mods[id] = {"mult": mult, "until": _now() + maxf(0.0, duration)}


func damage_multiplier() -> float:
	return _mod_product(_damage_mods)


func _mod_product(mods: Dictionary) -> float:
	var product := 1.0
	var now := _now()
	var stale: Array = []
	for id in mods.keys():
		var entry: Dictionary = mods[id]
		if float(entry["until"]) <= now:
			stale.append(id)
			continue
		product *= float(entry["mult"])
	for id in stale:
		mods.erase(id)
	return product


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## Keeps the carried weapon in step with the ability state on every peer: a deflecting
## Sentinel has nothing in their hands, so the viewmodel and the third-person gun go away.
func _sync_presentation() -> void:
	var hidden := gun_hidden()
	var first_person := camera != null and camera.current
	for i in viewmodels.size():
		var vm := viewmodels[i] as Node3D
		if vm != null:
			vm.visible = first_person and not hidden and i == active_weapon_index
	if model != null:
		model.set_gun_visible(not hidden)


func get_eye_position() -> Vector3:
	if head != null:
		return head.global_position
	return global_position + Vector3.UP * EYE_STAND


func get_head_position() -> Vector3:
	if head != null:
		return head.global_position
	return global_position + Vector3.UP * EYE_STAND


## Whether a hit at `hit_pos` landed on the head. Measured as a height band under the head
## node rather than as a distance to its centre: the head point sits inside the capsule, so
## a ray aimed at it always enters the surface 0.3-0.4 m away and a distance test can never
## register a headshot. Crouching moves the head node, so the band follows the pose.
func is_head_hit(hit_pos: Vector3) -> bool:
	if head == null:
		return false
	return hit_pos.y >= head.global_position.y - HEAD_BAND


func get_chest_position() -> Vector3:
	return global_position + Vector3.UP * (1.2 * lerpf(1.0, 0.72, crouch_frac))


func get_aim_direction() -> Vector3:
	if is_local and camera != null and camera.is_inside_tree():
		return -camera.global_transform.basis.z.normalized()
	if head != null:
		return -head.global_transform.basis.z.normalized()
	return -global_transform.basis.z.normalized()


func get_camera() -> Camera3D:
	return camera


func apply_recoil(vertical_deg: float, horizontal_deg: float) -> void:
	pitch = clampf(pitch + deg_to_rad(vertical_deg), -1.45, 1.45)
	yaw += deg_to_rad(horizontal_deg)
	_recoil_recover += Vector2(vertical_deg, horizontal_deg)
	if camera != null:
		camera.add_kick(clampf(vertical_deg * 0.08, 0.0, 0.6))


func on_fired() -> void:
	Game.report_noise(global_position, 26.0, self)
	if viewmodel != null:
		viewmodel.trigger_fire()
	Audio.play_3d(stats.fire_sound, get_eye_position(), -2.0, randf_range(0.95, 1.06))
	if model != null:
		model.flash_team_color()


func refill_ammo() -> void:
	for w in weapons:
		if w != null:
			w.refill()


## Trickles reserve rounds in, for the static field's passive resupply.
func add_ammo(amount: int) -> void:
	for w in weapons:
		if w != null:
			w.add_ammo(amount)


## Stops an in-flight reload, for the abilities that take the reload hand away.
func cancel_reload() -> void:
	for w in weapons:
		if w != null and w.reloading:
			w.cancel_reload()


## Restores hit points and returns the amount actually healed.
func heal(amount: float) -> float:
	if health == null or not is_alive:
		return 0.0
	return health.heal(amount)


## Returns the damage actually applied, so the shooter can print what landed.
func take_damage(amount: float, source: Pawn, headshot: bool = false, hit_pos: Vector3 = Vector3.ZERO) -> float:
	if not is_alive:
		return 0.0
	var applied := health.apply_damage(amount, source, headshot)
	if applied <= 0.0:
		return 0.0
	if source != null and source != self:
		source.damage_dealt += applied
		if source.ultimate != null:
			source.ultimate.add_damage(applied)
	if camera != null and is_local:
		camera.add_trauma(0.28 if headshot else 0.16)
		# The HUD's damage marker needs to know which way to point. Only the pawn that owns
		# this screen reports, so a teammate's wound never draws on the local HUD.
		var from := damage_direction(source, hit_pos)
		if from != Vector3.ZERO:
			Events.damage_direction.emit(from, headshot)
	Events.pawn_damaged.emit(self, applied, headshot)
	return applied


## Unit direction a hit came from, for the HUD's marker. The impact point is the honest
## answer, but an area hit or a self-referencing hit lands on the victim itself, so
## anything inside 1.5 m falls back to the attacker's chest. Height is halved: a shot from
## the catwalk should read as coming from that side of the crosshair, not from overhead.
func damage_direction(source: Pawn, hit_pos: Vector3) -> Vector3:
	var from := hit_pos
	if from == Vector3.ZERO or from.distance_to(global_position) < 1.5:
		if source == null or source == self:
			return Vector3.ZERO
		from = source.get_chest_position()
	var dir := from - get_eye_position()
	if dir.length() < 0.05:
		return Vector3.ZERO
	dir.y *= 0.5
	return dir.normalized()


func _on_health_died(killer: Node) -> void:
	die(killer as Pawn, "shot")


func die(killer: Pawn, cause: String = "shot") -> void:
	if not is_alive:
		return
	is_alive = false
	deaths += 1
	if camera != null:
		camera.current = false
	if viewmodel != null:
		viewmodel.visible = false
	if model != null:
		model.set_dead()
	for w in weapons:
		if w != null:
			w.set_process(false)
	if abilities != null:
		# A dead player must not keep showing armed Blighted Rounds over the spectate view.
		abilities.cancel_blight()
		abilities.set_process(false)
	if ultimate != null:
		ultimate.set_process(false)
	collision_layer = 0
	collision_mask = Kit.WORLD_LAYER
	velocity = Vector3.ZERO
	if health != null and health.is_alive():
		health.kill(killer)
	if killer != null and killer != self:
		killer.kills += 1
	died.emit(self, killer, cause)
	Events.pawn_died.emit(self, killer)
	Game.on_pawn_died(self, killer, cause)


func set_camera_active(active: bool) -> void:
	if camera == null:
		return
	var first_person := active and is_alive
	camera.current = first_person
	for i in viewmodels.size():
		(viewmodels[i] as Node3D).visible = first_person and i == active_weapon_index
	if model != null:
		# Otherwise the owner sees the inside of their own helmet and chest, which
		# floods the screen with the visor's emissive material.
		model.visible = not first_person


func is_revealed_to(viewer_team: int) -> bool:
	if team == viewer_team:
		return false
	return Time.get_ticks_msec() / 1000.0 < revealed_until


func is_marked() -> bool:
	return Time.get_ticks_msec() / 1000.0 < marked_until
