#!/usr/bin/env bash
# Two-process network smoke test for Null Sector.
# Usage: bash tests/net_smoke.sh [path-to-godot]
set -uo pipefail

GODOT="${1:-/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe}"
mkdir -p tests/logs

# The pickup stages wait out a real 25 s respawn, so the frame cap is generous;
# each process quits itself when its assertions finish.
"$GODOT" --headless --path . res://tests/net_smoke.tscn --quit-after 60000 -- --server > tests/logs/net_server.log 2>&1 &
SERVER_PID=$!
sleep 4
"$GODOT" --headless --path . res://tests/net_smoke.tscn --quit-after 60000 -- --client > tests/logs/net_client.log 2>&1
CLIENT_STATUS=$?
wait $SERVER_PID
SERVER_STATUS=$?

echo "server exit=$SERVER_STATUS client exit=$CLIENT_STATUS"
echo "--- server ---"; grep -E "SERVER_|NET_|ERROR" tests/logs/net_server.log || true
echo "--- client ---"; grep -E "CLIENT_|NET_|ERROR" tests/logs/net_client.log || true

if [ "$CLIENT_STATUS" -ne 0 ] || [ "$SERVER_STATUS" -ne 0 ]; then
  echo "NET_SMOKE_FAIL"
  exit 1
fi
# Ignore shutdown bookkeeping ("resources still in use at exit"), which is not a runtime error.
ENGINE_ERRORS=$(grep -hE "SCRIPT ERROR|^ERROR:" tests/logs/net_server.log tests/logs/net_client.log | grep -vE "resources still in use" || true)
if [ -n "$ENGINE_ERRORS" ]; then
  echo "$ENGINE_ERRORS"
  echo "NET_SMOKE_FAIL (engine errors in log)"
  exit 1
fi

# Every observable consequence of the pickup round trip must be present, not
# just a successful process exit.
REQUIRED=(
  "PACK_NODE_OK role=server"
  "CLIENT_WEAPON_REQUEST"
  "SERVER_WEAPON_SWAPPED"
  "CLIENT_WEAPON_APPLIED"
  "SERVER_WEAPON_REJECTED"
  "CLIENT_FORGED_DEFLECT_SENT"
  "SERVER_FORGED_DEFLECT_REFUSED"
  "CLIENT_COMBAT_KIT"
  "CLIENT_KNIFE_HIT"
  "CLIENT_KNIFE_PAINTED"
  "SERVER_KNIFE_HIT"
  "CLIENT_ADRENALINE_MIRRORED"
  "SERVER_ADRENALINE_GRANTED"
  "CLIENT_SHOTS_LANDED"
  "SERVER_SHOTS_LANDED"
  "CLIENT_REVEAL_REFUSED"
  "CLIENT_COMBAT_CHECKS_OK"
  "SERVER_COMBAT_CHECKS_OK"
  "PACK_NODE_OK role=client"
  "CLIENT_PICKUP_HEAL"
  "SERVER_PICKUP_CONSUMED"
  "CLIENT_PICKUP_NO_DOUBLE"
  "SERVER_PICKUP_NO_DOUBLE"
  "CLIENT_PICKUP_AVAILABLE"
  "SERVER_PICKUP_RESPAWNED"
  "CLIENT_PICKUP_REJECTED"
  "SERVER_PICKUP_REJECTED"
  "SERVER_PING_CLIENT_CALLOUT"
  "SERVER_PING_PLACED"
  "SERVER_PING_CHECKS_OK"
  "CLIENT_PING_OWN_CALLOUT"
  "CLIENT_PING_MATE_VISIBLE"
  "CLIENT_PING_ENEMY_HIDDEN"
  "CLIENT_PING_HUD"
  "CLIENT_PING_CHECKS_OK"
  "SERVER_REPORT_ENDED"
  "CLIENT_REPORT_STATS"
  "CLIENT_REPORT_CHECKS_OK"
)
MISSING=0
for marker in "${REQUIRED[@]}"; do
  if ! grep -q "$marker" tests/logs/net_server.log tests/logs/net_client.log; then
    echo "NET_SMOKE_FAIL missing: $marker"
    MISSING=1
  fi
done
if [ "$MISSING" -ne 0 ]; then
  exit 1
fi
echo "NET_SMOKE_WEAPONS_OK"
echo "NET_SMOKE_ABILITIES_OK"
echo "NET_SMOKE_COMBAT_OK"
echo "NET_SMOKE_PICKUPS_OK"
echo "NET_SMOKE_PINGS_OK"
echo "NET_SMOKE_REPORT_OK"
echo "NET_SMOKE_PASS"
