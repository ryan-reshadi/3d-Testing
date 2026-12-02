#!/usr/bin/env bash
# Two-process network smoke test for Null Sector.
# Usage: bash tests/net_smoke.sh [path-to-godot]
set -uo pipefail

GODOT="${1:-/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe}"
mkdir -p tests/logs

"$GODOT" --headless --path . res://tests/net_smoke.tscn --quit-after 4200 -- --server > tests/logs/net_server.log 2>&1 &
SERVER_PID=$!
sleep 4
"$GODOT" --headless --path . res://tests/net_smoke.tscn --quit-after 4200 -- --client > tests/logs/net_client.log 2>&1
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
echo "NET_SMOKE_PASS"
