# Asset manifest

The project ships no third-party art, audio, fonts or models. Everything is either generated
at runtime by code, or generated once by a script committed in the repo.

## Generated at runtime (code)

| Asset | Source | Notes |
|---|---|---|
| Map geometry | `map/foundry.gd` + `Kit.build_brushes` | Box brushes merged per material into one mesh each, plus collision shapes |
| Surface materials | `Kit.material()` | `StandardMaterial3D` + `NoiseTexture2D` ramps; cached |
| Character models | `player/pawn_model.gd` | 12–16 rounded primitive parts (`Kit.rounded_box`, capsules), class-dependent bulk, translucent visor over an emissive plate, posed procedurally |
| Weapon models | `weapons/gun_model.gd` | Rounded hard-surface build from real stats: upper/lower receiver, vented handguard, stepped barrel and brake, rail, see-through optic, curved magazine with a glass witness window, skeleton stock, per-archetype extras (pump, drum, bipod, bolt, coils under a glass sleeve). Sights are a reflex hood or an open scope tube with a translucent lens and a holographic dot on the bore line. Shared by the first-person viewmodel (`weapons/viewmodel.gd`, adds pose/sway/flash) and the third-person pawn (`player/pawn_model.gd`), so a bot carries what it shoots. A mounted attachment changes the model: its `AttachmentDef.look` picks a different barrel (long/short/heavy), muzzle device (compensator/suppressor/brake), sight (irons with a bead on the sight line, reflex hood or the open 3x/4x tube), grip shape or magazine (3/4 segments, quick or drum). Inspect with `tests/weapon_showcase.tscn`, which also writes `artifacts/render/attachments.png` with every option mounted. |
| Rounded geometry | `map/kit.gd` | `Kit.rounded_box()` builds a rounded box as six inset faces, twelve edge cylinders and eight sphere octants (364 tris at 4 segments, AABB exact); `make_bezel`, `make_capsule` and `make_rounded_box` wrap it. |
| Glass materials | `map/kit.gd` | `glass_material()` (alpha, single-sided, rim term, render priority) and `holo_material()` (unshaded additive dot from a radial `GradientTexture2D`). Alphas stay high on third-person surfaces so a bot never reads as a hole. |
| Ability props | `classes/ability_fx.gd` | Barrier slab, supply pod, orbiting drone, ring bursts, translucent shot shields (a 16-gon convex pane matching the disc), ground blight pools and a lightning field of rotating arcs. |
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
