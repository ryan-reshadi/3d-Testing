extends Node
## Global signal bus. Gameplay code emits here; UI and audio subscribe.
## Kept deliberately dumb: no state, no logic, so it is safe in every build.

signal match_started(mode_id: String)
signal match_ended(winning_team: int)
signal phase_changed(phase: int, seconds_left: float)
signal round_started(round_index: int)
signal round_ended(round_index: int, winning_team: int, reason: String)
signal scores_changed(team_a: int, team_b: int)
signal roster_changed()

signal pawn_spawned(pawn: Node)
signal pawn_despawned(pawn: Node)
signal pawn_died(victim: Node, killer: Node)
signal pawn_damaged(victim: Node, amount: float, headshot: bool)

signal shot_traced(from: Vector3, to: Vector3, color: Color)
signal local_hit_confirmed(headshot: bool, killed: bool)
## Where the local player's pawn was just hit from, as a world-space unit direction, and
## whether it was a headshot. The HUD points a red marker at it.
signal damage_direction(direction: Vector3, headshot: bool)
signal kill_feed(killer_name: String, victim_name: String, weapon: String, headshot: bool)
signal ability_used(pawn: Node, gadget_name: String)
signal ultimate_used(pawn: Node, ultimate_name: String)
signal ultimate_ready(pawn: Node)
signal weapon_swapped(pawn: Node, index: int)
signal reveal_changed()
## A squad callout: where it points, who placed it, and the enemy it names (-1 for a spot).
## Emitted by Pings on every peer, so the HUD can announce a teammate's call.
signal ping_placed(team: int, pos: Vector3, placer_slot: int, placer_name: String, enemy_slot: int)

signal mouse_capture_requested()
signal mouse_release_requested()
signal loadout_requested()
signal hud_toast(text: String)
signal debug_toggled()
## A peer told us the match runs on a different arena. The main scene rebuilds the world
## from this; only emitted while the match is still in LOADOUT.
signal map_requested(map_id: String)
