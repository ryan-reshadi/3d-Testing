# NULL SECTOR — game design

## Intent

A tactical shooter where a single life matters (Siege) but your operator has a fantasy
(Destiny). 4v4, round-based last-team-standing, on tight industrial maps. The design problem
is that one-life rules punish spectacle, so every ability is a *tool* that changes an angle
or a timing, never a damage button that wins a duel for you.

## Round loop

```
LOADOUT (choose kit) → FREEZE (3 s, frozen) → LIVE (2:30) → ROUND_END (4 s) → …
                                    ↓
                        MATCH_END at 4 round wins
```

- Elimination: a team with zero living players loses the round.
- Clock expiry: more living players wins; then higher combined remaining HP; then a draw,
  and the round replays (a draw awards nothing).
- No respawns and no revives. Health does not regenerate on its own.
- Five fixed health packs restore 50 HP on walk-over and respawn 25 s after use: west
  tunnel, east loading bay, centre catwalk, and one flank on each lane. The server owns
  availability; clients request a pack and receive an authoritative heal. Packs reset to
  available at the start of every round.
- Temporary armour (adrenaline, supply pod) is capped at +25 and never becomes permanent HP.

## Match report

A match ends on an after-action report, not a bare score card. The result panel keeps the
score and the local player's line, and adds the story of the whole match:

- **Round by round** — one chip per round played, filled in the winning team's colour, a
  neutral chip for a draw and an empty track for a round never reached. A drawn round is
  replayed, so the strip shows what was played rather than the mode's nominal round count.
- **Match MVP** — the best line from the match totals: most kills, then most damage, then
  fewest deaths. The MVP's squad row is tinted and marked, and the local player's name is
  marked when the line is theirs. A match with no recorded fighting names no MVP.
- **Both squads** — every roster slot with its operator, class, kills, deaths and damage,
  read from the per-slot totals the scoreboard already banks each round.

The host sends the round history and the match totals in the match state, so a LAN guest
reads the same report. The MVP is a label, not an XP award.

## Movement

| State | Speed |
|---|---|
| Walk | 5.5 m/s × class speed |
| Sprint | 7.2 m/s × class speed (forward only, blocks ADS and fire) |
| Crouch | 2.6 m/s × class speed |
| ADS | 0.55× current speed |

- Acceleration 58 m/s² on the ground, 14 m/s² in the air (limited air control).
- Jump 5.2 m/s, gravity 22 m/s².
- Slide: 0.55 s burst at 10.5 m/s decaying to crouch speed, 0.8 s cooldown, 4° camera roll,
  blocks ADS, starts only above 4 m/s.
- Camera: headbob scaled by speed (halved while aiming), 1.4° lean from strafing.
- Standing capsule 1.8 m, crouched 1.2 m, eye height 1.62 → 1.02 m.
- Standing up needs headroom: while a standing capsule would overlap the level, the stance
  holds crouched. The collider is never grown into geometry, because the solver resolves
  that overlap by moving the body — under a low step that move is downward, through the
  floor.

## Aiming down sights

- ADS blends over the weapon's `ads_time` (0.15 s pistol → 0.55 s sniper).
- FOV: 70° hip → `min(70 / (optic_zoom × 1.3), 55)`; the standard 1.5× sight lands at
  36°, the 4× marksman at the 14° floor.
- The viewmodel holds 0.47 m from the eye at the standard sight (0.52 for the LMG and
  0.55 for the shotgun, whose receivers are wider than a rifle's) and backs off with the
  optic's magnification above it, so a 4× stock does not fill the frame. Recoil only
  takes a third of its backward throw while aiming, and an aimed shot draws no muzzle
  flash at all, because at that range the muzzle sits inside the sight picture.
- Scope windows are wide glass behind a 3 mm wall, with the accent ring on the ocular's
  rim instead of across the view: the marksman's 2.5× sight shows ~68 px of map with the
  reticle drawn as a fixed share of it (ticks plus a centre dot).
- Mouse sensitivity scales with current FOV, so zoom does not change muscle memory.
- Spread and bloom use the ADS values while aiming; movement bloom is reduced by stance.
- The crosshair disappears behind the optic; spread drives its gap while hip-firing.

## Classes

| Class | Armour | Speed | Identity |
|---|---|---|---|
| Vanguard | 140 | 0.90× | Holds a lane; barrier and slam make space |
| Ranger | 100 | 1.10× | Takes an angle and leaves before it collapses |
| Warden | 110 | 1.00× | Sustain: supply pod, scout drone |
| Sentinel | 90 | 1.05× | Fragile recon; sees the round first |
| Support | 105 | 1.02× | Mends the squad; every weapon heals instead of damaging |

Health is **double** the armour figure: a player spawns with `armour × 2` hit points
(`Pawn.HEALTH_SCALE`), so a Vanguard starts on 280 and a Sentinel on 180. The armour column
stays the class stat the catalogue and the body proportions read.

Each class offers **four abilities and equips two** (one of the four is the shared
`Adrenaline`), and **1 of 3 passives**: Reloader (−15% reload), Quickdraw (−20% ADS time),
Ghost (−35% footstep noise).

Abilities run on a **cooldown per slot**, most of them around twenty seconds: dash 16 s,
slam 18 s, stance 18 s, knife 20 s, pulse 20 s, barrier 22 s, drone 22 s, adrenaline 24 s,
pod 25 s. A cast starts that slot's own timer and only time clears it, so a two-and-a-half
minute round gets several uses out of an ability while a quick one gets a couple.

Every loadout also carries a **Quick Med** in a third slot (V), outside the class pool and
impossible to swap out: a two-second windup that restores 50 health on landing, then a 20 s
cooldown. It is the only self-heal every class has, it cannot be wasted at full health, and
it dies with the carrier if they are killed mid-windup.

Each class also carries one **signature ability**, built as a tool rather than a damage
button:

| Class | Ability | Shape |
|---|---|---|
| Vanguard | Mobile Shield | 7 s carried disc on a 12 s cooldown. Stops enemy fire from the side it faces, spans head and torso (legs stay exposed), and the carrier sees and shoots straight through it — at 35% slower movement and with no reloads. |
| Sentinel | Precise Deflection | 3 s mirror pane on an 8 s cooldown. Every round that lands on it is thrown back at whoever fired it; nothing passes, so the gun is stowed and the Sentinel moves 15% faster. |
| Ranger | Blighted Rounds | Arms the next five rounds, primary or secondary alike. Each leaves a 2.5 m pool for 10 s that ticks 3 damage every half second and slows by 15%; overlapping pools still tick a body once. The 20 s cooldown starts when the fifth round is spent. Dying drops whatever rounds were still armed, so the tracker never outlives the Ranger. |
| Support | Med Beam | Runs on a charge bar instead of a cooldown: 8 s to refill, about 3 s of continuous beam. Holds 22 hp/s on the teammate under the reticle, chains 10 hp/s to two allies around them, and mends the Support for 8 hp/s while channelling. |
| Warden | Static Blink | Blinks 7 m along the aim on a 5 s cooldown, shocking every enemy in the corridor for 30. If the field is off its own 15 s cooldown, the landing seeds a 3.5 m static field for 8 s: allies inside regain reserve ammo, gain 15% damage and 20% fire rate, and give up 10% movement speed. |

Each class also picks **one of two ultimates**. The meter is per round and fills from the
round clock (`charge_time` seconds alone) plus a bonus from damage actually applied
(`charge_per_damage`), so a quiet round still reaches one late and a fighting round reaches
it earlier. Casting spends the whole meter and resets with the next round.

| Class | Ultimate | Effect | Charge (time / per damage) |
|---|---|---|---|
| Vanguard | Bulwark Protocol | three linked 8 m walls, 12 s | 140 s / 0.0011 |
| Vanguard | Seismic Charge | 12 m shockwave, 90 damage, knockback | 120 s / 0.0015 |
| Ranger | Breach Rush | 18 m dash into a 6 m detonation | 110 s / 0.0014 |
| Ranger | Deadeye | 6 s: +30% damage, +0.4 headshot, no bloom | 130 s / 0.0012 |
| Warden | Resupply Field | 8 m field, 24 s: ammo + 25 armour | 150 s / 0.0010 |
| Warden | Recon Swarm | three scout drones, 12 s | 120 s / 0.0013 |
| Sentinel | Oracle Sweep | reveals every enemy for 5 s | 140 s / 0.0010 |
| Sentinel | Railshot | 90 m piercing beam, 85 damage | 110 s / 0.0016 |
| Support | Sanctuary Field | 9 m field, 20 s: ammo + 25 armour | 150 s / 0.0010 |
| Support | Vigil Sweep | reveals every enemy for 6 s | 130 s / 0.0012 |

## Loadout screen

The between-round loadout is one screen with four pages, and only one of them is ever on
screen: a hub that shows the whole kit, and the three sections that replace it.

- **Hub** — the class and the squad role it takes, the two equipped abilities, both weapons
  with their magazines, and the ultimate and passive pickers. Every section is a card
  carrying the live pick and the button that opens it, so the kit can be read without
  opening anything. The right-hand column keeps a reserved card for sections that come
  later; adding one is a single call and it inherits the layout.
- **Select class** — every operator as a card: its role, armour, speed and the weapons it
  may carry. Picking one applies it and returns to the hub. Every class keeps its own kit:
  leaving one writes the draft back under that class, and picking it up again opens the
  weapons, attachments, abilities, ultimate and passive it was left with. A class opens on
  its defaults only the first time it is ever picked, so nothing from another class leaks in.
- **Abilities** — the class's four abilities with their descriptions and timings, two slots.
  Clicking picks, clicking again clears, and a third pick evicts the ability chosen first.
- **Weapon customisation** — primary and secondary tabs over the same five attachment rows,
  each weapon keeping its own attachments, and the stat readout comparing the weapon with
  nothing mounted to the build being edited.

The header and the deploy footer stay on every page: deploy is always one click (or Enter)
away, an open ability slot greys it out, and the reason sits under it. Backspace walks back
to the hub; Escape still opens the pause menu.

The screen opens on the hub every time a loadout phase begins — the first round, the next
round, or a new match after leaving one — and rebinds the draft to the kit the match is
carrying, so a pick that was never deployed does not return with the next round. Pausing is
not a phase change, so the section being edited and its edits survive a resume.

Kits are kept per class in the profile (`user://profile.json`, keyed by class id), written as
a pick is made and again, sanitised, when it deploys. The class in play is stored alongside
them, so a relaunch opens the operator last set up with the kit saved for it instead of
starting over on the ranger's defaults. Switching class back and forth is therefore
lossless: each class holds whatever it was last left with.

## Weapons

| Weapon | Damage | RPM | Mag | Reload | ADS | Zoom | Falloff |
|---|---|---|---|---|---|---|---|
| MK4 Havoc (AR) | 30 | 440 | 30 | 2.2 s | 0.26 s | 1.5× | 15–45 m |
| Sable-9 (SMG) | 18 | 900 | 32 | 1.9 s | 0.18 s | 1.5× | 8–25 m |
| Breacher 12 (Shotgun) | 14×8 | 70 | 6 | 2.8 s | 0.30 s | 1.5× | 5–18 m |
| Longline (DMR) | 45 | 260 | 12 | 2.4 s | 0.32 s | 1.5× | 25–60 m |
| Vantage .50 (Sniper) | 95 | 55 | 5 | 3.0 s | 0.55 s | 1.5× | 60–120 m |
| Bulwark (LMG) | 32 | 520 | 75 | 4.5 s | 0.42 s | 1.5× | 18–55 m |
| SP-3 Sidearm | 26 | 380 | 12 | 1.6 s | 0.15 s | 1.5× | 10–30 m |
| Arc Carbine | 24 | 700 | 40 | 2.0 s | 0.22 s | 1.5× | 12–40 m |
| Mender Beam (heal) | 7 heal | 300 | 40 | 2.3 s | 0.24 s | 1.5× | 12–34 m |
| Triage Burst (heal) | 5.5×3 heal | 95 | 9 | 2.6 s | 0.28 s | 1.5× | 6–20 m |
| Suture Dart (heal) | 40 heal | 60 | 4 | 2.9 s | 0.38 s | 2.2× | 30–70 m |

Headshot multipliers run 1.5× (shotgun) to 2.5× (sniper). Damage falls off linearly to a
weapon-specific floor. The AR's body TTK against the 200 HP a Ranger spawns with at 30 m is
**1.09 s** (9 shots), and that number is asserted in `tests/run_tests.gd` so balance cannot
drift silently.

### Attachment slots

`optic`, `muzzle`, `grip`, `mag`, `barrel` — 16 attachments. Modifiers apply
multiplicatively first, then additively, then clamp. Examples: drum + extended mags stack to
3× capacity at 1.55× reload; a suppressor costs 5% damage but raises the minimum falloff; a
3× scope costs hip-fire accuracy.

Every option changes the weapon on the model, not just in the numbers: `AttachmentDef.look`
selects the build (irons with a bead on the sight line, a reflex hood or the open 3x/4x
tube; a compensator, suppressor or brake; an angled, vertical or laser grip; a 3-segment,
4-segment, quick or drum magazine; a long, short or heavy barrel), and the weapon screen
of the loadout prints that option's description under the five rows. All of it is on the same model for the
first-person view and the third-person pawn.

### Team fire

A bullet passes through the shooter's own team. `Game.trace_shot()` re-casts past every
friendly body in its line until it reaches world geometry, a barrier or an enemy, so a
teammate standing in front of you costs the shot nothing and two players can hold the same
angle. The muzzle tracer follows the same ray, so it draws through the teammate as well.
Support weapons are the exception: a teammate is what they are aimed at, and letting a body
in front absorb the ray would heal the wrong pawn.

### Support fire

The Support class carries healing weapons (Mender Beam, Triage Burst, Suture Dart). Their
shots deal no damage at all: a hit on a living teammate restores health by the weapon's
`heal`, with the same range falloff as damage, while a hit on an enemy is inert and a
teammate at full health absorbs nothing. Health restored charges the healer's ultimate the
same way damage does (`charge_per_damage`), so a support who never fires a bullet still
reaches one. The heal resolves on the server and is broadcast, so every client sees the
same health on the patient.

### Secondary weapons

Every class carries a primary and a secondary, each with its own five attachment slots and
its own magazine, reserve, bloom and reload — kept while holstered. `X` cycles and `1`/`2`
select directly. A swap costs 0.35 s and cancels ADS, so it is a real decision rather than a
free reload.

## Bot design

Bots are not a separate class of actor: they drive the same `Pawn` through a `BotIntent`,
so their movement, weapon handling and damage path are identical to a human's.

- **Roles are pinned to operators.** Entry is the vanguard, cover the sentinel, flank the
  ranger, support the healer (warden when the healer is taken). A bot's class is its job for
  the whole round, so the squad cannot swap jobs between ticks.
- **The squad is filled around the player.** At each deploy EMBER fields one of each role,
  and AZURE's bots take the three roles the player's class did not, so a team always has an
  entry, a cover, a flank and a support rather than four copies of one operator.
- **SquadDirector** (one per team) keeps a shared blackboard of contacts, team strength,
  stations and the plan. Stations are rebuilt from the squad's own approach axis — entry
  head-on, flank wide, cover on real cover, support trailing — so both teams mirror correctly,
  and no two bots are ever given the same metre of floor.
- **Plan beats:** stage → probe (the flank alone looks) → assemble (the rest form up, or the
  flank arriving early cuts it short) → execute (entry and flank advance, cover fires at the
  contact point, support trails six metres) → consolidate the ground won. Only the side that
  is behind digs in: outnumbered, or below 40% total health with no lead on bodies. A team
  that is ahead keeps pushing, and inside the last 25 s holds instead of chasing.
- **Cover:** stations snap to the faces of the map's authored cover; a crouched body behind a
  1.2 m panel is safe and stands to peek in a 1.2 s / 0.8 s cycle. A map that ships no cover
  spots gets ring sampling around the bot, keeping points that break the shooter's line.
- **Disengaging:** below 40% health while taking fire, or with a local disadvantage of two
  bodies, a bot breaks the line toward cover that blocks the shooter, keeps firing only
  inside 12 m, and asks a teammate to suppress the angle it is leaving.
- **Duels:** reaction delay 0.16–0.55 s by skill, aim error shrinks the longer a target is
  tracked (and tightens further for the entry and flank while a teammate's cover fire is
  landing), burst windows for automatic weapons, headshots under 22 m depending on skill.
- **Fire discipline:** the squad shoots the worst-wounded contact first, so two bots do not
  chase two different enemies; cover fire is aimed at the last known position, not at nothing.
- **One life matters to them too:** the last living bot holds an angle instead of hunting.

`F3` shows the squad's plan, each bot's state, role and element, its local advantage, its
cover distance, whether it is suppressing, the squad's focus target, and path remaining.

## Pings

A ping is a squad callout: a spot to look at, or an enemy to take. `MMB` places one from
behind the crosshair — the enemy under it if there is one, otherwise the surface behind it —
and bots place them too, from the same sense pass that reports contacts.

- **It reads through walls.** The world marker is a beam, a diamond and a name plate drawn
  with depth testing off; the HUD adds a screen marker pinned to the point (or to the frame's
  edge in its direction when the point is behind the player) and a ring on the radar. **The
  marker always carries the placer's name**, so the squad can see who is calling as well as
  what they are calling about, and a teammate's call is announced once in a toast. Every
  callout wears the placing squad's team colour, and one on an enemy stays on the spot it was
  called at: `ENEMY` or `RALLY` on the plate carries the intent, so the marker never chases a
  target across the map. The plate is kept small, so a callout covers as little of what it
  marks as possible.
- **It does not spam.** One callout lands per enemy body, or per 5 m of ground, in four
  seconds, and a bot additionally waits eight. A player holding the key, three bots looking
  at the same enemy and a healer calling a street all produce one marker.
- **Answering one is optional.** The callout goes on the team's blackboard for five seconds
  as a nudge, not an order. A bot moves on it only when it has nothing better to do: no
  contact of its own in the last second, over 50% health, not under fire, not the last alive,
  not in the squad's reset, and within 45 m. The answer is a standoff eight metres on the
  squad's own side of the marker, on cover if there is any — never the marker itself, which
  is where whatever placed it is waiting. Pushing a callout is a way to reinforce an angle,
  not a reason to abandon a fight.
- **The support holds the rear line and heals the caller.** It never displaces for a ping;
  instead a teammate with a live callout scores 1.8× as a patient, so the body the squad is
  working off stays standing longer than the nearest scrape does.
- **Two intents, one key.** An enemy ping and a ground ping are the whole grammar: "take
  this" and "look here". `F3` marks a bot that is answering one.

## Progression (light RPG layer)

Kills and round wins award XP; levels gate nothing in this build (all attachments are
available), so balance testing is not blocked by unlocks. XP, K/D and the saved loadouts
persist in `user://profile.json` — one kit per class, plus the class last in play, which a
relaunch opens on.
