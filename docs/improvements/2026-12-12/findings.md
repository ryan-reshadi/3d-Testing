# Improvements — NULL SECTOR — 2026-12-12

## What this project is

A Godot 4.7 4v4, one-life, round-based tactical shooter/RPG (Rainbow Six pacing, Destiny
class fantasy), played by its author and friends offline against bots and over LAN. Every
mesh, texture, sound and effect is generated in the repository. The core loop is a squad
that shares one life per round; the host owns the round, the damage and the score.

## Scope of this pass

The **repair half** of the improvement loop, and its implementation. The 2026-12-04 pass
wrote a six-plan repair list; this pass re-read that list against the current tree, closed
the plans that were still open, and added four findings from areas it did not examine
(damage accounting, the client's phase hook, the one-pass verifier, the README).

The feature half was run on 2026-12-09 (`docs/improvements/2026-12-09/findings.md`, match
report), so this pass designs no new feature. The next feature direction is noted under
"Next" below, unbuilt.

## Checks run

| Command | Result |
|---|---|
| `godot --headless --path . --quit-after 120` | pass — no script, parse or resource errors |
| `godot --headless --path . --fixed-fps 60 res://tests/tests.tscn` | pass — `--- 2845 checks, 0 failures ---`, `TESTS_OK`, exit 0 |
| `godot --headless --path . --fixed-fps 60 res://tests/match_run.tscn` | pass — `--- 65 checks, 0 failures ---`, `MATCH_RUN_OK` |
| `bash tests/net_smoke.sh` | pass — `NET_SMOKE_PASS`: handshake, live pawn, weapons, forged deflection, pickups, pings, report |
| `bash tests/run_all.sh` | not run (it opens windowed captures; see Limits) |

The suite grew from 2817 to 2845 checks: the new assertions are the four tests added for
this pass (`[remote combat]`, `[damage accounting]`, `[heal budget]`, `[temporary armour]`).
The two-process smoke gained a forged-deflection stage.

## Findings

| ID | Severity | Confidence | Area | Finding | Evidence | Status |
|---|---|---|---|---|---|---|
| F1 | S1 | confirmed | multiplayer trust | `_direct` and `_aoe` carried the damage number (and AoE radius) the sending client chose, and the server applied them unvalidated. A modified client could one-shot any enemy anywhere, or wipe a team with an inflated radius. A cause-only version still leaked while `"deflect"` was accepted from a client: the audit found that a forged cause applied the victim's own weapon damage with no pane and no shot. | `core/net.gd` `_direct`/`_aoe` (old), `core/game.gd:1027,1053,1076` | implemented |
| F2 | S2 | confirmed | multiplayer trust | `_heal_direct` required only ownership, same team and 30 m, so a client could heal itself 30 HP per call and charge its ultimate by the same; and the 30-point clamp silently cut a Quick Med's 50 down to 30 online. | `core/game.gd:1633-1690`, `classes/abilities.gd:_tick_quick_med`, `docs/design.md` Quick Med | implemented |
| F3 | S2 | confirmed | multiplayer trust | Adrenaline and the supply pod were applied only on the caster's machine, so the server never honoured the pool and a teammate walking into a pod got nothing; `_apply_damage` mirrored the requested amount, not what the body took. | `classes/abilities.gd` (old `_execute`), `classes/ability_fx.gd` `PodNode`, `core/game.gd:1704` | implemented |
| F4 | S3 | confirmed | damage accounting | `Health.apply_damage` returned the amount it was asked for, not what the body took, so overkill and armour-absorbed hits inflated `damage_dealt`, the ultimate meter, the after-action report and the floating damage number. | `player/health.gd:72` | implemented |
| F5 | S4 | confirmed | client state | `Events.phase_changed.emit` and `_update_cameras()` sat after a `return` inside `follows_map`, so no code could reach them and a guest never updated its camera from the host's state. | `core/game.gd:1941` and the new hook in `apply_remote_state` | implemented |
| F6 | S4 | confirmed | docs | The README omitted Quick Med (`V`), claimed "six or seven" health packs when Foundry has five, and said "twelve-class-agnostic picker" with no referent for "twelve". | `README.md` controls/rules/menu | implemented |
| F7 | S3 | confirmed | verification | `tests/run_all.sh` never kept Godot's exit status for the import and boot steps; `echo "import exit=$?"` printed the `if` statement's status, so an engine failure with no matching error line still ended in `ALL_GREEN`. | `tests/run_all.sh:17-28` | implemented |
| F8 | S3 | suspected | multiplayer trust | Nothing on the server knows a weapon's ammo. `_shot` is accepted regardless of reserve, so a modified client can fire forever; the pod's ammo refill is a local prediction per peer and cannot be checked either. | `weapons/weapon.gd try_fire`, `core/game.gd resolve_remote_shot`, `classes/ability_fx.gd PodNode` | implemented — see `plans/01-ammo-authority.md` |

Why F1 led: the design's whole premise is that one life matters, and `docs/multiplayer.md`
already promised that damage is server-authoritative. `_shot` did exactly that
(server-side raycast, damage from the server's stats), but `_direct`/`_aoe` accepted a
magnitude the client chose. One LAN player with a modified build could decide every round.

## What this pass implemented

One code commit, `e2572e8 Harden the authority's combat path`, plus the verifier and docs:

- **Remote ability hit** — `_direct` now carries `(attacker, target, headshot, cause)` and
  `_aoe` carries `(slot, centre, cause)`. The server reads the damage and radius from the
  attacker's own definitions (`_remote_direct_damage`, `resolve_remote_aoe`), spends the
  slot on its own copy, re-traces the knife's ray (`_knife_reaches`), refuses a cause the
  pawn does not carry, and requires a slam's centre within 2 m of its caster. The knife's
  squad mark is now applied by the authority. A deflection is never accepted from a client:
  the authority resolves it where the round lands. That hole was found in the audit and
  closed in `Refuse a forged deflection hit`, with a two-process assertion in
  `tests/net_smoke.gd` that sends the forged request for real.
- **Heals** — a per-healer token bucket (`HEAL_BUDGET_RATE` 55 hp/s, `HEAL_BUDGET_BURST`
  60) replaces the 30-point clamp in `resolve_remote_heal_direct`, so a Quick Med's 50
  lands whole while a spam loop is cut to the design's own rate.
- **Temporary armour and pods** — `grant_bonus`/`apply_remote_bonus` and a `_bonus`
  authority RPC; Adrenaline and both pods (Supply Pod, Resupply Field) are routed through
  `request_ability`/`spawn_ability_fx`, and `PodNode` grants armour only on the authority.
- **Damage mirroring** — `_apply_damage` sends the damage the body took; `Health.apply_damage`
  returns armour spent plus hit points lost, so overkill never inflates a total.
- **Client state** — the phase/camera hook moved into `apply_remote_state`.
- **Verifier** — `tests/run_all.sh` captures `IMPORT=$?` and `BOOT=$?`.
- **Docs** — `README.md` controls, pack count and menu wording; `docs/multiplayer.md` trust
  table, server checks and what syncs.

After the pass closed, the two-process smoke also gained the client's own gun (three pulls,
both peers assert the damage) and a refused self-reveal. See the backlog below for the
follow-up that routed the recon pulse and the scout drone.

## Next (feature, unbuilt)

The strongest unused material is the round's own story: `Game.round_history` and
`round_reason` exist, and the result panel now shows them, but nothing during a round does.
A **round-start lineup card** (the 2026-12-09 runner-up) would use the same roster data in
the deploy freeze. It is cosmetic, and it competes with the deploy clock, so it stays a
candidate rather than a recommendation until the repair backlog is empty.

## Backlog (not implemented)

- **F8 — no ammo authority.** Implemented after this pass: `resolve_remote_shot` spends a
  per-pawn fire budget (one magazine at the weapon's cycle rate) and the pod fills it on the
  authority. See `plans/01-ammo-authority.md`.
- **Ability rate for the legacy kinds.** Implemented after this pass: the recon pulse and
  the scout drone are routed castings, so the host checks the slot and its cooldown and
  grants the paint, and `Game.reveal_enemy` is authority-only, so a peer can no longer keep
  enemies glowing on its own screen. Dash and Marksman stance stay local on purpose: they
  change only the caster's own movement and spread, which the host does not simulate.
- **Exit-time leak warnings** (7 ObjectDB, 3 resources, varying) remain; the harness filters
  them, and a `--verbose` run names audio playbacks, not game nodes.

## Considered and rejected

- **Re-raycast `_direct` like `_shot`.** It would change the knife from "the ability decides
  who it hit" to "the ray decides", and a deflection's whole rule is that the pane sends the
  round back to whoever fired it. Deriving the number from the cause keeps both rules.
- **A global damage clamp.** Trivial, but the clamp would be a balance number the definitions
  already own, and it would quietly weaken a future stronger knife.
- **Replicating the whole pawn (server-authoritative movement).** A documented limit
  (`README.md` Known limits, `docs/multiplayer.md`), not a bug.
- **Changing the game to match the old README** (bind Quick Med elsewhere, add a pack to
  Foundry). The design and the tests are the source of truth; the docs were wrong.

## Limits of this pass

- `bash tests/run_all.sh` was not run: it opens a window for the weapon, hit-feedback, UI,
  HUD, pause, spawn and render captures. The headless steps it runs (import, boot, suite,
  match, net smoke, input drive) were each run directly, and the import/boot status change
  is a shell edit checked by reading and by the steps that were run.
- The new remote-combat checks mostly drive `Game`'s handlers directly in one process. The
  forged-deflection rejection, a knife hit and an Adrenaline cast are now proven over two
  processes (`tests/net_smoke.gd`): both peers assert the same knife damage and the same
  mirrored armour pool. A slam was not fired across the wire, so that case is a code trace
  plus the handler checks, not a networked repro.
- Bots, all eleven maps, the UI captures and performance were not re-read or measured.
- The tree was clean at the start and is clean after the commits.
