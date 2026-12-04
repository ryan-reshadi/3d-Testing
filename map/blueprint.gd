class_name Blueprint
extends RefCounted
## Static brush primitives for arena builders. Every map composes the same shapes, so a wall
## in one arena is a wall in all ten: same thickness, same height, same material families.
##
## Conventions that keep the maps coherent and walkable:
## - A floor brush is a 1 m slab with its TOP at the requested `y`, so y=0 is the ground.
## - Stairs are full blocks from the floor to their own top, with 0.5 m risers: the jump apex
##   is 0.61 m and the nav bake climbs 0.75 m, so a ledge without a flight is never a route.
## - A bay is sealed toward the centre and lit through one flank door, so a straight ray can
##   never travel from one spawn room into the other (see `spawn_room`).

const WALL_H := 8.0
const THICK := 1.5
const BAY_H := 3.4
const BAY_DEPTH := 8.0
const BAY_HALF_X := 7.0
const DOOR_W := 2.4


## A floor slab whose top sits at `y`.
static func slab(x: float, z: float, w: float, d: float, y: float = 0.0, mat: String = "floor", thick: float = 1.0) -> Dictionary:
	return {"pos": Vector3(x, y - thick * 0.5, z), "size": Vector3(w, thick, d), "mat": mat}


## A block addressed by its centre.
static func box(x: float, y: float, z: float, w: float, h: float, d: float, mat: String = "wall", collide: bool = true) -> Dictionary:
	return {"pos": Vector3(x, y, z), "size": Vector3(w, h, d), "mat": mat, "collide": collide}


## A block whose bottom sits at `y_bottom` (walls, treads, containers).
static func block(x: float, z: float, w: float, d: float, y_bottom: float, h: float, mat: String = "wall") -> Dictionary:
	return {"pos": Vector3(x, y_bottom + h * 0.5, z), "size": Vector3(w, h, d), "mat": mat}


static func wall(x: float, z: float, w: float, d: float, h: float = WALL_H, y: float = 0.0, mat: String = "wall") -> Dictionary:
	return block(x, z, w, d, y, h, mat)


## Four 8 m walls around a rectangle, thick enough that a body cannot clip the seam.
static func perimeter(half: Vector2, h: float = WALL_H, mat: String = "wall") -> Array:
	var t := THICK
	return [
		wall(0.0, half.y + t * 0.5, (half.x + t) * 2.0, t, h, 0.0, mat),
		wall(0.0, -half.y - t * 0.5, (half.x + t) * 2.0, t, h, 0.0, mat),
		wall(-half.x - t * 0.5, 0.0, t, (half.y + t) * 2.0, h, 0.0, mat),
		wall(half.x + t * 0.5, 0.0, t, (half.y + t) * 2.0, h, 0.0, mat),
	]


## An axis-aligned flight of solid treads. `dir` must be one of the four cardinal directions;
## `start` is the centre of the first tread's outer edge.
static func flight(start: Vector3, dir: Vector3, steps: int, tread: float, width: float, y_bottom: float, y_top: float, mat: String = "catwalk") -> Array:
	var out: Array = []
	if steps <= 0:
		return out
	var d := dir.normalized()
	var side := d.cross(Vector3.UP).normalized()
	var rise := (y_top - y_bottom) / float(steps)
	for i in steps:
		var top: float = y_bottom + rise * float(i + 1)
		var center: Vector3 = start + d * (tread * (float(i) + 0.5))
		var h: float = maxf(0.1, top - y_bottom)
		var size := Vector3(
			absf(d.x) * tread + absf(side.x) * width,
			h,
			absf(d.z) * tread + absf(side.z) * width
		)
		out.append({"pos": Vector3(center.x, y_bottom + h * 0.5, center.z), "size": size, "mat": mat})
	return out


## A ramp built from fine treads. Every riser is 0.2 m, under the bake's 0.25 m cell height, so
## the navigation mesh rasterises one continuous slope instead of a stack of surfaces it may
## refuse to link across. Use this for vertical links: a 0.5 m stair can leave a seam between
## the top tread and the floor.
const RAMP_RISE := 0.2


static func ramp(start: Vector3, dir: Vector3, length: float, width: float, y_bottom: float, y_top: float, mat: String = "catwalk") -> Array:
	var rise := absf(y_top - y_bottom)
	var steps := maxi(1, int(ceil(rise / RAMP_RISE)))
	return flight(start, dir, steps, length / float(steps), width, y_bottom, y_top, mat)


## A waist-high parapet. 1.1 m is above the 0.61 m jump apex, so a railed edge is a real edge.
static func rail(x: float, z: float, w: float, d: float, y: float = 0.0, mat: String = "panel") -> Dictionary:
	return block(x, z, w, d, y, 1.1, mat)


## A crouch-safe cover panel (1.2 m): a body behind it is safe crouched, exposed standing.
static func panel(x: float, z: float, w: float, d: float, y: float = 0.0) -> Dictionary:
	return block(x, z, w, d, y, 1.2, "panel")


## A standing-safe crate block.
static func crate(x: float, z: float, size: float = 2.0, y: float = 0.0, mat: String = "crate") -> Dictionary:
	return block(x, z, size, size, y, size, mat)


## A floor wayfinding strip laid on the surface at `y`.
static func trim(x: float, z: float, w: float, d: float, y: float = 0.02, mat: String = "trim") -> Dictionary:
	return box(x, y, z, w, 0.04, d, mat, false)


## A sealed spawn bay with one door on the flank. Returns the brushes, the four spawn
## transforms and the sample points the sightline test fires from.
##
## Door orientation is the safety argument: both bays open toward their own flank, so any ray
## that leaves a bay has a positive (or negative) X component for good and can never enter the
## other bay, whose only opening faces the opposite way.
static func spawn_room(half: Vector2, team: int, door_sign: float) -> Dictionary:
	var zs := 1.0 if team == 0 else -1.0
	var back: float = half.y * zs
	var mid: float = back - zs * BAY_DEPTH * 0.5
	var front: float = back - zs * BAY_DEPTH
	var room_w := BAY_HALF_X * 2.0 + 1.6
	var b: Array = []
	b.append(slab(0.0, mid, room_w, BAY_DEPTH + 0.4, 0.0, "floor"))
	# Inner wall: the face a player looks at from the spawn line.
	b.append(block(0.0, front - zs * 0.4, room_w, 0.8, -0.5, BAY_H + 0.6, "wall"))
	# Closed side.
	b.append(block(-door_sign * (BAY_HALF_X + 0.4), mid, 0.8, BAY_DEPTH, -0.5, BAY_H + 0.6, "wall"))
	# Door wall: long segment toward the centre, short jamb toward the back wall.
	var door_lo: float = back - zs * 3.6
	var door_hi: float = back - zs * 1.2
	var seg_a: float = absf(door_lo - front)
	var seg_b: float = absf(back - door_hi)
	b.append(block(door_sign * (BAY_HALF_X + 0.4), (front + door_lo) * 0.5, 0.8, seg_a, -0.5, BAY_H + 0.6, "wall"))
	b.append(block(door_sign * (BAY_HALF_X + 0.4), (door_hi + back) * 0.5, 0.8, seg_b + 0.2, -0.5, BAY_H + 0.6, "wall"))
	# Solid lid: nothing on a roost or catwalk can look down into a spawn line.
	b.append(box(0.0, BAY_H + 0.2, mid, room_w, 0.4, BAY_DEPTH + 0.8, "panel"))
	# Lit jamb strips so the single exit reads from the spawn.
	b.append(trim(door_sign * (BAY_HALF_X + 0.82), (door_lo + door_hi) * 0.5, 0.08, DOOR_W, 0.3, "trim"))

	var yaw := -door_sign * PI * 0.5
	var spawn_z: float = back - zs * 6.0
	var spawns: Array = []
	for x in [-4.5, -1.5, 1.5, 4.5]:
		spawns.append(Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0.0, spawn_z)))

	var samples: Array = []
	for x in [-5.0, -2.5, 0.0, 2.5, 5.0]:
		for d in [2.6, 3.8, 5.4, 7.0]:
			samples.append(Vector3(x, 0.0, back - zs * d))
	for t in spawns:
		samples.append((t as Transform3D).origin)
	return {"brushes": b, "spawns": spawns, "samples": samples}
