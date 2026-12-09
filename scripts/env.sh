#!/usr/bin/env bash
# Source this file from bash. Override paths before sourcing when migrating.
PROJECT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export LINGBOT_DATA_ROOT=${LINGBOT_DATA_ROOT:-$PROJECT_ROOT/.data}
export LINGBOT_UPSTREAM=${LINGBOT_UPSTREAM:-$PROJECT_ROOT/upstream}
export LINGBOT_CKPT=${LINGBOT_CKPT:-$LINGBOT_DATA_ROOT/models/lingbot-world-v2-1.3b-causal-fast}
export LINGBOT_ASSETS=${LINGBOT_ASSETS:-$LINGBOT_DATA_ROOT/models/lingbot-world-v2-14b-causal-fast}
export HF_HOME=$LINGBOT_DATA_ROOT/cache/huggingface
export PIP_CACHE_DIR=$LINGBOT_DATA_ROOT/cache/pip
export TORCHINDUCTOR_CACHE_DIR=$LINGBOT_DATA_ROOT/cache/inductor
export TRITON_CACHE_DIR=$LINGBOT_DATA_ROOT/cache/triton
export CUDA_HOME=${CUDA_HOME:-/usr/local/cuda}
export PATH=$CUDA_HOME/bin:$PATH
export HF_HUB_ENABLE_HF_TRANSFER=0
export HF_HUB_DISABLE_XET=1
export OMP_NUM_THREADS=${OMP_NUM_THREADS:-8}
export MKL_NUM_THREADS=${MKL_NUM_THREADS:-8}
export MAX_JOBS=${MAX_JOBS:-4}
export EXT_PARALLEL=${EXT_PARALLEL:-1}
if [[ -z ${TORCH_CUDA_ARCH_LIST:-} ]]; then
  # Respect an explicit override; otherwise target the actual visible GPU.
  TORCH_CUDA_ARCH_LIST=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader | head -n 1 | tr -d ' ')
  export TORCH_CUDA_ARCH_LIST
fi
export PYTHONPATH=$PROJECT_ROOT:$LINGBOT_UPSTREAM${PYTHONPATH:+:$PYTHONPATH}
mkdir -p "$LINGBOT_DATA_ROOT"/{cache,logs,recordings}
