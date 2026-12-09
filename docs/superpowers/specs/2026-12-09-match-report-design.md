# Match report — design

**Status:** implemented · **Date:** 2026-12-09

## Intent

Every match ends on the result panel, and that panel is the one screen every player reads.
It currently reports only the local player's kills, deaths, damage, level and XP. The match
already collects the rest of the story: per-slot totals survive the rounds
(`Game.match_stats`), the roster carries every operator and class, and the round reasons are
known when a round ends. None of it reaches the screen, and a guest never sees the other
squad's numbers at all.

The change turns `MATCH_END` into an after-action report: the scoreline, one chip per round,
the match MVP, and both squads' kills, deaths and damage. The host's totals travel in the
match state, so a LAN guest reads the same report as the host.

## Why this one

It follows from what the game already is and already knows:

- **The core loop is the squad, not one operator.** A 4v4 one-life round makes every
  teammate's survival part of the player's round. A result screen that hides the squad is
  missing the point of the mode.
- **The data is already there.** `match_stats` is banked every round for the tab scoreboard;
  the result panel ignores it. The roster already reserves `kills` and `deaths` fields that
  are sent as zeroes and never read. This surfaces latent capability instead of adding a
  new system.
- **The moment is guaranteed.** Every match ends here, offline and online. A feature on this
  screen is seen without the player having to learn a new key or open a menu.
- **It fits the tactical identity.** A round-by-round strip is a scoreboard with a memory:
  it shows *when* the match turned, not only who won. That is closer to the Rainbow Six
  pacing than a bigger kill count is.

## Goals

- The result panel tells the whole match: score, round order, MVP, and both squads.
- A LAN guest and the host show the same report.
- The rules behind the MVP and the round strip are testable headless, without a display.
- No new assets, no new input, no schema or profile change.

## Non-goals

- No new statistics (accuracy, assists, headshots, plants). The data does not exist yet.
- No killcam, death recap or replay. That is a camera and network feature, not a report.
- No persistent match history. The report describes the match that just ended.
- No change to the tab scoreboard, the round flow or the MVP's effect on XP. The MVP is a
  label, not a reward.

## Anti-goals

- A report that disagrees between host and guest. That breaks the shared match.
- A panel that only fits 1600 × 900 or only works offline.
- An MVP that appears at 0 kills / 0 damage because the match had no fight to judge.

## Constraints

- The whole UI is built in code; there is no `.tscn` to edit and no new asset to import.
- The shipped mode is 4v4, best of seven (first to four). Roster slots are fixed per match.
- The result panel has to fit inside the project's 1280 × 720 capture size and the default
  1600 × 900 window.
- A round can be drawn and replayed; the history can hold more entries than the mode's round
  cap. The strip must show what was played, not clip it.

## Approaches

1. **Extend the existing result panel** — the chosen approach. Reuse the panel, the roster,
   `match_stats` and the round-end reasons; add a round strip, an MVP line and two team
   tables. It changes the screen players already reach and needs no new navigation.
2. **A round-start lineup card** — a VS card during the three-second freeze, naming both
   squads and their operators. It is noticeable every round, but it competes with the
   deploy clock, shows no outcome, and adds a screen every player must dismiss or wait
   through. Rejected: cosmetic, and the freeze is for orienting, not reading.
3. **Killcam / death recap** — follow the killer's camera after death. It is the strongest
   moment-to-moment addition on paper, but it needs a second camera path, a network payload,
   and a rule for what a teammate sees. Too large for one addition, and it risks the
   spectator camera that already works. Rejected for this pass.

## Design

### Data

- `Game.round_history` gets one entry per finished round: `{round, winner, reason}`. `-1`
  is a draw. It is cleared when a match starts or the player leaves to the menu.
- `Game.match_mvp()` returns the best slot from `slot_stats()`: **most kills, then most
  damage, then fewest deaths**, ties settled by roster order. A slot with no kills and no
  damage never wins it (a death alone is not impact); a match with nothing recorded returns
  `{}`.
- The host sends `round_history` and each roster entry's match totals in the match state.
  A guest stores the totals in `_synced_stats`, and `slot_stats()` prefers them while online.
  The roster's existing `kills` and `deaths` fields stop being placeholders.

### Panel

The result panel grows from 520 to 720 px and keeps the same dark panel, title and buttons:

```
MATCH REPORT
VICTORY
AZURE  4  —  2  EMBER
ROUND BY ROUND
[1][2][3][4][5][6][7]
MATCH MVP
Kestrel · RANGER — 9 K · 1 D · 1540 DMG
AZURE                     EMBER
OPERATOR CLASS K D DMG    OPERATOR CLASS K D DMG
… four rows per team …    … four rows per team …
YOUR MATCH — …
[ PLAY AGAIN ] [ MAIN MENU ]
```

- **Round strip** — one chip per mode round, filled from `round_history`. A win wears the
  team colour, a draw is neutral, and an unplayed round keeps the empty track. A replay
  adds a chip, so a long match is not truncated.
- **MVP** — name, class, kills, deaths and damage. The MVP's row is tinted and marked
  `MVP`; the local player's line says `(YOU)` when the MVP is theirs.
- **Team tables** — both squads in roster order with class, K, D and DMG. They read match
  totals, not the last round's pawns.
- **Your match** — the existing local line, relabelled, with level and XP unchanged.

### Layout and testing

The panel is a `VBoxContainer` in the existing `CenterContainer`. The two squad blocks are
an `HBoxContainer` of two `VBoxContainer`s; every row is an `HBoxContainer` with fixed cell
widths and the name expanding. Both blocks fit in the 720 px panel at 1280 × 720.

The MVP comparison, the round-strip colours and the panel labels are checked by
`tests/run_tests.gd`: the rules are static functions or read back from the panel's labels,
so no display is needed. The panel was also captured by `tests/ui_layout.gd` at 1280 × 720
with a seeded 4–1 scoreline and a five-round history, and viewed: it fits, both tables fill
four rows, and the strip's colours match the rounds. `tests/net_smoke.sh` ends a synthetic
match on the host and asserts that the guest receives the same totals and history. The
1600 × 900 composition was not captured.

## What is left to the builder

- A 1600 × 900 capture and a guest's result panel opened in a window. The data it reads is
  asserted over two processes; the guest's drawn panel is not.
- Anything beyond the shipped 4v4: a mode with a bigger team gets extra rows built at fill
  time, but it is not exercised by a mode definition in this build.
