# Asset manifest

The project ships no third-party art, audio, fonts or models. Everything is either generated
at runtime by code, or generated once by a script committed in the repo.

## Generated at runtime (code)

| Asset | Source | Notes |
|---|---|---|
| Map geometry | `map/foundry.gd` + `Kit.build_brushes` | Box brushes merged per material into one mesh each, plus collision shapes |
| Surface materials | `Kit.material()` | `StandardMaterial3D` + `NoiseTexture2D` ramps; cached |
| Character models | `player/pawn_model.gd` | 12–16 primitive parts, class-dependent bulk, posed procedurally |
| Weapon models | `weapons/gun_model.gd` | Hard-surface build from real stats: upper/lower receiver, vented handguard, stepped barrel and brake, rail, optic, curved magazine, skeleton stock, per-archetype extras (pump, drum, bipod, bolt, coils). Shared by the first-person viewmodel (`weapons/viewmodel.gd`, adds pose/sway/flash) and the third-person pawn (`player/pawn_model.gd`), so a bot carries what it shoots. Inspect with `tests/weapon_showcase.tscn`. |
| Ability props | `classes/abilities.gd` | Barrier slab, supply pod, orbiting drone, ring bursts |
| Radar | `ui/hud.gd` | Drawn from world coordinates, no texture |
| HUD / UI | `ui/*.gd` | Drawn and themed in code (`UIStyle`) |
| Bot nav data | `map/foundry.gd` | `NavigationMesh` baked at boot from collision shapes |

## Generated once (committed files)

| File | Source |
|---|---|
| `assets/audio/*.wav` (25 files) | `tests/tools/gen_audio.gd` |
| `assets/textures/keyart.jpg` | `generate_image` prompt in `docs/art_direction.md`; menu background only |

### Regenerating audio

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://tests/tools/gen_audio.gd
"$GODOT" --headless --path . --import      # import the new .wav files
```

`tests/run_tests.gd` asserts that all 25 sounds load and have non-zero length, so a broken
regeneration fails the suite instead of shipping silence.

Sound list: `shot_ar, shot_smg, shot_shotgun, shot_dmr, shot_sniper, shot_lmg, shot_pistol,
shot_energy, impact, hitmark, footstep, land, slide, knife_throw, knife_hit,
ability_barrier, ability_slam, ability_buff, ability_dash, ability_pulse, ability_pod,
round_start, round_end, ui_click, ambient_loop`.

### Data-driven content

Weapons, attachments, classes, abilities and the game mode are `Resource`s in `data/*.tres`.
They are the balance surface: edit numbers there, not in code. `Db` validates every reference
on boot and the content test fails on duplicates, unknown ids, bad slots or missing entries.

## Fonts

Godot's built-in fallback font is used throughout. No font files are bundled, so there is no
font licence to track.
