# Improvements — NULL SECTOR — 2026-12-09

## What this project is

A Godot 4.7 4v4, one-life, round-based tactical shooter/RPG (Rainbow Six pacing, Destiny
class fantasy), played by its author and friends offline against bots and over LAN. Every
mesh, texture, sound and effect is generated in the repository.

## Scope of this pass

This is the **feature half** of the improvement loop: what should the project become next.
The bug half was run on 2026-12-04 and its six plans are still the current repair list
(`docs/improvements/2026-12-04/findings.md`). No new bug audit was attempted here, so this
pass makes no claim that the older findings are fixed or that the tree is bug-free.

The user asked for one solid, noticeable addition and for it to be implemented in the same
session. The brainstorming approval gate was therefore treated as answered by that
instruction: the direction below was chosen, documented and built. The chat did not offer a
menu, because the request was for a decision plus implementation, not a design discussion.

## Checks run

| Command | Result |
|---|---|
| `godot --headless --path . --quit-after 3` | pass — no script, parse or resource errors |
| `godot --headless --path . --fixed-fps 60 res://tests/tests.tscn` | pass — `--- 2817 checks, 0 failures ---`, `TESTS_OK`, exit 0 |
| same run, at exit | ObjectDB/resource leak warnings (8 / 3 in the final run, varying; a verbose run names audio playbacks, not report nodes; the harness tolerates these) |
| `godot --path . res://tests/ui_layout.tscn --resolution 1280x720 -- --no-stretch` | pass — `--- 780 checks, 0 failures, 11 shots ---`, `UI_LAYOUT_OK`, exit 0 |
| `bash tests/net_smoke.sh` | pass — `NET_SMOKE_PASS`, with `SERVER_REPORT_ENDED`, `CLIENT_REPORT_STATS slot=100 kills=3 deaths=1 damage=300 history=1`, `CLIENT_REPORT_CHECKS_OK` |

Not run: `bash tests/run_all.sh` and the weapon/render capture scenes. The UI layout
capture ran at 1280 × 720 only. The net smoke now covers a synthetic MATCH_END on two
processes, but it does not open the result panel on the guest.

## Raw material

| ID | Area | What already exists | Evidence |
|---|---|---|---|
| R1 | results | `match_stats` banks every round's kills, deaths and damage; the tab scoreboard reads it; the result panel reads only the local pawn | `core/game.gd:36-41,506-520` · `ui/hud.gd:735-778` · `ui/overlays.gd` old `fill_result` |
| R2 | round flow | A round's winner and reason are known when it ends, but only the last one is kept | `core/game.gd:584-596` |
| R3 | multiplayer | The match state sends `kills` and `deaths` on every roster entry as hard-coded zeroes, and the client ignores them | `core/game.gd` old `_public_roster` |
| R4 | class identity | Every roster entry carries the operator name and class for the whole match, so a report can name the class without a lookup | `core/game.gd:_build_roster` |
| R5 | round pacing | Rounds can be drawn and replayed, and the reason is a short phrase, so a report can show order without new prose | `docs/design.md` · `tests/match_run.gd:339-348` |

## Directions considered

### A — Match report on the result panel (chosen)

Replace the local-only result card with an after-action report: scoreline, round strip, MVP,
and both squads' kills, deaths and damage. The data exists (R1–R3), the screen is seen by
every player at the end of every match, and a LAN guest can be brought into agreement with a
small state addition. Smallest version: round strip plus team tables and an MVP label.
Cost: one panel rebuild, one game-side history array, a stats field in the match state, tests.
Risk: a wider panel can crowd a 1280-wide capture; the layout has fixed cell widths and was
sized to fit. It does not dilute the tactical identity; it is the identity.

### B — Round-start lineup card (runner-up)

A VS card during the three-second freeze showing both squads and their operators. It is
noticeable every round and uses the same roster data. It is runner-up because it is
cosmetic: it changes the wait before a round, not what the player learned from it, and it
competes with the deploy clock. Kept as a candidate for a later pass.

### C — Killcam / death recap (rejected)

Follow the killer's camera after death, then return to the squad spectate. The strongest
moment-to-moment idea, but it needs a camera path, a network payload and a teammate-visibility
rule. It risks the existing spectator camera and is too large for one addition.

## Why A leads

The product's central claim is that one life matters and the squad wins the round. The result screen currently tells the player about themselves only, at the exact moment the
match's story is complete. The report turns data the game already collects into the answer
to "how did that match go?", and it makes the host and guest agree, which the old
scoreboard did not.

## Plans written

- [01 — Match report](plans/01-match-report.md) — implemented and tested in this pass.

## Considered and rejected

- **A new stat block (accuracy, assists, headshots)** — the data does not exist; inventing
  it would change the simulation for a label.
- **Persistent match history** — a report of the match that just ended needs no profile
  schema, migration or storage. A history browser would.
- **An MVP that awards XP** — balance work the user did not ask for; the label is enough.
- **A full round-reason list on the strip** — the reasons are long ("time — more players
  alive") and would turn a row of chips into a paragraph. The colour and order carry the
  shape; the result toast already names the last reason.

## Limits of this pass

- Only the feature half was scanned; bug findings from 2026-12-04 were not re-verified.
- The result screen was captured at 1280 × 720 (`--no-stretch`) and viewed twice: first
  with no recorded fighting (the MVP block reads "no fight to judge"), then with a seeded
  4–1 scoreline and a five-round history. Both fit, both tables fill four rows, and the
  colour strip matches the score. The 1600 × 900 composition and hover/focus states were
  not viewed.
- `bash tests/run_all.sh` and the weapon/render capture scenes were not run. The net smoke
  now ends a synthetic match and asserts that the guest receives the host's totals and
  round history; it does not open the guest's result panel.
- The exit-time leak warnings are audio objects (`AudioStreamWAV`, `AudioStreamPlaybackWAV`
  under `--verbose`), not report nodes, and their count varies between runs (2 / 1 on
  2026-12-04, 6 / 3 and 8 / 3 here). The harness tolerates them; this pass did not trace
  which test leaves the playbacks alive.
- Performance was not measured. The report does no per-frame node creation; the round strip
  rebuilds its styleboxes only when the round history changes.
