# Art direction — "Orbital Foundry"

Stylised industrial sci-fi: clean low-poly volumes, high contrast, emissive wayfinding.
Readable at gameplay distance, cheap to generate, and coherent because every surface comes
from one kit (`map/kit.gd`).

## Palette

| Use | Colour |
|---|---|
| Floor / catwalk | `#282c33` – `#3b3f46`, metallic 0.55, roughness 0.6 |
| Walls | `#3d4249`, noise-broken concrete, roughness 0.85 |
| Panels | `#212630`, metallic 0.7 |
| Crates / payloads | `#8c5c29` warm industrial orange |
| Cyan trim | `#1ad9ff`, emission 2.4 |
| Amber trim | `#ff7319`, emission 2.0 |
| Barriers | `#40ccff` at 35% alpha, emission 1.6 |
| Sight glass | `#66b8db` at 18% alpha, roughness 0.06, rim 0.7 |
| Visor glass | `#5accff` at 62% alpha over an emissive plate |
| Holographic dot | weapon/class accent, additive, emission 1.4 |
| Sky | `#080d17` → `#1a2129` |
| Team Azure | `#479eff` |
| Team Ember | `#ff6b47` |

Team colour appears on the torso plate, visor and radar dot; class accent appears on the
visor and the weapon's magazine/trim. Players identify class by silhouette width first
(Vanguard widest) and colour second.

## Shape language

- **Vanguard**: wide shoulders, boxy torso, heavy boots — reads as a wall.
- **Ranger**: narrow, upright, light shoulders.
- **Warden**: medium bulk with a lift on the shoulders (support rig).
- **Sentinel**: slim, tall visor, smallest armour plates.
- Limbs are chains, not floating capsules: a sleeve starts inside its shoulder pad and its
  hand is posed onto a grip, so an arm cannot come away from the body as the weapon pitches
  or the pawn crouches. Pads and arms ride down with the torso when a pawn crouches.
- A crouch is a fold, not a shrunken body: the hips drop, the legs bend at the knee with the
  boots planted on the floor, and the torso leans over them carrying the chest plate, pack,
  pads and visor with it.
- Weapons are 5–8 primitives: receiver, rail, barrel, shroud, grip, mag, stock, optic. The
  magazine size and optic tube scale with the real stats, so a drum mag looks like one.
- The magazine clears the pistol grip and the foregrip by a finger's width. Offsets are
  fractions of the receiver length, which on a short receiver put the magazine inside the
  grip (38 mm on the pistol), so the magazine and its magwell are pulled forward until the
  gap exists rather than left to the fraction.
- Worn volumes are rounded (`Kit.rounded_box`): 4–6 mm on machined edges, 12–28 mm on grips,
  pads, helmets and stocks. Rings, hoods and muzzle brakes are tori; a scope body is an open
  tube with a dark liner, so the sight picture is a hole in the model, not a face of it.
- Sight glass is translucent and the reticle is a holographic dot on the bore line. The HUD
  crosshair is hidden while aiming, so the optic *is* the aiming point: a lens that is not on
  the sight line aims the player at the wrong pixel.
- Translucency stays small — lenses, visors, a magazine witness window, the Arc's coil
  sleeve. No frosted armour plates: a translucent torso makes a bot read as a hole, and large
  alpha surfaces cost depth sorting where the target should be.

## Lighting

One cool key directional light (1.15 energy, shadows on), plus five accent omnis: cyan over
the west tunnel, amber over the loading bay, pale cyan over the centre deck (with dimmer work
lights under it in the underpass), and team-tinted lights in
each spawn. ACES tonemapping, SSAO on, glow on, light volumetric fog (density 0.012) to give
the arena depth without hiding targets. Every emissive surface doubles as wayfinding so the
map is legible without a minimap texture.

## Textures

No imported texture files except the menu key art. Surfaces use `NoiseTexture2D` +
`FastNoiseLite` ramps for grime and panel wear, with UV scaling per material so large walls
do not stretch. Emissives are flat colours with energy multipliers.

## VFX and feel

- Muzzle flash: billboarded radial sprite + point light, 50 ms, fitted to 6% of the
  frame height at the muzzle so every weapon's shot reads the same size on screen.
- Viewmodel: recoil kick, sway lag behind the mouse, sprint dip, and a per-weapon reload:
  the magazine leaves the well and a fresh one is seated, plus bolt, pump, charging handle
  or shell feed depending on the weapon.
- Camera: trauma-based shake (`trauma²`), landing dip scaled by fall speed, slide roll.
- Hit feedback: hitmarker white on a body hit, yellow on a headshot, red on the kill, and a
  floating damage number at the impact point in the same three colours; hitmark click and
  damage vignette. One scheme, defined in `ui/damage_number.gd`, shared by marker and number.
- Damage taken: a red arc beside the crosshair pointing at whoever hit you. The arc is drawn
  from the world direction of the impact, so it stays on the attacker while the camera
  turns; it fades over 1.15 s, a headshot adds an outward tick, and six markers are the
  ceiling so a burst cannot ring the whole crosshair.
- Abilities: opaque ring bursts, translucent barrier, small orbiting drone with a red eye.

## Audio

Every sound is synthesised by `tests/tools/gen_audio.gd`:

- Gunshots = filtered noise burst with an exponential decay plus a pitched thump.
- Energy weapons sweep 1500 Hz → 260 Hz with a noise tail.
- Footsteps and landings are short filtered thumps; slides are band-passed noise sweeps.
- Ability cues are sine sweeps or sonar pulses; round start/end are two-note chimes.
- Ambient loop is 30 s of low-passed noise plus two detuned drones with a slow LFO and a
  crossfaded seam so it loops without a click.

Weapons are positional (`AudioStreamPlayer3D`, 24-voice pool); UI and local feedback are 2D.
