# Correct the README's controls and health-pack count

**Status:** implemented 2026-12-12 · **Severity:** S4 · **Confidence:** confirmed · **Effort:** S

**As built:** the Controls table has a `Quick Med | V` row, the pack sentence reads "five to
seven" (Foundry 5; the other ten arenas 6 or 7), and the stray "twelve-" is gone. No code
changed; the counts were re-read from `map/*.gd`.

## Problem

Two statements in the README's front matter disagree with the code and the rest of the docs,
so a new player reads a control that does not exist and a pack count that Foundry does not have.

## Evidence

- `README.md:25-35` — the Controls table lists `Reload R`, `Abilities Q, E`, `Ultimate G`,
  `Swap/select X, 1, 2`, and neither the Quick Med nor `V`. But Quick Med is bound
  (`core/input_setup.gd:18` `"ability_3": [KEY_V]`, read at `player/human_intent.gd:60-67`),
  implemented (`classes/abilities.gd` `QUICK_MED_SLOT`), and documented in the design
  (`docs/design.md:83`, "a **Quick Med** in a third slot (V)").
- `README.md:55-56` — "Every arena carries six or seven health packs built into its layout".
  Foundry places five (`map/foundry.gd:258-268`, `health_pickup_positions`), the roster column
  in `docs/maps.md` shows 5 for Foundry and 6-7 elsewhere, and `docs/design.md:22` says "Five
  fixed health packs".
- Also `README.md:21` — "**ARENA ‹ ›**: twelve-class-agnostic picker over eleven maps": the
  word "twelve" has no referent (the picker is class-agnostic over eleven maps).

## Desired behaviour

The README's controls table names every bound control, including Quick Med, and its pack
sentence matches the smallest arena (five) and the largest (seven).

## Approach

- Add a row to the Controls table: `| Quick Med | \`V\` |` beside Abilities/Ultimate.
- Rewrite the pack sentence to "Every arena carries five to seven health packs built into its
  layout, at least one per named segment ..." (keeping the 50 HP / 25 s details that follow).
- Remove the stray "twelve-" in the ARENA bullet; if it was meant to name something (a count of
  something else), name it.

Rejected alternative: *change the game to match the README* (bind Quick Med to another key,
add a sixth pack to Foundry). The design and the tests are the source of truth here, and
changing `map/foundry.gd` would touch the map/nav assertions.

## Changes

1. `README.md` — one new Controls row; one sentence in "Rules"; one word in the menu list.
2. No code change.

## Risks and rollback

None; docs only. Rollback is the commit revert.

## Verification

Read the table against `core/input_setup.gd` (every action bound there is named) and the pack
sentence against `docs/maps.md`'s Packs column. No command is required.

## Out of scope

- The rest of the README, whose counts already match (11 maps, 16 attachments, 5 classes).
- `docs/design.md`, which already says five.

## Open questions

- What "twelve" in `README.md:21` was meant to describe; delete it unless it names something.
