#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
PYTHON=${PYTHON:-python3}
uname -a
nvidia-smi
"$CUDA_HOME/bin/nvcc" --version
df -h / "$LINGBOT_DATA_ROOT"
free -h
for key in memory.max cpu.max; do
  if [[ -r /sys/fs/cgroup/$key ]]; then printf '%s: ' "$key"; cat "/sys/fs/cgroup/$key"; fi
done
"$PYTHON" - <<'PY'
import platform, torch
print('Python:', platform.python_version())
print('PyTorch:', torch.__version__, 'CUDA runtime:', torch.version.cuda)
print('GPU:', torch.cuda.get_device_name(0), 'compute capability:', torch.cuda.get_device_capability(0))
PY
