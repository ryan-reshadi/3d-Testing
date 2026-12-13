# Multiplayer

## Transport

High-level Godot multiplayer over **ENet** (UDP, port `7777`). One peer hosts and acts as the
server (peer id `1`); up to 8 peers connect. Offline play uses an `OfflineMultiplayerPeer`,
which reports itself as the server, so the same code path runs in both cases.

All RPCs live in **one script** (`core/net.gd`), because Godot checksums `@rpc` method names
per script: keeping them in one place makes a checksum mismatch between builds impossible to
introduce by accident.

## Trust model

| System | Authority |
|---|---|
| Match phase, round timer, scores | Server only |
| Damage, kills, ability AoE, marks | Server only. A remote hit names its cause (knife, slam); the server reads the magnitude from that pawn's definitions, re-traces the knife's ray and refuses any other cause |
| Pawn movement | Client simulates its own pawn; server sanity-checks |
| Ammo | The magazine and reserve are the shooter's own. The server keeps a fire budget per pawn (one magazine, refilled at the weapon's cycle rate) and refuses shots past it, and a pod's resupply fills that budget too |
| Recon pulse and scout drone | Server grants the paint and spawns the drone, then mirrors both; the slot and its cooldown are checked there. A reveal a peer grants itself is ignored, and the pulse's contact count is the server's own tally of the paints it made, sent back to the caster |
| Slam | Local prop; its damage and radius go through the server |
| Adrenaline, supply pod and Resupply Field | Server grants the armour and spawns the pod, then mirrors both; the caster predicts neither |
| Carried ability props (shields, blight pools, static fields) | Server spawns and broadcasts; the caster predicts only its own body state |
| Contact Barrier wall | Server spawns and broadcasts; it takes the hits there and sends the cooldown it earns back to the caster |
| Med beam healing | Server resolves the heal; beam segments are relayed to every peer. Requests share a per-healer budget of about 55 hp/s, so a Quick Med's 50 still lands whole |
| Squad pings | Client asks; the server checks the sender owns the pawn and that the point is within reach of it, then broadcasts the callout. Each peer draws only its own team's |
| Bot AI | Server only |

Server checks on incoming fire: sender owns the pawn, the shot origin is within 3 m of that
pawn's eye, and the raycast is done server-side from the supplied direction. Each shot also
spends a round from that pawn's fire budget, which holds one magazine and refills at the
weapon's own cycle rate (a trigger pull counts one cycle, however many pellets it sends), so
a weapon with no ammunition behind it stops landing hits. A remote ability
hit carries a cause, never a number: the server reads the damage and radius from the
attacker's own definitions, refuses a cause the pawn does not carry, and spends the slot
before it applies anything, so an ability cannot be repeated inside its cooldown. A knife is
re-traced from the caster's eye with a teammate or a wall ending the line, and a slam must be
centred on its caster (within 2 m) and uses the gadget's radius, not the client's. A
deflection is resolved by the authority where the round lands, never from a client request. A routed
ability cast checks the same ownership and eye offset, rejects a destination more than 9 m
away, and re-checks the caster's own cooldown before it spends the slot, so a client cannot
cast on the host's tab. The recon pulse and the scout drone are routed castings for that
reason: the paint they produce is granted on the host and mirrored, so a client cannot see an
enemy the host never painted. The caster's "contacts" line after a pulse counts those server
paints; a client never supplies the number. Dash and Marksman stance stay local because they change only
the caster's own movement and spread, which the host does not simulate.
A blighted round carries its flag with the shot; the pool spawns where the authoritative
raycast landed, never where the client says it did. There is **no lag compensation,
rewind or movement prediction reconciliation** — this is a LAN-first implementation, which is
stated plainly rather than implied.

## What actually syncs

- **Match state** (phase, clock, scores, roster) — server → clients, on change and every 0.5 s.
- **Pawn spawns** — a payload per round with slot, team, peer id, name, loadout, position, yaw.
- **Pawn transforms** — each controlling peer sends position/yaw/pitch at 20 Hz; the server
  relays to the other peers; remote pawns interpolate at `delta * 14`.
- **Damage** — server → all, carrying the damage the body actually took, so the victim's own
  health bar updates before the kill arrives and agrees with the server's hp.
- **Temporary armour** — server → all, so Adrenaline and a pod's top-up absorb the same hit on
  every peer.
- **Kills and reveals** — server → all. A client cannot paint anything on its own: `Game.reveal_enemy` does nothing off the authority.
- **Ammo** — nothing is sent: the magazine is the shooter's own prediction. The server's fire
  budget is the copy that matters, and a pod fills it on both sides.

## Joining, leaving, backfill

- Joining during `LOADOUT` claims a bot slot immediately.
- Joining mid-round reserves the slot and spectates; the pawn appears next round.
- Disconnecting mid-round hands that exact pawn to a bot instantly, keeping position and
  health. No pawn is despawned and no round is rewound.
- Empty slots are always filled by bots, offline and online.

## Running a match

Host: menu → **HOST MATCH (LAN)**. The console prints `Hosting on port 7787`-style status in
the menu.

Client: menu → enter the host's LAN address → **JOIN**.

Windows Firewall will ask to allow the host process on first listen; allow it on private
networks. Both peers must run the same project build (same scripts, same `@rpc` set).

## Testing it

```bash
bash tests/net_smoke.sh
```

Runs a headless server and a headless client in separate processes. Stage one asserts the
handshake: the server sees a remote human slot and the client receives the full 8-slot roster.
Stage two starts a round and asserts the client receives eight spawned pawns and controls a
live pawn of its own (phase `LIVE`, HP 100, correct team), then lets the round run so any
per-frame sync error lands in the log. It also has the client send a forged deflection
request and asserts that no pawn's health changes on the host. The combat stage then has the
real client throw its knife at an enemy and cast Adrenaline: the host asserts that the
damage is the knife's own, that it spent the slot and marked the body, and that it granted
the armour; both peers assert the same knife damage and the same mirrored armour pool. The
client then fires three trigger pulls at an enemy and both peers assert the same damage, and
it asks for a reveal of its own and asserts the enemy stays unpainted. Any engine error in
either log fails the run.

## Cross-device play

Play from another device requires a **build** on that device:

1. Install export templates once (Editor → Manage Export Templates, ~1 GB).
2. Add an export preset for Windows/Linux and export.
3. Copy the build to the other machine, run it, join the host by IP.

A Web export would remove the install step — any laptop with a browser could join — but
Forward+ cannot export to web: it needs a **Compatibility** renderer preset, COOP/COEP headers
on the static host, and a plain static file host (Freebuff Sites cannot serve a Godot binary).

## Compatible with

Godot 4.7.2 (the project's `config/features` pin). ENet high-level multiplayer has been
stable across 4.x, but `@rpc` checksums are per-script, so always ship both peers from the same
commit.
