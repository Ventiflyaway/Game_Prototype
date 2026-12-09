#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
VENV_PY=$LINGBOT_DATA_ROOT/.venv/bin/python
mkdir -p "$LINGBOT_DATA_ROOT/build"
cd "$LINGBOT_DATA_ROOT/build"
if [[ $TORCH_CUDA_ARCH_LIST == 12.0 ]]; then
  # The pinned upstream release provides cp312/torch2.8/cu128 sm_120 kernels.
  # RTX PRO 6000 Blackwell and RTX 5090 share compute capability 12.0.
  "$VENV_PY" -c 'import torch,sys; assert sys.version_info[:2]==(3,12); assert torch.__version__.startswith("2.8.0") and torch.version.cuda=="12.8"'
  selected=(--include-file sageattention-2.2.0-cp312-cp312-linux_x86_64.whl)
  if [[ ${INSTALL_FLASH_ATTN:-0} == 1 ]]; then
    selected+=(--include-file flash_attn-2.8.3.post1-cp312-cp312-linux_x86_64.whl)
  fi
  "$VENV_PY" "$PROJECT_ROOT/scripts/download_ranges.py" \
    --manifest "$PROJECT_ROOT/validation/attention-wheels.json" \
    --output-root "$LINGBOT_DATA_ROOT/build" --workers 16 "${selected[@]}"
  "$VENV_PY" -m pip install --no-deps attention-wheels/sageattention-2.2.0-cp312-cp312-linux_x86_64.whl
  if [[ ${INSTALL_FLASH_ATTN:-0} == 1 ]]; then
    "$VENV_PY" -m pip install --no-deps attention-wheels/flash_attn-2.8.3.post1-cp312-cp312-linux_x86_64.whl
  fi
else
  if [[ ! -d SageAttention ]]; then
    git clone https://github.com/thu-ml/SageAttention.git
    git -C SageAttention checkout d1a57a5
  fi
  "$VENV_PY" -m pip install ninja packaging
  # The default upstream release wheel is sm_120 and MUST NOT be used on a 4090.
  "$VENV_PY" -m pip install --no-build-isolation --no-deps ./SageAttention
fi
"$VENV_PY" -c 'import torch; from sageattention import sageattn; q=torch.randn(1,64,12,128,device="cuda",dtype=torch.bfloat16); y=sageattn(q,q,q,tensor_layout="NHD"); torch.cuda.synchronize(); assert torch.isfinite(y).all(); print("SageAttention smoke passed on",torch.cuda.get_device_name(),torch.cuda.get_device_capability())'
# FlashAttention is optional: upstream cross-attention has a PyTorch SDPA fallback.
# If benchmarking warrants it, compile flash-attn==2.8.3.post1 with
# FLASH_ATTENTION_FORCE_BUILD=TRUE and the same TORCH_CUDA_ARCH_LIST=8.9.
