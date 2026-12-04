# Gate combat RPCs on the LIVE phase

**Status:** implemented this session (`Hold remote combat to the live round`) · **Severity:** S3 · **Confidence:** confirmed (code trace) · **Effort:** S

## Problem

The server resolves shots and ability casts no matter what phase the round is in. Firing during
the 3-second deploy freeze is blocked only on the client, so a modified client can take the first
kill of a round before anyone can move, and can keep firing during ROUND_END and MATCH_END while
the pawns are still alive.

## Evidence

- `core/game.gd:841-849` — `resolve_remote_shot` checks liveness, sender ownership and 3 m, then
  resolves; no `phase` or `is_frozen()` check.
- `core/game.gd:1237-1253` — `resolve_remote_ability` likewise; `resolve_ultimate`
  (`:1108-1110`) is the only one that checks `phase != Phase.LIVE`.
- Client-side gates that a tampered client simply skips: `weapons/weapon.gd:79,107`,
  `classes/abilities.gd:152,302`, `classes/ultimate.gd:92`.
- During FREEZE and ROUND_END pawns are alive (`core/game.gd` despawns them only after the
  round-end phase), and `_check_elimination` bails outside LIVE, so a freeze-phase kill turns
  the first live tick into a one-sided elimination.

## Desired behaviour

No shot, AoE, direct damage, heal or cast applies unless the match is LIVE. A freeze-phase or
post-round shot changes no HP.

## Approach

Add `if phase != Phase.LIVE: return` to the server-side handlers: `resolve_remote_shot` (`:841`),
`resolve_remote_ability` (`:1237`), `resolve_remote_direct` (`:931`), `resolve_remote_aoe`
(`:952`), `resolve_remote_heal_direct` (`:1307`). Keep `resolve_ultimate`'s existing check.
Do not gate the server's own `resolve_ability`, so bots and the host keep their current
behaviour inside a live round; they already go through the same phase checks in practice.

Rejected alternative: *gate in `Net` senders.* The sender is the untrusted side, so the check
must live where the damage is applied.

## Risks and rollback

A legitimate edge case is the last frame of a round, where a shot fired just before the clock
expires arrives after ROUND_END: it is dropped. That is the intended trade (a scored round must
not change), and it matches how ultimates already behave. Rollback is the commit revert.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . res://tests/tests.tscn
"$GODOT" --headless --path . --fixed-fps 60 res://tests/match_run.tscn
```

New assertion: call `_resolve_shot` while `phase == FREEZE` and assert the victim's HP is
unchanged; it changes today. Existing cases in `[match flow]`, `[bot match]` and `[weapon net]`
must stay green.

## Out of scope

- Phase timing, the freeze duration, or round scoring.
- Freeze-phase movement (already frozen by state).

## Open questions

- Whether a heal should also be refused during FREEZE. The design calls the freeze a deploy
  freeze; refusing all combat is the consistent choice.
