# LingBot-World browser demo

A minimum interactive demo for the CSC4140 Computer Graphics project. This milestone covers deployment, real model inference, live camera controls and asynchronous browser playback. Combat, NPCs, scoring, reconstruction and the final course game are outside this milestone.

## Current validation status

Deployment is in progress on the target AutoDL RTX 4090. No live-browser or performance claim is made until the original engine passes its offline and headless checks. See [DEPLOYMENT.md](DEPLOYMENT.md) for measured evidence and errors.

## Source and model

The inference engine is an unchanged submodule of [kaarelkaarelson/lingbot-world-v2-realtime](https://github.com/kaarelkaarelson/lingbot-world-v2-realtime), pinned to `89e8b7f66aa835100aac2a7c96d1397021accd22`.
The model is [Robbyant LingBot-World 2.0 1.3B causal-fast](https://huggingface.co/robbyant/lingbot-world-v2-1.3b-causal-fast). Shared T5, VAE and tokenizer assets come from the 14B repository; its Transformer weights are not needed.

```bash
git clone --recurse-submodules https://github.com/Ventiflyaway/Game_Prototype.git
cd Game_Prototype
export LINGBOT_DATA_ROOT=/path/on/data-disk/lingbot-demo
export CUDA_HOME=/usr/local/cuda-12.8
bash scripts/setup_env.sh
bash scripts/build_attention.sh
source scripts/env.sh
"$LINGBOT_DATA_ROOT/.venv/bin/python" scripts/download_models.py
bash scripts/validate_baseline.sh
```

Requires Linux or WSL2, Python 3.12, a working CUDA 12.8 toolkit and PyTorch 2.8.0/cu128 with torchvision 0.23.0. The setup checks the existing PyTorch and creates a separate environment without replacing system packages. On a fresh workstation install that matching PyTorch stack first. Allow at least 30 GiB free data-disk space before model downloads and builds.

The upstream `setup.sh` downloads sm_120 binaries for RTX 5090. Use this project's scripts for the RTX 4090. SageAttention is built for sm_89; FlashAttention is optional because upstream cross-attention falls back to PyTorch SDPA.

## Access from Windows

Keep the inference service bound to `127.0.0.1`. In VSCode Remote SSH, forward port **8765** in the Ports panel. Alternatively run this in Windows PowerShell and leave it open:

```powershell
ssh -N -L 127.0.0.1:8765:127.0.0.1:8765 -p 53673 root@connect.bjb3.seetacloud.com
```

Open [http://127.0.0.1:8765](http://127.0.0.1:8765) after the backend starts. Enter the SSH password interactively. No credentials belong in source files, scripts or Git.

## Academic attribution

This is an AI-assisted deployment and integration project, not a newly trained model. Read [AI_Usage_Log.md](AI_Usage_Log.md) and upstream documentation. Students must understand and defend the camera transformations, buffering, measurements and integration themselves.

The derived project follows **CC BY-NC-SA 4.0**; see [LICENSE.txt](LICENSE.txt). Upstream's `reference/wan` retains its Apache 2.0 notices. Model weights are downloaded separately and are not redistributed here.
