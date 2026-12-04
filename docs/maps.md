# Maps

Eleven arenas, all built from the same brush kit, the same spawn rules and one navigation bake.
A map is data plus brushes: `map/arena.gd` (`Arena`) owns the environment, merged geometry,
spawns, health packs, the bake, cover spots and lanes; a builder supplies `map_spec()` and
`_brushes()`. `map/blueprint.gd` is the vocabulary (`slab`, `block`, `wall`, `flight`, `ramp`,
`rail`, `panel`, `crate`, `trim`, `spawn_room`), and `map/kit.gd` turns brushes into merged
meshes per material, tinted by the map's theme.

`tests/run_tests.gd -- --maps-only` proves every shipped map: nav connects the spawns, every
segment anchor is reachable from both spawns, every health pack sits on a floor, is
nav-reachable and spread out, no bay can be shot into from the other, the perimeter is sealed,
and the segment data names all five classes.

## Roster

| Map | Size | Theme | Bias | Segments | Packs |
|---|---|---|---|---|---|
| Foundry | 64 × 64 | — | V + R | deck, catwalk, underpass, west tunnel, loading bay | 5 |
| Relay Station | 56 × 56 | relay | S + R | Dish Lane, Tower Core, Ring Catwalk, Comms Basement, Antenna Roost | 6 |
| Dune Vault | 80 × 80 | dune | S + V | West Ridge, Vault Gate, Container Maze, Berm Trench, Vault Roof | 6 |
| Cold Storage | 64 × 56 | cold | V + Su | Long Aisle, Blast Freezer, Dock Offices, Forklift Bay, Cold Corridor | 6 |
| Transit Hub | 72 × 48 | transit | R + Su | Platform, Track Bed, Concourse, Mezzanine, Service Link | 6 |
| Vertigo Shaft | 56 × 56 | vertigo | R + W | Ground Ring, Shaft Bridges, Level 3 Gallery, Pump Room, Rail Drops | 7 |
| Solar Array | 72 × 72 | solar | S + R | Panel Aisles, Maintenance Shed, Inverter Yard, Cooling Trench, Control Deck | 7 |
| Reactor Ring | 64 × 64 | reactor | V + W | Ring Corridor, Core Access, Cooling Gallery, Pump Basement, Control Booth | 7 |
| Skyline Terrace | 60 × 60 | skyline | R + S | Plaza, High Walk, Terrace Nest, Service Deck, Roof Garden | 7 |
| Icebreaker | 72 × 60 | ice | V + R | Bow Lane, Engine Room, Cargo Hold, Stern Winch, Bridge Deck | 6 |
| Signal Trench | 68 × 68 | trench | V + Su | Trench Run, Ridge Line, Bunker, Antenna Field, Culvert | 7 |

The menu's ARENA row cycles the roster; the choice persists in `Settings.map_id`. Online, the
host's map id travels in the match-state payload and clients rebuild their arena during
LOADOUT, before the spawn payload arrives, so a map never swaps under a live round.

## Segment grammar

Each segment is one of seven shapes, chosen so the five classes always have a place to shine:

| Tag | Shape | Favours |
|---|---|---|
| `LN` | Long lane, 45–90 m, low cover every 12–18 m | Sentinel |
| `CQ` | Room up to 12 m with three entrances | Vanguard |
| `LP` | Loop around a solid mass | Ranger rotations |
| `TR` | Covered trench, underpass or low corridor, 2.6–3 m of head | Vanguard / Ranger |
| `RS` | Roost at +2.4 to +4.8 m, one stair in and one drop out | Sentinel / Support |
| `PK` | Sustain pocket, 6–12 m, two exits and a pack inside | Warden / Support |
| `BR` | Bridge over a lower floor | Contested |

Every map names all five classes across its five segments, with a two-class bias. Segments are
data in `map_spec()`, so the tests prove the tailoring instead of asserting it: each anchor must
be reachable from both spawns and have a health pack within 20 m.

## Geometry rules

- Floors are 1 m slabs with the **top** at the requested height, so ground is exactly y = 0.
- Levels sit at 0, 2.4, 4.8 and 7.2 m. Doors are at least 2.4 m wide, corridors at least 3 m
  (the nav agent radius is 0.5 m), head room at least 2.6 m where people walk.
- Cover is 1.2 m (safe crouched) or 2.0 m (safe standing); rails are 1.1 m, above the 0.61 m
  jump apex, so a railed edge is a real edge.
- **Vertical links are ramps of 0.2 m treads, never 0.5 m stairs.** The bake's cell height is
  0.25 m, so a fine ramp rasterises as one slope; a stair can leave a seam between its top
  tread and the floor. Keep a ramp under about 25°: steeper links bake as a stack of ledges the
  agent refuses to climb.
- A ramp must **end at the lip of the surface it serves** — flush with a wall top, exactly on a
  platform edge, or buried 0.2 m under a floor slab. A ramp that runs *under* a slab it is
  trying to reach loses its head room and the bake deletes it, and a ramp that stops short
  turns a trench into a one-way pit.
- Two walkable tops must not be coplanar: a bridge lapping a roof sits 5 cm proud of it, or the
  bake leaves degenerate cells at the seam and the bridge becomes an island.
- Spawn bays are sealed rooms with one flank door each (`Blueprint.spawn_room`). Both bays open
  to their own side, so a straight ray can never travel from one bay into the other; the tests
  fire every eye-height pair to prove it.
- Falling is never fatal: no kill zones, and every lower floor catches.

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
- Both flights are walked, not jumped: `Pawn.STEP_HEIGHT` (0.75 m, the same height the nav
  bake lets a bot climb) carries a body up each riser while it holds forward. The step is
  triggered by the riser the body actually ran into (`Pawn._riser_under`), not by how much
  of the frame's run the solver cut: the old rule only fired square on, so an oblique
  approach slid along the face without climbing at all.
- A step covers ground the body did not walk, so `Pawn` charges it back as a hold
  (`_step_hold`, the distance over the speed being steered) and trims the landing to the tread
  found ahead. Without both, Relay Station's 0.43 m and 0.35 m treads are met again on the
  next frame and the ramps are climbed at 12 m/s in 0.2-0.4 m hops instead of at walking pace.
  `tests/run_tests.gd` (`_test_stairs`, `_test_ramps`) walks both arena flights square on and
  steered 20° off the riser, both relay ramps, checks that a 1.2 m cover panel still stops the
  body, and that the step height matches the baked `agent_max_climb`.
- The relay ramps are the other shape of the same problem: 0.2 m risers on treads as narrow
  as 0.35 m, both under the capsule's 0.8 m width, so the body meets every riser at a tread
  edge and the contact normal comes back with half of it pointing up. The step's
  "is this a riser" test therefore reads the normal's horizontal part rather than rejecting
  anything with a vertical one, or the ramps stay unclimbable — the comms basement had no way
  out and the deck no way up.
- The staircase treads are solid blocks from the floor to their top, not slabs hanging over
  it. With 0.6 m slabs the upper treads left a crouch-height crawlspace underneath, and that
  was the one spot in the arena where a sliding body could share space with level geometry.
- Each spawn bay is sealed toward the pit, so the opening seconds are a rotation, not a spawn
  trade. `tests/run_tests.gd` (`_test_spawn_sightlines`, generalised over every map's bay grid)
  fires from every bay point to every enemy bay point at five shot heights and fails on a clear
  line.
- The bay reads without a sign: the blast wall uses the matte `wall` material, each wall end
  carries a lit jamb strip, a dim lintel line runs under the top edge, and floor guides run
  from the spawn line out through each corner door.

## Relay Station

56 × 56 m, vertical, Sentinel + Ranger. A tower core on a 2.4 m deck, a ring catwalk at 4.8 m,
a comms basement at −2.4 m and the antenna roost on the catwalk's north-east platform. The dish
lane is the long read (50 m); the basement is the S-bend that breaks it. The tower itself is a
landmark, not a floor: a 7.2 m roof over a 10 m core needs a 35 m ramp, and every version of
that left the roof an island, so the recon perch is the built-out catwalk corner instead.

## Dune Vault

80 × 80 m of open sky, Sentinel + Vanguard. The west ridge is a 60 m berm lane, the vault is a
sealed room with three doors and a walkable roof at 2.4 m, the container maze is Warden's
close-quarters loop, and the berm trench is a 2.6 m cut with one ramp in and walls on three
sides. The roof is reached by two ramps that end flush on the wall tops.

## Cold Storage

64 × 56 m freezer block, Vanguard + Support. A 46 m rack aisle with pallet gaps, a blast
freezer with two doors, dock offices over the west side at 2.4 m, a forklift loop round a
central mass, and a 2.6 m cold corridor between the bay front and the aisle. The corridor sits
clear of both spawn doors: a roofed run that clips a bay front can drop a team's only exit.

## Transit Hub

72 × 48 m station, Ranger + Support. A 44 m platform with columns every 8 m, a 60 m track bed
2.4 m down with a ramp at each end and a roofed middle, a concourse with two doors, a mezzanine
at 2.4 m and a low service link. The track is the map's soft-lock risk, so both ends climb out
and the middle is covered from above.

## Vertigo Shaft

56 × 56 m, Ranger + Warden. A sealed core you orbit, two bridges at 2.4 m over the ring, a high
platform at 4.8 m that sees both of them, a gallery under a 2.7 m roof and a pump room 2.4 m
down with two ramps and four blind corners. The core has its own ground ramp as well as the
bridges, so it is never reachable only across one.

## Solar Array

72 × 72 m, Sentinel + Ranger. Ten 40 m panel rows with 4 m aisles between them, a shed with a
3 m door, an inverter yard to sustain in, a cooling trench cut across the south with the ramp
ending on its lip, and a control deck at 4.8 m with one long ramp along the west wall.

## Reactor Ring

64 × 64 m, Vanguard + Warden. A sealed 16 m core with pipework round it, an inner gallery at
2.4 m with two ramps, a corner access room with a door on each open face, a pump basement 2.4 m
down with two ramps and a control booth at 4.8 m. No sightline crosses the core, so the ring is
always a rotation.

## Skyline Terrace

60 × 60 m rooftop, Ranger + Sentinel. A planters-and-open-floor plaza, three high walks at
4.8 m (two spans and a crossing) reached by ramps that approach a walk edge square on, a terrace
nest at 2.4 m watching the east spans, a service deck under a 2.9 m roof, and a roof garden at
4.8 m whose ramp runs in the lane west of both walks.

## Icebreaker

72 × 60 m of ship deck, Vanguard + Ranger. A spine lane past stacked containers, an engine room
you can clear and then hold the roof of, a cargo hold 4 m down with two long ramps, a winch
pocket on the stern and the bridge at 4.8 m on a tower with a 12 m ramp.

## Signal Trench

68 × 68 m, Vanguard + Support. A 36 m trench 2.6 m deep with one side ramp out of each half,
an L-shaped floor notch where each ramp surfaces, a ridge line at 2.4 m firing down the trench,
a 12 × 10 bunker with two doors, a mast field for pole cover and a roofed culvert linking the
ridge's north and south ends.

## Adding a map

1. Create `map/<name>.gd` extending `Arena` with `map_spec()` (spawns, bay samples, packs,
   segments, lanes, theme, accents) and `_brushes()` (geometry from `Blueprint`).
2. Build the shell with `Blueprint.perimeter`, both `Blueprint.spawn_room` bays, and the cover
   list returned by a static `cover_data()` so bots and geometry share one source of truth.
3. Register the entry in `map/map_catalog.gd` (`status: "shipped"`, `script`, `theme`, `brief`).
4. Verify: `"$GODOT" --headless --path . res://tests/tests.tscn -- --maps-only`. A map that
   strands a player, floats a pack, opens the perimeter or forgets a class fails by name.
