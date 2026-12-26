#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-$(command -v godot || echo /home/antigravity/.local/bin/godot)}"
RES="${PLAYTEST_RES:-1280x720x24}"

mkdir -p "$PROJECT_DIR/tests/screenshots"

echo "[playtest.sh] Running STAR METAL V8 autonomous playtester..."
echo "[playtest.sh] Project: $PROJECT_DIR | Godot: $GODOT_BIN | Screen: $RES"

if command -v xvfb-run >/dev/null 2>&1; then
  xvfb-run -a -s "-screen 0 ${RES}" \
    "$GODOT_BIN" --rendering-driver opengl3 --audio-driver Dummy \
    --path "$PROJECT_DIR" res://tests/agent_playtester.tscn
else
  "$GODOT_BIN" --rendering-driver opengl3 --audio-driver Dummy \
    --path "$PROJECT_DIR" res://tests/agent_playtester.tscn
fi
