#!/usr/bin/env bash
# Full verification for Null Sector, in one pass:
#   import, headless boot, logic/round suite, human-input drive (headless + windowed),
#   two-process network smoke, weapon capture, UI layout/crop checks, and an
#   offscreen render capture.
# Usage: bash tests/run_all.sh [path-to-godot]
set -uo pipefail

GODOT="${1:-/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe}"
cd "$(dirname "$0")/.." || exit 1
mkdir -p tests/logs
FAIL=0

step() { printf '\n=== %s ===\n' "$1"; }

step "import"
"$GODOT" --headless --path . --import > tests/logs/all_import.log 2>&1
IMPORT=$?
# Keep the engine's own status: `echo $?` after an `if` reports the `if`, not the import.
[ $IMPORT -ne 0 ] && FAIL=1
IMP_ERR=$(grep -E "SCRIPT ERROR|Parse Error|^ERROR:" tests/logs/all_import.log | grep -vE "resources still in use" || true)
if [ -n "$IMP_ERR" ]; then echo "$IMP_ERR"; FAIL=1; fi
echo "import exit=$IMPORT"

step "boot"
"$GODOT" --headless --path . --quit-after 300 > tests/logs/all_boot.log 2>&1
BOOT=$?
[ $BOOT -ne 0 ] && FAIL=1
BOOT_ERR=$(grep -E "SCRIPT ERROR|Parse Error|^ERROR:" tests/logs/all_boot.log | grep -vE "resources still in use" || true)
if [ -n "$BOOT_ERR" ]; then echo "$BOOT_ERR"; FAIL=1; fi
echo "boot exit=$BOOT clean=$([ -z "$BOOT_ERR" ] && echo yes || echo no)"

step "suite"
# --fixed-fps 60: the bot round is a chaotic simulation, and with variable frame deltas
# the same seed produced rounds anywhere from 0 to 800 damage. A fixed 60 Hz step makes
# it reproducible (match_run already runs this way).
"$GODOT" --headless --path . --fixed-fps 60 res://tests/tests.tscn > tests/logs/all_tests.log 2>&1
SUITE=$?
grep -E "round resolved|checks,|TESTS_OK|FAILED:" tests/logs/all_tests.log | tail -5
[ $SUITE -ne 0 ] && FAIL=1
echo "suite exit=$SUITE"

step "match run (bot match to four wins, fixed 60 fps)"
"$GODOT" --headless --path . --fixed-fps 60 res://tests/match_run.tscn > tests/logs/all_match.log 2>&1
MATCHRUN=$?
grep -E "result:|checks,|MATCH_RUN|FAILED:" tests/logs/all_match.log | tail -4
[ $MATCHRUN -ne 0 ] && FAIL=1
echo "match exit=$MATCHRUN"

step "net hit feedback (client shooter gets the host's marker + number)"
bash tests/net_hit_feedback.sh > tests/logs/all_net_hit_feedback.log 2>&1
NET_HIT=$?
grep -E "SERVER_HIT|CLIENT_HIT|CLIENT_MARKER|CLIENT_MISS|NET_HIT" tests/logs/all_net_hit_feedback.log | tail -14
[ $NET_HIT -ne 0 ] && FAIL=1
echo "net hit feedback exit=$NET_HIT"

step "input drive (headless)"
"$GODOT" --headless --path . res://tests/input_drive.tscn > tests/logs/all_input.log 2>&1
INPUT=$?
grep -E "checks,|INPUT_DRIVE|FAIL" tests/logs/all_input.log | tail -6
[ $INPUT -ne 0 ] && FAIL=1
echo "input exit=$INPUT"

step "input drive (windowed, stretch 0.6)"
"$GODOT" --path . res://tests/input_drive.tscn --resolution 960x540 --position -4000,-4000 \
  --audio-driver Dummy -- --no-capture > tests/logs/all_input_win.log 2>&1
INPUTW=$?
grep -E "sensitivity|checks,|INPUT_DRIVE" tests/logs/all_input_win.log | tail -4
[ $INPUTW -ne 0 ] && FAIL=1
echo "windowed input exit=$INPUTW"

step "net smoke"
bash tests/net_smoke.sh > tests/logs/all_net.log 2>&1
NET=$?
grep -E "SERVER_LIVE|CLIENT_LIVE|NET_SMOKE" tests/logs/all_net.log | tail -4
[ $NET -ne 0 ] && FAIL=1
echo "net exit=$NET"

step "weapon capture (live viewmodel, hip + ADS)"
"$GODOT" --path . res://tests/weapon_live_capture.tscn --resolution 1280x720 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_weapons.log 2>&1
WEAPONS=$?
grep -E "WEAPON_SHOT .*png|checks,|WEAPON_CAPTURE|FAILED:" tests/logs/all_weapons.log | tail -4
[ $WEAPONS -ne 0 ] && FAIL=1
echo "weapon capture exit=$WEAPONS"

step "hit feedback (marker + damage number for body, head, kill)"
"$GODOT" --path . res://tests/hit_feedback_capture.tscn --resolution 1280x720 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_hit_feedback.log 2>&1
HIT_FEEDBACK=$?
grep -E "HIT |NUMBER |MARKER_PIXEL|HIT_FEEDBACK|HIT_PROBLEM" tests/logs/all_hit_feedback.log | tail -12
[ $HIT_FEEDBACK -ne 0 ] && FAIL=1
echo "hit feedback exit=$HIT_FEEDBACK"

step "ui layout (every screen's text fits its box)"
"$GODOT" --path . res://tests/ui_layout.tscn --resolution 1600x900 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_ui.log 2>&1
UIL=$?
grep -E "UI_SHOT .*png|checks,|UI_LAYOUT|FAILED:" tests/logs/all_ui.log | tail -10
[ $UIL -ne 0 ] && FAIL=1
echo "ui layout exit=$UIL"

step "hud score pips (each team's rounds on its own side, 1280 and 1600)"
# A SubViewport capture: the window can stay small and off screen, but this needs a display,
# so it is never run with --headless.
"$GODOT" --path . res://tests/hud_scores.tscn --resolution 480x270 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_hud_scores.log 2>&1
HUD_SCORES=$?
grep -E "HUD_SCORES|HUD_SCORE_FAIL|HUD_SCORE_SHOT" tests/logs/all_hud_scores.log | tail -12
[ $HUD_SCORES -ne 0 ] && FAIL=1
echo "hud scores exit=$HUD_SCORES"

step "pause menu (escape buttons take a real click)"
"$GODOT" --path . res://tests/pause_menu.tscn --resolution 1280x720 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_pause.log 2>&1
PAUSE=$?
grep -E "checks,|PAUSE_MENU|FAILED:" tests/logs/all_pause.log | tail -4
[ $PAUSE -ne 0 ] && FAIL=1
echo "pause menu exit=$PAUSE"

step "spawn review (bay view from each spawn + walk out)"
"$GODOT" --path . res://tests/spawn_review.tscn --resolution 1280x720 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_spawn_review.log 2>&1
SPAWN_REVIEW=$?
grep -E "SPAWN_SHOT|SPAWN_REVIEW|SPAWN_PROBLEM|walk" tests/logs/all_spawn_review.log | tail -12
[ $SPAWN_REVIEW -ne 0 ] && FAIL=1
echo "spawn review exit=$SPAWN_REVIEW"

step "render capture"
"$GODOT" --path . res://tests/render_capture.tscn --resolution 1280x720 --position -4000,-4000 \
  --audio-driver Dummy > tests/logs/all_render.log 2>&1
REND=$?
grep -E "RENDER_DRIVER|SHOT .*png|RENDER_SHOTS|SHADER ERROR|SHOT_FAIL" tests/logs/all_render.log | tail -8
[ $REND -ne 0 ] && FAIL=1
REND_ERR=$(grep -E "SHADER ERROR|Shader compilation|SCRIPT ERROR" tests/logs/all_render.log || true)
if [ -n "$REND_ERR" ]; then echo "$REND_ERR"; FAIL=1; fi
echo "render exit=$REND"

printf '\n=== RESULT ===\n'
if [ $FAIL -eq 0 ]; then
  echo "ALL_GREEN"
else
  echo "FAILURES_PRESENT"
fi
exit $FAIL
