# NULL SECTOR

A 4v4, one-life, round-based tactical shooter/RPG for **Godot 4.7.2**.
Rainbow Six pacing and operator identity, Destiny class fantasy, sci-fi industrial art.
Every mesh, texture, sound and effect in the project is generated in-repo.

## Run it

Open `project.godot` in Godot 4.7 and press **F5**, or from a shell:

```bash
godot --path . # editor
godot --path . res://scenes/main.tscn
```

From the menu:

- **OFFLINE — 4v4 vs BOTS**: local match, three bot teammates and four bot opponents.
- **HOST MATCH (LAN)**: listens on UDP `7777`.
- **JOIN**: enter the host's address (same `7777`).
- **ARENA ‹ ›**: class-agnostic picker over eleven maps, from the 56 m Relay Station shaft
to the 80 m Dune Vault; the choice is saved and travels to LAN clients in the match state.
  See [docs/maps.md](docs/maps.md) for the roster, the segment grammar and the geometry rules.

## Controls

| Action | Input |
|---|---|
| Move | `WASD` |
| Sprint / Crouch / Slide | `Shift` / `Ctrl` / `C` |
| Jump | `Space` |
| Fire / Aim down sights | `LMB` / `RMB` |
| Ping a spot or an enemy | `MMB` (also while spectating) |
| Reload | `R` |
| Abilities | `Q`, `E` |
| Quick Med | `V` |
| Ultimate | `G` |
| Swap / select weapon | `X` / `1`, `2` |
| Scoreboard | `Tab` (hold) |
| Pause | `Esc` |
| AI debug overlay | `F3` |
| Cycle spectate (when dead) | `LMB` |

The cursor is captured during play; the crosshair is the only pointer. `Esc` releases it.

## Rules

One life per player, no respawns, no revives. Best of seven rounds (first to four).
A round ends when one team is eliminated, or on the 2:30 clock: most players alive wins,
then combined remaining health, then the round replays. Three-second deploy freeze at the
start of each round. Abilities run on a per-slot cooldown of about twenty seconds rather than
a fixed number of uses. Each class also picks one of two
ultimates: the meter fills from the round clock and gains extra from damage actually dealt,
and it resets at the start of every round. The Support class fires heals instead of bullets:
its weapons mend teammates and cannot hurt anyone, and healing charges its ultimate the way
damage charges everyone else's. Each class carries a primary and a secondary
weapon, each with its own attachment set and its own reserve of ammo. Every arena carries five to seven
health packs built into its layout, at least one per named segment: walking over one restores
50 HP, and it returns after 25 seconds. Health still does not regenerate.

Death puts you in a spectator camera on your squad until the round ends, and you stay on
comms while you are there: a ping goes out from the camera, wherever the teammate you are
riding is looking, and the squad's callouts stay on your screen. Joining mid-round spectates until the next round; disconnecting hands
your pawn to a bot instantly, keeping your health and position.

Every match ends on an after-action report: the scoreline, one chip per round played, the
match MVP and both squads' kills, deaths and damage. An online guest reads the host's totals,
so every screen tells the same story.

## Verify it

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"

# Full suite: content, TTK math, loadouts, movement/ADS, UI construction and drawing,
# audio assets, a real 4v4 bot round on the baked map, and a best-of-7 played to four wins.
"$GODOT" --headless --path . res://tests/tests.tscn

# Drives a live pawn with synthetic keyboard/mouse events (translation, sprint,
# crouch, slide, jump, fire, ADS, Esc) and asserts the observed state.
"$GODOT" --headless --path . res://tests/input_drive.tscn

# A full 4v4 bot match on Foundry, played to a recorded four-win winner: deploy
# freeze, one life, ability cooldowns, mid-round join and disconnect, plus
# the three timeout resolutions. Fixed 60 fps so the 2:30 clock costs no wall time.
"$GODOT" --headless --path . --fixed-fps 60 res://tests/match_run.tscn

# Every weapon in the live viewmodel, hip and aimed, through the shipping HUD.
# Asserts the sight line lands on the reticle and writes artifacts/render/w_*.png.
# Needs a display, so do not pass --headless.
"$GODOT" --path . res://tests/weapon_live_capture.tscn --resolution 1280x720

# Two-process network handshake plus a live round with a synced remote pawn.
bash tests/net_smoke.sh

# Renders the real scene offscreen and saves a PNG per screen (menu, loadout,
# live HUD, ADS, death). Needs a display, so do not pass --headless.
"$GODOT" --path . res://tests/render_capture.tscn --resolution 1280x720

# All of the above in one pass, ending in ALL_GREEN.
bash tests/run_all.sh

# Regenerate the synthesised soundtrack.
"$GODOT" --headless --path . --script res://tests/tools/gen_audio.gd
```

## Layout

```
core/      autoloads (Db, Events, Audio, Settings, Profile, Net, Game) + data resources
data/      weapons.tres, attachments.tres, classes.tres, gadgets.tres, modes.tres
player/    pawn controller, intent sources, camera, model, health
weapons/   runtime weapon (ammo/bloom/recoil/ADS) and procedural viewmodel
classes/   per-round abilities
ai/        bot brain, intent, squad director
map/       brush kit, arena base, map catalogue and eleven builders
match/     round flow lives in core/game.gd
ui/        HUD, menu, loadout, overlays, debug overlay
tests/     headless harness, network smoke test, audio generator
docs/      design, art direction, asset manifest, maps, multiplayer
artifacts/ frames captured by tests/render_capture.gd
```

Design notes live in `docs/`:
[design](docs/design.md) · [art direction](docs/art_direction.md) ·
[assets](docs/asset_manifest.md) · [maps](docs/maps.md) · [multiplayer](docs/multiplayer.md).

## Known limits

- Movement is client-authoritative with server-side sanity checks; damage, kills and round
  flow are server-authoritative. There is no lag compensation or rewind.
- Cross-device play needs an exported build on the other machine, and export templates are
  not installed in this project yet (~1 GB, one-time).
- Stylised procedural art is the ceiling here: coherent and readable, not photoreal.
- Bots are competent squadmates, not tournament opponents, and they do not use every ability
  with perfect judgement.
