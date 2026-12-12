# Let the server know a weapon's ammo

**Status:** implemented · **Severity:** S3 · **Confidence:** suspected · **Effort:** M

**As built:** `Game` keeps `_shot_budget` per pawn slot, spent in `resolve_remote_shot`
(`_take_shot_budget`). The bucket holds one magazine and refills at the weapon's own cycle
rate (`_shot_capacity`, `_shot_rate`, with `SHOT_BUDGET_SLACK` 1.2 for a fire rate the caster
raised itself). A trigger pull counts one cycle however many pellets it sends, so the
allowance is counted in pellets. `Game.grant_ammo` fills it again, and `PodNode` calls it on
the authority next to the armour grant, so a resupplied client is not refused after a pod.
The budget is cleared at round start. Verified by `[fire budget]`.

## Problem

A shot is a request with no ammunition behind it. `Weapon.try_fire` decrements the local
magazine, then `Game.request_shot` sends the ray; `resolve_remote_shot` re-casts the ray and
applies damage without ever asking whether that weapon had a round to fire. A client with a
modified build can fire a dry weapon forever. The same gap makes the supply pod's ammo
refill unverifiable: each peer refills its own copy, and the host cannot tell whether a
guest really had the reserve it claims.

## Evidence

- `weapons/weapon.gd` `try_fire` — `ammo -= 1` happens only on the firing client.
- `core/game.gd` `resolve_remote_shot` — checks phase, liveness, ownership and the 3 m eye
  offset, then `_resolve_shot`. No ammo, magazine, reload or fire-rate check.
- `classes/ability_fx.gd` `PodNode._process` — `p.refill_ammo()` only for
  `p.is_controlled_here()`, so the refill is a local prediction with no authoritative copy.
- `docs/multiplayer.md` — the trust table does not name ammo at all, which is honest: there
  is no authority over it.

Suspected, not reproduced: the exploit needs a modified client. The code path is a direct
trace, and no test can show a legitimate client losing a shot today.

## Desired behaviour

A client cannot fire more rounds than its weapon, magazine and reload time allow, and a pod's
resupply reaches the same reserve the client will fire from. A fair client sees no change.

## Approach

Add a **fire budget** on the authority rather than replicating the weapon:

- `Pawn` (or `Game`) keeps `slot -> {rounds, at}` for remote shots.
- On an accepted `_shot`, allow at most `fps_cooldown()`-spaced shots plus a small burst
  allowance (a magazine) and a reload-sized gap: `rounds = min(capacity, rounds + elapsed *
  rate)`, reject when `rounds < 1`, otherwise `rounds -= 1`.
- A pod's refill on the authority raises the target's stored `rounds` (and mirrors nothing:
  ammo is not drawn on another player's screen), so the budget follows the resupply.
- Refill the budget at round start, next to `_heal_credit.clear()`.

Rejected alternatives:

- **Replicate the magazine/reserve.** Correct and the most faithful, but it turns a purely
  local, predicted state into networked state and touches the HUD, both weapons and the
  swap path. Too large for the remaining risk.
- **Reject every shot while `ammo == 0` on the client.** The client is the untrusted side;
  this is the current state with extra words.

## Changes

1. `core/game.gd` — a per-slot shot budget, taken in `resolve_remote_shot`, refilled at round
   start and by `grant_ammo` (called from the pod).
2. `classes/ability_fx.gd` — the pod asks `Game.grant_ammo(p)` on the authority, which
   raises the budget to a full magazine as well as the local reserve.
3. `tests/run_tests.gd` — a remote shot loop on a dry weapon: only the budgeted number of
   shots land, and a pod in range raises the allowance.
4. `docs/multiplayer.md` — one row for ammo.

## Risks and rollback

An autoreload at an awkward moment (swap, pod, ability) could make a fair client's shot
land in a gap where the server's budget is empty; the burst allowance is what absorbs that.
A cheat client is slowed, not stopped, because the server still does not know the magazine.
Rollback is the commit revert; the budget is in-memory per round.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --fixed-fps 60 res://tests/tests.tscn
bash tests/net_smoke.sh
```

New assertion: a loop of 200 remote shots inside one second lands at most the magazine plus
the elapsed rate; after a pod tick, the next shot lands again.

## Out of scope

- Lag compensation and rewind.
- The host's own shots and bots' shots, which are trusted code.
- HUD ammo, which reads the local prediction and stays as it is.

## Open questions

- Whether the budget should be per weapon or per pawn. Per pawn is simpler and matches the
  swap cooldown; per weapon would let a swap reset it, which is the thing being prevented.
