# Derive client damage on the server

**Status:** implemented 2026-12-12 · **Severity:** S1 · **Confidence:** confirmed · **Effort:** M

**As built:** the RPCs no longer carry a number at all. `_direct` sends
`(attacker, target, headshot, cause)` and `_aoe` sends `(slot, centre, cause)`; the server
derives the damage and radius in `Game._remote_direct_damage`/`resolve_remote_aoe`, spends
the slot on its own copy, re-traces a knife's ray (`_knife_reaches`), and requires a slam's
centre within 2 m of its caster. Only `knife` and `slam` are accepted: a deflection is
resolved by the authority where the round lands, so a client's `"deflect"` request is
refused (`Refuse a forged deflection hit`). The knife's squad mark is applied by the
authority too. Verified by `[remote combat]` and by a two-process forged-deflection stage in
`tests/net_smoke.sh`.

## Problem

Two combat RPCs carry a damage number the server never checks. `_direct` and `_aoe` are
`any_peer` RPCs (`core/net.gd:130`, `123`), and their handlers (`core/game.gd:931`,
`952`) validate only who sent them and where — never how much. A player on the LAN with a
modified build sends their own number and the server applies it: one kill through
`_direct` on any enemy at any distance, or a whole wipe through `_aoe` with an inflated
radius. In a one-life, best-of-seven match, that decides every round.

## Evidence

- `core/net.gd:130` — `_direct(attacker_slot, target_slot, amount, headshot)`, `any_peer`.
- `core/game.gd:931-948` — `resolve_remote_direct` checks that the attacker pawn exists, that
  `sender_peer` owns it, and that the teams differ. It does **not** check `amount`, distance or
  line of sight, then calls `_apply_damage(a, t, amount, ...)`.
- `core/net.gd:123` — `_aoe(slot, center, radius, damage)`, `any_peer`.
- `core/game.gd:952-965` — `resolve_remote_aoe` checks ownership and that `center` is within
  12 m of the caster, then `_resolve_aoe` (`core/game.gd:968`) damages **every** living enemy
  within the client's `radius` by the client's `damage`.
- Contrast the path that is right: `resolve_remote_shot` (`core/game.gd:841`) re-casts the ray
  server-side and computes damage from `shooter.stats.damage_at(dist)` (`core/game.gd:852-960`).
- Callers that must keep working: `classes/abilities.gd:747` (knife, `g.power`),
  `classes/ability_fx.gd:128` (Precise Deflection throws the round back at its shooter),
  `classes/abilities.gd:653` (slam, `g.power`), `classes/ultimate.gd:129,142` (quake, rush).

## Desired behaviour

The amount of damage a remote cast applies is one the **server** can derive from its own
data; the server rejects a request whose magnitude it cannot attribute. Legitimate casts
(knife, deflection, slam, quake, rush) apply exactly what they do today.

## Approach

Add a `cause` to both RPCs and resolve the number server-side from the attacker's own
patched definitions:

- `"knife"` — the attacker's gadget slot whose `kind` is `knife`, `power`.
- `"deflect"` — `shooter.stats.damage_at(distance)`; note the "attacker" here is the shield
  owner and the "target" is the shooter, which is the existing argument order.
- `"slam"` — the attacker's slot whose `kind` is `slam`: `radius`, `power`.
- `"quake"` / `"rush"` — the attacker's ultimate `def`: `radius`, `power`, and only when that
  is the ultimate actually equipped.

Rejected alternatives:

- *Turn `_direct`/`_aoe` into a re-raycast like `_shot`.* That changes knife and deflection
  from "the ability decides who it hit" to "the ray decides", and deflection's whole rule is
  that the pane sends the round back to whoever fired it.
- *Only clamp `amount` to a global maximum.* Trivial, but the clamp is a balance number the
  definitions already own, and it would silently weaken a future stronger knife.

## Changes

1. `core/net.gd` — add `cause: String` to `_direct` and `_aoe` (one script holds every `@rpc`,
   so the checksum cannot diverge inside the build).
2. `core/game.gd:931`, `952` — take `cause`, resolve `amount`/`radius` from `Db`/the loadout,
   reject an unknown cause or a mismatched ultimate. Keep the existing checks.
3. Callers — pass their cause: `classes/abilities.gd:747`, `classes/ability_fx.gd:128`,
   `classes/abilities.gd:653`, `classes/ultimate.gd:129,142`.
4. `tests/` — extend the net test harness with a case that sends an inflated amount and
   asserts the victim loses at most the definition's value.

## Risks and rollback

The RPC signature changes, and `docs/multiplayer.md` already requires both peers to run the
same commit, so a mixed LAN is unsupported exactly as it is today. Rollback is reverting the
commit; no data or save format changes. A cut-off mid-AoE leaves no state behind.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . res://tests/tests.tscn
bash tests/net_hit_feedback.sh
```

The suite's existing TTK, knife and ultimate cases must stay green. New assertion: a
`_direct` request for 9999 on a fresh 200 HP victim removes at most that cause's defined
amount; a `_aoe` with radius 50 hits only the def's radius.

## Out of scope

- Lag compensation, rewind and movement reconciliation (documented as absent).
- Making `_shot` stricter; it already derives its damage server-side.

## Open questions

- None that change the shape; the exact per-cause number is read from the definitions, not
  decided here.
