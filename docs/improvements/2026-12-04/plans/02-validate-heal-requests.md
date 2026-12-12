# Rate-limit and attribute heals

**Status:** implemented 2026-12-12 · **Severity:** S2 · **Confidence:** confirmed · **Effort:** S

**As built:** a per-healer token bucket (`HEAL_BUDGET_RATE` 55 hp/s, `HEAL_BUDGET_BURST` 60)
replaces the 30-point clamp in `resolve_remote_heal_direct`, and it is cleared at round
start. The single-request cap is now the burst, not 30, so a Quick Med's 50 lands whole
(it used to be cut to 30 online). Verified by `[heal budget]`.

## Problem

`_heal_direct` lets any client heal any teammate - including itself - 30 HP per call, as
often as it can send the RPC. Nothing checks that the healer is channelling the med beam or
landed a Quick Med, and nothing rate-limits it. A modified client is immortal under fire while
it farms its ultimate meter, since restored health charges the meter exactly like damage does.

## Evidence

- `core/net.gd:237` — `_heal_direct(healer_slot, target_slot, amount)`, `any_peer`.
- `core/game.gd:1307-1317` — `resolve_remote_heal_direct` requires the server, both pawns, that
  `sender_peer` owns the healer, and 30 m; it clamps the amount to 30 and applies it.
- `core/game.gd:1320-1337` — `_apply_heal_amount` only needs the same team, then charges
  `healer.ultimate.add_damage(healed)`.
- The legitimate senders tick at a fixed rate: `classes/abilities.gd` `_med_tick` (4 Hz, 22 hp/s
  primary, 10 hp/s chained, 8 hp/s self) and `_tick_quick_med` (50 HP once per 20 s cooldown).
- By contrast, `request_zone_tick` (`core/game.gd:1279`) is server-only and the blight pool's
  damage comes from the server's own definition - that is the pattern to copy.

## Desired behaviour

A heal only lands if the server can attribute it to a channel or windup at the design's rate:
~22 hp/s to the patient, ~10 hp/s per chained ally, 8 hp/s to the Support itself, and one 50 HP
Quick Med per 20 s. A dead or frozen caster heals nothing.

## Approach

Add a per-healer token bucket on the server: allow at most the design's own maximum throughput
(sum of the beam's primary + two chains + self, plus one Quick Med in a window) and reject the
rest. This keeps a cheating client from exceeding a rate a real Support can reach, without
replicating the beam channel state that is predicted locally.

Rejected alternatives:

- *Replicate the beam channel and validate against it.* Correct but a much larger change, and it
  turns a purely visual, client-predicted channel into networked state.
- *Require `healer.loadout.class_id == "support"`.* The Quick Med is available to every class
  (`classes/abilities.gd` `QUICK_MED_SLOT`), so a class check would break a documented feature.

## Changes

1. `core/game.gd` — in `resolve_remote_heal_direct`, consult a per-slot budget (reset every
   round in `reset_health_pickups`-adjacent round setup) and drop the request over budget; keep
   the existing distance/team/ownership checks. Refuse when `phase != LIVE` (see plan 04).
2. `core/game.gd` — no change to the server's own `resolve_heal`, which legitimately runs at
   full speed.
3. `tests/` — a two-client case that sends heal requests in a tight loop and asserts the healed
   total over one second stays within the budget.

## Risks and rollback

A too-tight budget silently weakens the Support's beam in a fair match; pick the number from
the definitions rather than a guess, and assert it in a test. Rollback is the commit revert; the
budget is in memory per round and resets naturally.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . res://tests/tests.tscn   # [support], [teammate health] cases
bash tests/net_hit_feedback.sh
```

New assertion: spamming `_heal_direct` for 1 s restores no more than the defined throughput;
a real `_med_tick` still restores 22 hp/s.

## Out of scope

- The server's own Quick Med and pod heals, which do not travel through this RPC.
- Rebalancing the med beam's numbers.

## Open questions

- Whether the budget should be per-pair (one healer to one patient) or per-healer. Per-healer is
  simpler and matches the "one beam at a time" rule; confirm before implementing.
