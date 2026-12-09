# Match report on the result panel

**Status:** implemented · **Severity:** feature · **Confidence:** confirmed · **Effort:** M

## Problem

At `MATCH_END` the result panel shows the score, the local player's kills, deaths and damage,
and their profile level. It does not show the squad, the enemy squad, the order of the rounds
or who carried the match, although `match_stats` banks all of it every round. A LAN guest sees
no other player's totals at all: the roster's kills and deaths fields are sent as zeroes.

For a 4v4 one-life mode whose design says the squad wins the round, the one screen every
player reads at the end of a match tells them about themselves only.

## Evidence

- `core/game.gd` `slot_stats()` / `match_stats` — per-slot totals exist and the tab
  scoreboard already reads them (`ui/hud.gd`, `_draw_scoreboard`).
- `core/game.gd` `_public_roster()` — every roster entry carried `"kills": 0, "deaths": 0`
  and `apply_remote_state()` ignored them.
- `core/game.gd` `_end_round()` — the winning team and the reason are known when the round
  ends, but only `last_round_winner` / `last_round_reason` were kept.
- `ui/overlays.gd` `fill_result()` — the local pawn's counters and `Profile.level` only.

## Desired behaviour

The result screen shows a match report: the score, one chip per round in the order played
(a win in the winning team's colour, a draw neutral, an unplayed round empty), the match MVP
with class and totals, and both squads' operator, class, kills, deaths and damage. The host
and a LAN guest show the same numbers. A match with no recorded fighting says so rather than
naming a zero-stat MVP.

## Approach

Extend the existing result panel. Add `Game.round_history`, write it in `_end_round()`, and
send it in the match state. Send each roster entry's match totals (`slot_stats()`) instead of
the placeholder zeroes, and have a guest prefer those totals in `slot_stats()`. Add
`Game.match_mvp()` for the comparison rule and build the strip, MVP line and two squad tables
in `ui/overlays.gd`.

Alternatives: a round-start lineup card and a killcam were rejected in
[the design](../../superpowers/specs/2026-12-09-match-report-design.md#approaches). The
first is cosmetic; the second needs a second camera path and a network payload.

## Changes

1. `core/game.gd`
   - `round_history` array, cleared on match start and on leave.
   - `_end_round()` appends `{round, winner, reason}`.
   - `match_mvp()` and `_mvp_better()`: kills, then damage, then fewer deaths; a slot with
     no kills and no damage is never named.
   - `_public_roster()` sends the real kills, deaths and damage.
   - `push_match_state()` sends `history`; `apply_remote_state()` reads it and stores the
     roster totals in `_synced_stats`.
   - `slot_stats()` returns `_synced_stats` for a guest.
2. `ui/overlays.gd`
   - The result panel grows to 720 px and gains the round strip, MVP and two team tables.
   - `round_chip_colors()` is a static rule so the strip can be tested headless.
   - `fill_result()` fills the report from `Game.roster`, `Game.slot_stats()` and
     `Game.round_history`.
3. `tests/run_tests.gd`
   - `[match report]`: MVP rule, strip colours, history append, panel labels over a
     synthetic 4v4 roster.
4. `docs/design.md`, `README.md`: describe the report.

No schema, migration, asset or input change. The match state grows by one history array and
two numbers per roster entry.

## Risks and rollback

- **Panel overflow at 1280 × 720.** Fixed cell widths total ~276 px per team (two blocks,
  22 px gap, 720 px panel); the name cell expands. The panel height is ~450 px. Verified by
  arithmetic only; a windowed capture is still needed.
- **A guest and host disagree.** The guest prefers host totals only while online and not the
  server; offline and host paths read the banked-plus-live totals as before.
- **A drawn round replays.** The strip builds extra chips if `round_history` outgrows the
  mode cap, so nothing is cut off.
- **Rollback:** remove the panel section and the state keys; the scoreboard path is
  unchanged because `slot_stats()` falls back to its old result.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --quit-after 3
"$GODOT" --headless --path . --fixed-fps 60 res://tests/tests.tscn
"$GODOT" --path . res://tests/ui_layout.tscn --resolution 1280x720 -- --no-stretch
bash tests/net_smoke.sh
```

The suite gained the `[match report]` group. Before the change, `_mvp_line`, `round_history`
and `round_chip_colors` do not exist; after it, the panel test reads the MVP name, the 9-kill
match total, the wire totals and the painted strip back from the built nodes. The full run is
`--- 2817 checks, 0 failures ---`, `TESTS_OK`.

`tests/ui_layout.tscn` at 1280 × 720 passed (`780 checks, 0 failures, 11 shots`); its
`06_result.png` was seeded with a 4–1 scoreline and viewed, so the report, the coloured
round strip and an MVP are all visible. `bash tests/net_smoke.sh` ended a synthetic match
and the guest read the host's totals (`3 kills / 1 death / 300 damage`) and round history.
The 1600 × 900 layout was not viewed.

## Out of scope

- Killcam, death recap, lineup card.
- New statistics (assists, accuracy, headshots) or an MVP reward.
- Persistent match history.
- A guest's result panel opened in a window (the data is asserted on two processes).

## Open questions

None for the shipped mode. A future mode with a team larger than four builds extra rows at
fill time but is not exercised by a shipped mode definition.
