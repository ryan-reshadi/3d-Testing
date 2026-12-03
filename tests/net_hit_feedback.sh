#!/usr/bin/env bash
# Two-process proof that a client shooter gets hit feedback back from the host.
# Usage: bash tests/net_hit_feedback.sh [path-to-godot]
#
# The host resolves a client's shots, so the marker and the damage number on the client's
# HUD can only come from the host's confirmation. This script compares what the host
# resolved with what the client displayed, shot by shot.
set -uo pipefail

GODOT="${1:-${GODOT:-/c/Users/ryanr/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64_console.exe}}"
mkdir -p tests/logs

# Bounded by timeout only: a headless peer runs uncapped, so a frame cap would end a peer
# mid-test and leave the other one talking to a bot. Each peer quits itself when it is done.
# --fixed-fps paces both peers: uncapped headless frames poll ENet thousands of times a
# second and the connection proved flaky at that rate.
timeout 150 "$GODOT" --headless --fixed-fps 60 --path . res://tests/net_hit_feedback.tscn -- --server > tests/logs/net_hit_server.log 2>&1 &
SERVER_PID=$!
sleep 4
timeout 150 "$GODOT" --headless --fixed-fps 60 --path . res://tests/net_hit_feedback.tscn -- --client > tests/logs/net_hit_client.log 2>&1
CLIENT_STATUS=$?
wait $SERVER_PID
SERVER_STATUS=$?

echo "server exit=$SERVER_STATUS client exit=$CLIENT_STATUS"
echo "--- server ---"; grep -E "SERVER_|NET_HIT|ERROR" tests/logs/net_hit_server.log || true
echo "--- client ---"; grep -E "CLIENT_|NET_HIT|ERROR" tests/logs/net_hit_client.log || true

if [ "$CLIENT_STATUS" -ne 0 ] || [ "$SERVER_STATUS" -ne 0 ]; then
  echo "NET_HIT_FEEDBACK_FAIL (process exit)"
  exit 1
fi
# Ignore shutdown bookkeeping, which is not a runtime error.
# Shutdown bookkeeping from Godot's exit (leak reports, static-string teardown) is not a
# runtime error; a real script or engine error still fails the stage.
ENGINE_ERRORS=$(grep -hE "SCRIPT ERROR|^ERROR:" tests/logs/net_hit_server.log tests/logs/net_hit_client.log \
  | grep -vE "resources still in use|RID allocations|Pages in use exist at exit|Unreferenced static string|leaked at exit|ObjectDB instances|Condition .* is true" || true)
if [ -n "$ENGINE_ERRORS" ]; then
  echo "$ENGINE_ERRORS"
  echo "NET_HIT_FEEDBACK_FAIL (engine errors in log)"
  exit 1
fi

# What the host computed, and what the client displayed, for the same shot index:
# index:damage:head:killed must be identical on both sides.
HOST_VALUES=$(grep -oE "SERVER_HIT [0-9]+ dmg=[0-9]+ head=[01] killed=[01]" tests/logs/net_hit_server.log \
  | sed -E 's/SERVER_HIT ([0-9]+) dmg=([0-9]+) head=([01]) killed=([01])/\1:\2:\3:\4/' | paste -sd, -)
CLIENT_VALUES=$(grep -oE "CLIENT_HIT [0-9]+ text=[0-9]+ head=[01] killed=[01]" tests/logs/net_hit_client.log \
  | sed -E 's/CLIENT_HIT ([0-9]+) text=([0-9]+) head=([01]) killed=([01])/\1:\2:\3:\4/' | paste -sd, -)
echo "host=$HOST_VALUES"
echo "client=$CLIENT_VALUES"
if [ -z "$HOST_VALUES" ] || [ "$HOST_VALUES" != "$CLIENT_VALUES" ]; then
  echo "NET_HIT_FEEDBACK_FAIL (the client did not display what the host resolved)"
  exit 1
fi

REQUIRED=(
  "NET_HIT_SPAWN_OK server"
  "NET_HIT_SPAWN_OK client"
  "NET_HIT_SERVER_STAGED"
  "CLIENT_HIT 1"
  "CLIENT_HIT 2"
  "CLIENT_HIT 3"
  "CLIENT_MARKER 1"
  "CLIENT_MARKER 2"
  "CLIENT_MARKER 3"
  "CLIENT_MISS clean=1"
  "NET_HIT_OK"
)
MISSING=0
for marker in "${REQUIRED[@]}"; do
  if ! grep -q "$marker" tests/logs/net_hit_server.log tests/logs/net_hit_client.log; then
    echo "NET_HIT_FEEDBACK_FAIL missing: $marker"
    MISSING=1
  fi
done
if [ "$MISSING" -ne 0 ]; then
  exit 1
fi
# The kill shot must have shown the red marker and the body/head shots the other two.
grep -q "CLIENT_HIT 3 .* killed=1" tests/logs/net_hit_client.log || { echo "NET_HIT_FEEDBACK_FAIL kill not confirmed"; exit 1; }
grep -q "CLIENT_HIT 2 .* head=1 killed=0" tests/logs/net_hit_client.log || { echo "NET_HIT_FEEDBACK_FAIL headshot not confirmed"; exit 1; }
grep -q "CLIENT_HIT 1 .* head=0 killed=0" tests/logs/net_hit_client.log || { echo "NET_HIT_FEEDBACK_FAIL body hit not confirmed"; exit 1; }
echo "NET_HIT_FEEDBACK_OK"
