# Maps

## Foundry (shipped)

64 × 64 m arena, symmetric enough for two spawns and asymmetric enough to reward recon.
Built by `map/foundry.gd` from a brush list, merged per material, with a `NavigationMesh`
baked at boot from collision shapes.

```
        north spawn (Ember, z = -27)
   ┌──────────────┬────┬──────────────┐
   │  W tunnel    │deck│  E loading  │
   │  (covered)   │cat-│   bay       │
   │              │walk│  containers │
   ├──────────────┴────┴──────────────┤
   │      south spawn (Azure, +27)   │
   └─────────────────────────────────┘
      bridge over the deck, underpass under it
```

Coordinates that matter:

| Element | Position |
|---|---|
| Floor level | y = 0 |
| Centre deck | x ∈ [−12, 12], z ∈ [−8, 8], floor at y = 0 (the old pit, filled) |
| Catwalk | x ∈ [−3.5, 3.5], top y = 2.4, stairs at |z| 8–12 (solid treads, 0.6 m rises) |
| Stairwells | x ∈ [−11, −5] and [5, 11], z ∈ [−3, 3]; eight 0.5 m risers, 0.75 m treads, 4 m down |
| Underpass | x ∈ [−11.5, 11.5], z ∈ [−4, 4]; floor y = −4, ceiling is the deck underside at y = −1 |
| West tunnel | x ≈ −22, roofed at y = 4.6, long cover box down the middle |
| East loading bay | container stacks at x 19–28, one climbable tier |
| Lane dividers | walls at x = ±13, gaps at |z| < 10 (the flank connectors) |
| Spawn bays | blast wall across each mouth at |z| = 21.5 (x ∈ [−9, 9], 3.4 m tall), side pillars at x = ±9, |z| 24.75–32.75; the two doors are the corner gaps between them |

Lane waypoints handed to the AI director: `(−20, 0, 0)`, `(0, 2.4, 0)`, `(20, 0, 2)`.

### Design intent

- Three surface routes with different risk: the west tunnel is dark and close (shotgun/SMG),
  the catwalk is exposed but central (DMR/sniper), the loading bay is cover-dense vertical play.
- The middle used to be a pit open to the void, which made the catwalk the only way over it
  and turned every rotation into a jump or a detour. It is a deck at floor level now, so the
  bridge is an overpass worth holding instead of a toll gate, and a squad can contest the
  centre on foot.
- The underpass is the close-quarters route the deck made room for: 3 m of headroom, 8 m wide,
  with a crate island and four pillars so it is a room rather than a lane. Both stairwells
  are inside the deck, so entering is a visible commitment and holding a landing holds the
  room; the corridor connects the two landings, which gives an SMG or shotgun a crossing the
  long lanes and the bridge cannot watch.
- Stairwell flights descend from the deck's outer edge inward, so both landings open into the
  corridor. Treads are blocks from the corridor floor to their top, the same rule as the
  bridge stairs, so there is no space to crawl under one.
- Both flights are walked, not jumped: `Pawn.STEP_HEIGHT` (0.75 m, the same height the nav
  bake lets a bot climb) carries a body up each 0.5 m and 0.6 m riser while it holds
  forward. The collision body snaps to each tread and the camera trails it for a few frames
  (`Pawn.step_view_offset()`), so a flight reads as a rise instead of a stutter.
  `tests/run_tests.gd` (`_test_stairs`) walks both flights, checks that a 1.2 m cover panel
  still stops the body, and that the step height matches the baked `agent_max_climb`.
- The staircase treads are solid blocks from the floor to their top, not slabs hanging over
  it. With 0.6 m slabs the upper treads left a crouch-height crawlspace underneath, and that
  was the one spot in the arena where a sliding body could share space with level geometry
  (a sweep of every walkable surface found it and nothing else). A full block has no space
  to get into, so the map does not lean on the stance rule to keep a body out of a tread.
- Two flank connectors exist so a squad that holds one lane can still be broken from the side.
- Each spawn bay is sealed toward the pit. A pawn in a bay can see only its own wall and the
  sky above it: no standing, crouched or moving shot reaches the enemy bay, so the opening
  seconds are a rotation, not a spawn trade. The doors sit at the front corners behind the
  pillars, so leaving costs a turn rather than a straight run down the middle lane.
  `tests/run_tests.gd` (`_test_spawn_sightlines`) fires a ray from every bay point to every
  enemy bay point at five shot heights and fails if any of them is clear.
- The bay reads without a sign: the blast wall uses the matte `wall` material (a bay has one
  omni light and no reflection probe, so the metallic `panel` family renders as a black slab),
  each wall end carries a lit jamb strip on the bay-facing side, a dim lintel line runs under
  the top edge, and floor guides run from the spawn line out through each corner door.
  `tests/spawn_review.gd` captures that view from all four spawns and walks a pawn out of
  every bay through the real controller and collision.

## Relay Station (planned)

56 × 56 m, two hard lanes, three floors. A comms tower in the middle with a breakable-feeling
catwalk ring, server racks as cover, and one long drop shaft that connects all floors.
Vertical play is the point: the Sentinel's recon pulse and the Warden's drone matter more than
raw aim.

Implementation needs: a new `map/relay_station.gd` builder (same `Kit` brush API), spawn
transforms, three lane waypoints, and a nav bake. `map/map_catalog.gd` already lists it.

## Dune Vault (planned)

80 × 80 m, three lanes, open sky, long sightlines broken by half-buried containers and sand
berms. The counter to Foundry's tightness: sniper duels and long rotations, so the round clock
becomes the pressure.

Implementation needs: builder, spawns, lanes, and either a baked directional light or a
daylight environment override.

## Adding a map

1. Create `map/<name>.gd` extending `Node3D` with `build()`, `spawn_transform()`,
   `spawn_center()` and `lane_points()` (Foundry is the reference).
2. Reuse `Kit.build_brushes` for geometry so materials, collision and nav baking work
   unchanged.
3. Register the entry in `map/map_catalog.gd` and add it to the map picker when one exists.
4. Bake check: `NavigationServer3D.map_get_path()` between both spawn centres must return at
   least one path point — the test suite already does this for Foundry.
