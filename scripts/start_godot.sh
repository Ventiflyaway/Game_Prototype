#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT=$(cd "$(dirname "$0")/.." && pwd)
exec "${GODOT:-godot}" --path "$PROJECT_ROOT/godot" -- \
  "--server=${SERVER_URL:-ws://127.0.0.1:8765/ws}" "--scene=${SCENE:-lake}" "$@"
