#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/env.sh"
VENV_PY=$LINGBOT_DATA_ROOT/.venv/bin/python
mkdir -p "$LINGBOT_DATA_ROOT/build"
cd "$LINGBOT_DATA_ROOT/build"
if [[ ! -d SageAttention ]]; then
  git clone https://github.com/thu-ml/SageAttention.git
  git -C SageAttention checkout d1a57a5
fi
"$VENV_PY" -m pip install ninja packaging
# The default upstream release wheel is sm_120 and MUST NOT be used on a 4090.
"$VENV_PY" -m pip install --no-build-isolation --no-deps ./SageAttention
"$VENV_PY" -c 'import torch; from sageattention import sageattn; q=torch.randn(1,64,12,128,device="cuda",dtype=torch.bfloat16); y=sageattn(q,q,q,tensor_layout="NHD"); torch.cuda.synchronize(); assert torch.isfinite(y).all(); print("sm_89 SageAttention smoke passed")'
# FlashAttention is optional: upstream cross-attention has a PyTorch SDPA fallback.
# If benchmarking warrants it, compile flash-attn==2.8.3.post1 with
# FLASH_ATTENTION_FORCE_BUILD=TRUE and the same TORCH_CUDA_ARCH_LIST=8.9.
