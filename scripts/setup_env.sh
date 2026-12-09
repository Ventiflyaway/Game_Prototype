#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$PROJECT_ROOT"
[[ -f "$LINGBOT_UPSTREAM/pyproject.toml" ]] || { echo 'Run git submodule update --init first'; exit 1; }
PYTHON=${PYTHON:-python3}
"$PYTHON" -c 'import sys; assert sys.version_info[:2] == (3,12), "Use Python 3.12 for the pinned stack"'
"$CUDA_HOME/bin/nvcc" --version
df -h "$LINGBOT_DATA_ROOT"
"$PYTHON" -m venv --system-site-packages "$LINGBOT_DATA_ROOT/.venv"
VENV_PY=$LINGBOT_DATA_ROOT/.venv/bin/python
if ! "$VENV_PY" -c 'import torch, torchvision; assert torch.__version__.startswith("2.8.0") and torch.version.cuda == "12.8"; assert torchvision.__version__.startswith("0.23.0")'; then
  "$VENV_PY" -m pip install torch==2.8.0 torchvision==0.23.0 --index-url https://download.pytorch.org/whl/cu128
fi
"$VENV_PY" -c 'import torch; assert torch.cuda.get_device_capability() in ((8,9),(12,0)), "Validated targets: Ada sm_89 / Blackwell sm_120"; print(torch.__version__, torch.version.cuda, torch.cuda.get_device_name(0))'
"$VENV_PY" -m pip install -r "$LINGBOT_UPSTREAM/requirements.txt" -r "$PROJECT_ROOT/requirements.txt"
"$VENV_PY" -m pip install --no-deps --no-build-isolation -e "$LINGBOT_UPSTREAM"
"$VENV_PY" -m pip freeze > "$LINGBOT_DATA_ROOT/logs/environment.freeze.txt"
echo "Environment ready. Install attention kernels for $TORCH_CUDA_ARCH_LIST, then download models."
