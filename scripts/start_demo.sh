#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$PROJECT_ROOT"
export HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 PYGAME_HIDE_SUPPORT_PROMPT=1
exec "$LINGBOT_DATA_ROOT/.venv/bin/python" -m uvicorn webdemo.server:app \
  --host 127.0.0.1 --port "${PORT:-8765}" --workers 1 \
  --ws-max-size 65536 --ws-max-queue 16
