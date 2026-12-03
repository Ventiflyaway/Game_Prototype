#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
cd "$PROJECT_ROOT"
[[ -f "$LINGBOT_UPSTREAM/pyproject.toml" ]] || { echo 'Run git submodule update --init first'; exit 1; }
PYTHON=${PYTHON:-python3}
"$PYTHON" -c 'import torch; assert torch.__version__.startswith("2.8.0"), torch.__version__; assert torch.cuda.get_device_capability()==(8,9); print(torch.__version__, torch.version.cuda)'
"$CUDA_HOME/bin/nvcc" --version
df -h "$LINGBOT_DATA_ROOT"
"$PYTHON" -m venv --system-site-packages "$LINGBOT_DATA_ROOT/.venv"
VENV_PY=$LINGBOT_DATA_ROOT/.venv/bin/python
"$VENV_PY" -m pip install -r "$LINGBOT_UPSTREAM/requirements.txt"
"$VENV_PY" -m pip install --no-deps --no-build-isolation -e "$LINGBOT_UPSTREAM"
"$VENV_PY" -m pip install -r "$PROJECT_ROOT/requirements.txt"
"$VENV_PY" -m pip freeze > "$LINGBOT_DATA_ROOT/logs/environment.freeze.txt"
echo 'Environment ready. Build SageAttention for sm_89, then download models.'
