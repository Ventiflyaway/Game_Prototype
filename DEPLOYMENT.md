# Deployment record

## Target inspected on 2026-12-03 (Asia/Shanghai)

| Item | Observed |
| --- | --- |
| OS | Ubuntu 22.04.5 LTS; Linux 5.15.0-78 |
| GPU | NVIDIA GeForce RTX 4090, sm_89, 24,564 MiB reported by nvidia-smi |
| Driver | 595.71.05; driver-supported CUDA 13.2 |
| CUDA Toolkit | 12.8.93 at `/usr/local/cuda-12.8`; initially absent from PATH |
| Python | 3.12.3 at `/root/miniconda3/bin/python` |
| PyTorch | 2.8.0+cu128; CUDA runtime 12.8 |
| torchvision / Triton | 0.23.0+cu128 / 3.4.0 |
| CPU / memory limit | 16 assigned cores; cgroup memory.max 96,636,764,160 bytes (90 GiB) |
| Data disk | 50 GiB quota, initially almost empty, `/root/autodl-tmp` |
| System disk | 30 GiB; not used for new large artifacts |

Host-wide `free -h` reports hundreds of GiB; use the container limit above for capacity planning. The driver's CUDA version is not the installed toolkit version.

## Storage and isolation

The deployment root is `/root/autodl-tmp/lingbot-demo`. It contains `upstream`, `.venv`, `models`, `cache`, `build`, logs and recordings. System PyTorch is reused through `venv --system-site-packages`. New package installations target that venv. No driver, system CUDA, global PyTorch or apt changes were made.

Required model files total **18,729,186,555 bytes** according to model metadata. Downloads are restricted to six 1.3B safetensors shards, their index, and eight shared asset files. The initial free-space check required this sum plus an 8 GiB reserve.

## Problems and resolutions

1. **No existing repository:** the supplied environment was a fresh container. Obtained upstream at the pinned commit and transferred its Git archive when remote `git clone` timed out.
2. **CUDA compiler not found:** the toolkit already exists; set `CUDA_HOME=/usr/local/cuda-12.8` and prepend its `bin` to PATH. No toolkit installation was needed.
3. **Noninteractive SSH lacks conda initialization:** use the absolute Python executable when creating the venv; activation scripts alone do not fix a missing base `python` command.
4. **Hugging Face unreachable directly:** `hf-mirror.com` metadata and range requests worked. The existing AutoDL `/etc/network_turbo` configuration also allowed a direct Hugging Face range probe. No proxy credentials were copied into project files.
5. **Slow sequential downloads:** switched to bounded range downloads with resumable progress and full SHA-256 verification. Partial files are not considered usable model weights.
6. **5090 binaries incompatible:** do not run upstream's one-shot setup. Build SageAttention 2.2.0 from upstream `d1a57a5` with `TORCH_CUDA_ARCH_LIST=8.9`, `EXT_PARALLEL=1`, `MAX_JOBS=2` on this server. FlashAttention is optional; the initial deployment uses SDPA cross-attention.
7. **T5 placement in upstream live CLI:** the live builder does not expose `t5_cpu`; the validation wrapper sets `pipe.t5_cpu=True` before generation, preserving upstream source.

The small real-GPU FP8 rowwise `_scaled_mm` capability probe passed. This is a kernel compatibility check, not a model inference benchmark.

## Secure Hugging Face authentication, if required elsewhere

Public metadata here reports `gated=false`; no token was supplied. If another deployment requires authentication, run the venv's `hf auth login` interactively on the server after accepting the model's license on Hugging Face. Do not put the token in shell command arguments, tracked `.env` files, screenshots or AI logs. Set `HF_HOME` on the data disk before login. Use the official endpoint for authentication; use a mirror only if you trust it.

## Validation gates

| Gate | Current evidence |
| --- | --- |
| Environment and original API inspection | Complete |
| FP8 capability microcheck | Passed on the real RTX 4090 |
| Dependencies / SageAttention / model assembly | In progress |
| Original offline MP4, complete decode | Pending |
| Original headless interactive test | Pending |
| Browser live stream and camera input | Pending |

No inference FPS, latency or peak model memory is reported until measured. Upstream's RTX 5090 benchmark and estimated RTX 4090 speed are not local results.
