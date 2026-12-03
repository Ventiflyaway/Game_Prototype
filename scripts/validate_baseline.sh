#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
PY=$LINGBOT_DATA_ROOT/.venv/bin/python
export LINGBOT_VAE_STREAM=1 LINGBOT_DECODE_FIRST=1
cd "$LINGBOT_UPSTREAM"
"$PY" "$PROJECT_ROOT/scripts/offline_check.py" --frame_num 49 --t5_cpu \
  --image examples/03/image.jpg --action_path examples/03 --prompt "$(cat examples/03/prompt.txt)" \
  --ckpt_dir "$LINGBOT_CKPT" --assets_dir "$LINGBOT_ASSETS" \
  --save_file "$LINGBOT_DATA_ROOT/recordings/baseline.mp4" \
  2>&1 | tee "$LINGBOT_DATA_ROOT/logs/baseline.log"
"$PY" - "$LINGBOT_DATA_ROOT/recordings/baseline.mp4" <<'PY'
import imageio.v2 as iio, sys
r=iio.get_reader(sys.argv[1]); n=r.count_frames()
assert n>1 and r.get_data(0).shape[-1]==3
assert r.get_data(n-1).shape==r.get_data(0).shape
print({'decoded_frames':n,'metadata':r.get_meta_data()}); r.close()
PY
"$PY" "$PROJECT_ROOT/scripts/offline_check.py" --frame_num 157 --t5_cpu --bench_e2e \
  --image examples/03/image.jpg --action_path examples/03 --prompt "$(cat examples/03/prompt.txt)" \
  --ckpt_dir "$LINGBOT_CKPT" --assets_dir "$LINGBOT_ASSETS" \
  --save_file "$LINGBOT_DATA_ROOT/recordings/benchmark.mp4" \
  2>&1 | tee "$LINGBOT_DATA_ROOT/logs/benchmark.log"
SDL_VIDEODRIVER=dummy "$PY" "$PROJECT_ROOT/scripts/headless_check.py" lake \
  --headless-seconds 20 --ckpt_dir "$LINGBOT_CKPT" --assets_dir "$LINGBOT_ASSETS" \
  --timing_tsv "$LINGBOT_DATA_ROOT/logs/headless.tsv" \
  2>&1 | tee "$LINGBOT_DATA_ROOT/logs/headless.log"
