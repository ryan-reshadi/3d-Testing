# Let the server own temporary armour and the pod

**Status:** implemented 2026-12-12 · **Severity:** S2 · **Confidence:** confirmed (code trace; not yet a live two-client repro) · **Effort:** M

**As built:** Adrenaline and the Supply Pod are routed through `request_ability`, so the
server spends the slot and runs `execute(server=true)`. `Game.grant_bonus` grants the pool
and broadcasts `_bonus` to every peer; `apply_remote_bonus` applies it there. The pod is a
routed prop (`spawn_kind("pod")`), and `PodNode` grants armour only when `Game.is_server()`,
while each peer refills the ammo of the bodies it drives. `_apply_damage` now mirrors the
damage the body took, and `Health.apply_damage` returns armour spent plus hit points lost.
The Resupply Field ultimate uses the same routed pod. Verified by `[temporary armour]` and
`[damage accounting]`.

## Problem

Temporary armour and the Warden's supply pod are applied by whichever machine cast them, and
that machine's copy is the only one that ever sees them. On a LAN, a client spends Adrenaline,
its own health bar absorbs the next 25 damage, the server applies that damage in full, and the
player dies with the bar still showing HP. Meanwhile a teammate walking through the pod gets
nothing and never sees it, because the pod only exists on the caster's screen.

## Evidence

- `classes/abilities.gd:659-661` — Adrenaline runs `pawn.health.add_bonus(g.power, g.duration)`
  inside `_execute`, the legacy path that runs **only on the caster**: `use` (`:301`) routes only
  `ROUTED_KINDS` (`barrier` is legacy; `adrenaline` and `pod` are not in the list, `:23`), and
  `_use_routed`/`request_ability` are never reached for them. Adrenaline is in every class
  (`data/classes.tres:15,29,43,57,71`).
- `classes/abilities.gd:675` — the supply pod runs `AbilityFx.spawn_pod(...)` in the same local
  path, so the pod node exists on the caster only; `spawn_effect` (`:460`) has no `"pod"` case
  and `AbilityFx.spawn_kind` (`classes/ability_fx.gd`) does not either.
- `classes/ability_fx.gd:40-48` — `PodNode` walks `Game.all_pawns()` on **its own** machine and
  calls `refill_ammo()` + `health.add_bonus(8)` on the local copies; the server's authoritative
  copies never change.
- `core/game.gd:979-984` — `_apply_damage` mirrors `amount` (requested) through `send_hurt`, not
  the `applied` value `take_damage` returned, so the client's local absorption is never corrected.
- `docs/multiplayer.md` trust table says ability *effects* (pod included) are local "and their
  damage goes through the server" - but the pod has no damage, only the resupply benefit, and
  it does not go through the server anywhere.

## Desired behaviour

Adrenaline's +25 pool and the pod's ammo/armour land on the authoritative pawn and appear the
same on every peer: the caster sees the pool immediately (prediction), the server holds it, and
every other peer's copy agrees. A teammate walking into a pod gets the resupply on the server.

## Approach

1. Make the armour grant authoritative and mirrored: the caster predicts locally (as today) and
   sends a request; the server applies `Health.add_bonus` and broadcasts a new `_bonus` mirror
   RPC, so each peer's copy of the patient carries the same pool.
2. Route the pod like the other world props: add `"pod"` to `spawn_kind`, have the caster request
   it through `request_ability`/`spawn_ability_fx`, and let `PodNode`'s resupply loop run
   **server-side only**, publishing ammo/armour through the existing `send_heal` mirror.
3. Mirror `applied` instead of `amount` in `_apply_damage`, so any residual local-only pool can
   never drift the bar.

Rejected alternatives:

- *Make the whole pawn server-authoritative.* Contradicts the documented client-authoritative
  movement model and would rewrite every control path.
- *Delete the pod's resupply and call it a visual.* That removes a documented Warden ability.

## Changes

1. `core/net.gd` — add `_bonus(slot, amount, duration)` as an authority RPC (same script as every
   other RPC, so the checksum stays in one place).
2. `core/game.gd` — `request_bonus`/`resolve_remote_bonus`/`apply_remote_bonus`; `_apply_damage`
   sends `applied`; allow `"pod"` in the routed spawn path.
3. `classes/abilities.gd` — route `"adrenaline"` and `"pod"`; the caster predicts, the server
   applies.
4. `classes/ability_fx.gd` — `spawn_kind` gains `"pod"`; `PodNode` heals only when
   `multiplayer.is_server()`, and mirrors through `Game.request_heal`.
5. `docs/multiplayer.md` — move pod/adrenaline from the "local" row to the server-owned row, and
   state what the caster predicts.

## Risks and rollback

Double application is the risk: if both the prediction and the mirror land on the caster, the
pool grows twice. Mirror only to peers other than the caster, as `_ability_fx` already does. The
RPC addition forces the same build on both peers, which the docs already require. Rollback is the
commit revert; `Health.bonus` is per-round state, so no save migration is involved.

## Verification

```bash
GODOT="/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . res://tests/tests.tscn
bash tests/net_smoke.sh
```

New assertion (fails before, passes after): with two clients, cast Adrenaline on one, take a
30-damage hit, and assert both peers report the same `health.total()` (200 - 5, not 200 - 30 on
one side and 200 - 5 on the other). A pod placed by one client must exist on the other's root
and must restore ammo there.

## Out of scope

- Lag compensation and rewind.
- Any change to the health-pack (map) path, which is already server-owned
  (`map/health_pickup.gd:117`, `_is_authority`).

## Open questions

- Whether Adrenaline should mirror to every peer or only to the caster and the server. Every peer
  is simpler and matches the HUD's need to draw a teammate's bar.
