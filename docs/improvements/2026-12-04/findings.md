# Improvements — NULL SECTOR — 2026-12-04

> **Status 2026-12-12:** F1, F2, F3, F5 and F6 are implemented; see
> [`2026-12-12/findings.md`](../2026-12-12/findings.md) for the as-built notes, the new
> findings (damage accounting, the client phase hook, the verifier) and the remaining ammo
> backlog. F4 was already implemented on 2026-12-04.

## What this project is

A Godot 4.7 4v4, one-life, round-based tactical shooter/RPG (Rainbow Six pacing, Destiny
class fantasy) built entirely from generated assets: 76 GDScript files (~25.5k lines), 11
procedural arenas, bots that drive the same `Pawn` as humans, and ENet LAN multiplayer.
It is played by its author and friends on a LAN, and offline against bots.

## Checks run

| Command | Result |
|---|---|
| `godot --headless --path . --quit-after 2` | pass — boots with no script/resource errors |
| `godot --headless --path . res://tests/tests.tscn` | pass — `--- 2677 checks, 0 failures ---`, `TESTS_OK`, exit 0 |
| same run, at exit | 2 ObjectDB instances leaked, 1 resource still in use (tolerated: `tests/run_all.sh:18,24` filters "resources still in use") |

Not run (need a display or two processes): `bash tests/run_all.sh`, `bash tests/net_smoke.sh`,
`bash tests/net_hit_feedback.sh`, `weapon_live_capture.tscn`, `render_capture.tscn`. The two
networked-combat findings below rest on code traces, not a live two-client repro.

## Findings

| ID | Severity | Confidence | Area | Finding | Evidence |
|---|---|---|---|---|---|
| F1 | S1 | confirmed | multiplayer trust | `_direct` and `_aoe` carry the damage number (and AoE radius) chosen by the sending client, and the server applies it unvalidated. A modified client can one-shot any enemy anywhere with `_direct`, or every enemy at once by sending a huge radius to `_aoe`. | `core/net.gd:123,130` · `core/game.gd:931-965`, `979-984` |
| F2 | S2 | confirmed | multiplayer trust | `_heal_direct` has no rate, role or channel check: it only requires the healer to be the sender, the target to share the team and 30 m. A client can heal itself 30 hp per call and charge its ultimate by the same, so it is effectively unkillable. | `core/net.gd:237` · `core/game.gd:1307-1317` |
| F3 | S2 | confirmed | multiplayer trust | Temporary armour and the Warden's supply pod exist only on the caster's machine. Adrenaline (every class) and the pod run in `_execute`, the local-only path, while the authority and every teammate never receive them; `send_hurt` then mirrors the requested damage, not the applied damage, so the client's health bar keeps the armour the server never honoured. | `classes/abilities.gd:659-661`, `675` · `classes/ability_fx.gd:40-48` · `core/game.gd:979-984` |
| F4 | S3 | confirmed | multiplayer trust | Shots and ability casts are resolved with no LIVE or freeze gate on the server. Only `resolve_ultimate` checks the phase; a modified client can fire during the 3 s deploy freeze or after the round is scored. | `core/game.gd:841`, `1237` vs `1109` |
| F5 | S3 | confirmed | test harness | The import and boot steps of the one-pass verifier never keep Godot's exit status (`echo "import exit=$?"` reports the `if`, not the engine), so an engine failure that prints no matching error line still ends in `ALL_GREEN`. The suite, match and capture steps do capture `$?` correctly. | `tests/run_all.sh:17-20`, `23-26` vs `31-36` |
| F6 | S4 | confirmed | docs | The README controls table omits Quick Med on `V`, a control the game implements and the design documents. | `README.md:25-35` · `core/input_setup.gd:18` · `player/human_intent.gd:60-67` · `docs/design.md:83` |
| F7 | S4 | confirmed | docs | The README says every arena carries "six or seven" health packs, but Foundry ships five, and the design says five fixed packs. | `README.md:55-56` · `map/foundry.gd:258-268` · `docs/maps.md` roster · `docs/design.md:22` |
| F8 | S3 | confirmed | verification | `tests/match_run.tscn` fails on a clean tree: the round-start check expects two ability cooldown slots, but every loadout has carried a third (med kit) slot since the Quick Med landed, so a documented verification command was red. | `tests/match_run.gd:135` · `classes/abilities.gd` `cooldowns` · `--- 65 checks, 1 failures ---` before, `0 failures` after |

Why F1 leads: the design's whole premise is that a single life matters, and the trust model in
`docs/multiplayer.md` claims damage is server-authoritative with a server-side raycast. `_shot`
does exactly that (`core/game.gd:841-849`), but `_direct`/`_aoe` accept a magnitude the client
chose. It is one LAN player with a modified build away from every round being decided by them.

## What this session implemented

Three increments, each verified and committed on its own (the `.tres`/scene files stay as
committed; nothing was force-added):

- **Settings screen** (bullet 1) — `ui/menu.gd` now shows FOV, invert-Y, head bob and the
  FPS counter; a toggle writes the file at once and a slider when its drag ends.
  `core/settings.gd` gained a scratch path so a suite run never touches the player's own
  settings, and `[settings]` asserts every row opens on the saved value and that a toggle
  reaches the disk.
- **Phase gate** (F4) — the six remote combat handlers now drop requests outside LIVE.
- **Round-start assertion** (F8) — `tests/match_run.gd` now expects the three slots it has.

## Plans written

- [F1 — Derive client damage on the server](plans/01-validate-client-damage.md)
- [F2 — Rate-limit and attribute heals](plans/02-validate-heal-requests.md)
- [F3 — Let the server own temporary armour and the pod](plans/03-server-owns-temporary-armour.md)
- [F4 — Gate combat RPCs on the LIVE phase](plans/04-gate-combat-rpcs-on-live-phase.md)
- [F5 — Keep exit status in the one-pass verifier](plans/05-run-all-exit-codes.md)
- [F6/F7 — Correct the README](plans/06-readme-controls-and-pack-count.md)

## Backlog (not worth a full plan)

- `_feed_log` (`core/game.gd:1051-1053`, exposed at `1569`) is maintained and never read; the HUD
  builds its feed from the `kill_feed` signal (`ui/hud.gd:434`). Delete it or read it.
- `README.md:21` "**ARENA ‹ ›**: twelve-class-agnostic picker" has no referent for "twelve"; the
  stray word should go, or the missing thing should be named.
- Exit-time "2 ObjectDB instances leaked / 1 resource still in use": real, but tolerated by the
  harness's own filter and not reproduced outside the suite, so not a bug to chase blindly. Find it
  with `--verbose` before treating it as a leak in game code.

## Considered and rejected

- **Client-authoritative movement with no rewind** — a documented limit, not a bug
  (`README.md` Known limits, `docs/multiplayer.md`).
- **Levels gating nothing** — deliberate, so balance work is not blocked (`docs/design.md`,
  Progression).
- **Exit-time leak warnings** — the harness explicitly filters `resources still in use`
  (`tests/run_all.sh:18,24`), so this is a documented tolerance, not a regression.
- **`docs/design.md` "Five fixed health packs" vs the roster's 5–7** — the design sentence
  describes Foundry's five; the roster's 6–7 elsewhere is not a contradiction.
- **No settings for invert-Y, FOV, headbob, FPS** — the values are read and persisted
  (`core/settings.gd:9-12`, `player/pawn.gd:300`, `player/pawn_camera.gd:115`, `ui/hud.gd:126`)
  but only three rows exist in the menu (`ui/menu.gd:149-173`). That is missing surface, not a
  bug; it belongs in the feature half, not this list.

## Limits of this pass

- Read: README, all `docs/`, `project.godot`, `core/net.gd`, `core/game.gd` (all but the first
  600 and the last 160 lines), `core/profile.gd`, `core/settings.gd`, `core/input_setup.gd`,
  `classes/abilities.gd`, `classes/ultimate.gd`, `classes/ability_fx.gd`, `weapons/weapon.gd`,
  `player/health.gd`, `player/human_intent.gd`, `player/pawn.gd` (death/damage and input
  windows only), `map/foundry.gd` (pack spots), and the harness scripts.
- Did not read: the 11 map builders, `ai/` (only the design's bot rules), `ui/hud.gd` beyond the
  FPS read, `tests/run_tests.gd` in full, `core/db.gd`, `core/loadout.gd`,
  `core/computed_stats.gd`, or the render/audio tools.
- Did not run any two-process check, so nothing here is a live-network repro: `net_smoke.sh`
  and `net_hit_feedback.sh` were not run across this session either.
- The tree's own in-progress edits (`ai/bot_brain.gd`, `player/pawn_model.gd`, and the rest)
  leave `[stairs]` and `[bot aim]` failing. Proven not to be the scan's or this session's
  doing by stashing only the changed files and re-running: the same checks fail without them.
  The `[settings]` checks (17) add no failure.
- Did not measure performance.
- The tree was already dirty when the scan started (`weapons/viewmodel.gd`, regenerated
  `artifacts/render/*.png`) and changed again while it ran: `ai/bot_brain.gd`,
  `docs/design.md`, `player/pawn_model.gd`, `tests/weapon_live_capture.gd` and new
  `scratch/` + `tests/_pose_preview.*` appeared after the checks above. The results describe
  the tree as it was when each command ran. The cited `docs/design.md:22,83` and `README.md`
  lines still match; the design gained five lines further down (Progression, now `:250`).
- Nothing in the worktree was edited, installed, committed or moved; `docs/improvements/` is
  the only addition.
