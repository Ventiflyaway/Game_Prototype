# LingBot-World browser demo

Control a real LingBot-World 2.0 environment from a browser. The model runs on an AutoDL RTX 4090. This branch adapts the Apache-2.0 Reactor Next.js/React frontend to our local FastAPI/WebSocket backend; it uses no Reactor API key or hosted inference. A static export is served on the same localhost SSH tunnel.

This milestone is the minimum interactive demo for CSC4140. It covers deployment, original-engine validation, camera controls and asynchronous playback. Game objectives, combat, NPCs, reconstruction and final course submission artifacts belong to later milestones.

## Reactor frontend branch

See [FRONTEND_COMPARISON.md](FRONTEND_COMPARISON.md) for the feature comparison
and [frontend/README.md](frontend/README.md) for source attribution and build
instructions. Build once with `powershell -File scripts/build_frontend.ps1`
(Windows), or `npm ci --legacy-peer-deps && npm run build` inside `frontend`
and copy `out/` contents to `webdemo/reactor-static/` (Linux).

Open http://127.0.0.1:8765, select Connect and click a scene card. The default
page now uses the adapted Reactor controller. `/legacy` retains the old page.
Q/E rolls in the new UI; Space jumps and C crouches. Advanced opens the prompt
inspector, rotation/mouse controls and next-Start seed. Scene pencil buttons
open the layered prompt editor. Pause/Resume keeps the current generated world.
Record clip captures the NEXT ten seconds locally (WebM/MP4 by browser).

Live prompt edits refresh actual model text cross-attention at chunk boundaries.
Previously unseen text takes CPU T5 encoding time and may stall video; it does
not load a new video model. Attention-window/KV reset options are disabled on
this backend. Finite rollouts, model quality and transport resolution are unchanged.
Automatic text-to-image initialization is not implemented.

The benchmark and original-browser evidence below describe the initial legacy
milestone. New frontend acceptance is recorded separately in DEPLOYMENT.md.

## Measured on the target GPU

| Check | Actual result |
| --- | --- |
| Original generated MP4 | 45 frames, 832×464, playable H.264/yuv420p |
| Stable original inference | **7.23 FPS**, 2,214.3 ms median frame-ready chunk interval |
| Benchmark sample | 10 chunks; last 5 used for steady-state statistics |
| Original headless interaction | 20 s after warm-up; 148 presented frames; 8 taps, zero lost |
| Original key-to-visible-frame delay | 2,548 ms median, 3 measured onsets |
| Initial short-clip cold run | 488.489 s including first compilation |
| Benchmark peak PyTorch allocation | 14.92 GiB; peak reserved allocator memory 22.89 GiB |

These are local measurements, not the upstream RTX 5090 numbers. Browser delivery and rendering are measured separately in the live HUD. Browser end-to-end validation is recorded in [DEPLOYMENT.md](DEPLOYMENT.md).

## Open the deployed demo

The server binds to **127.0.0.1:8765**. In VSCode Remote SSH, forward port **8765** in the Ports panel. Or leave this Windows PowerShell command running:

```powershell
ssh -N -L 127.0.0.1:8765:127.0.0.1:8765 -p SSH_PORT USER@SSH_HOST
```

Replace `SSH_PORT` and `USER@SSH_HOST` with your instance's SSH details. Open [http://127.0.0.1:8765](http://127.0.0.1:8765), choose a scene, optionally enter a prompt and click **Start world**. Enter the SSH password interactively. The first Start loads and warms the model and can take about two minutes even with compiled files cached; progress stays visible.

| Control | Action |
| --- | --- |
| WASD | Move |
| Arrow keys or drag the view | Rotate the camera |
| Q / E | Down / up |
| Shift | Sprint |
| Start world | Start a scene with the current prompt |
| Reset | Return to the last Start's image and prompt, reusing the loaded model |
| Stop / close the page | Stop generation; the process retains its loaded model |

Click the view before using keyboard controls. Controls take effect at the next inference chunk and then pass through playback buffering. One browser owns the GPU session at a time; close the other demo tab before connecting from a new browser.

## Start the existing AutoDL deployment

After stopping any previous server process:

```bash
cd /root/autodl-tmp/lingbot-demo
export LINGBOT_DATA_ROOT="$PWD"
bash scripts/start_demo.sh
```

Keep the terminal open, use `tmux`, or launch with `nohup bash scripts/start_demo.sh > logs/server.log 2>&1 &`. The data disk retains the venv, models and compiler caches. Stop the service with Ctrl+C in its foreground terminal, or send SIGTERM to its own PID for a background process.

## Reproduce on Linux or WSL2

Use Python 3.12, an RTX 4090/sm_89, a working NVIDIA driver and a CUDA 12.8 toolkit. Allow about 40 GiB free for a fresh environment, model weights and build caches. The model assets alone occupy 18.7 GB.

```bash
git clone --recurse-submodules https://github.com/Ventiflyaway/Game_Prototype.git
cd Game_Prototype
export LINGBOT_DATA_ROOT=/path/on/data-disk/lingbot-demo
export CUDA_HOME=/usr/local/cuda-12.8
export PYTHON=python3.12
bash scripts/inspect_env.sh
bash scripts/setup_env.sh
bash scripts/build_attention.sh
source scripts/env.sh
"$LINGBOT_DATA_ROOT/.venv/bin/python" scripts/download_models.py
bash scripts/validate_baseline.sh
bash scripts/start_demo.sh
```

The setup reuses compatible preinstalled PyTorch or installs torch 2.8.0/cu128 and torchvision 0.23.0 **inside the data-disk venv**. It does not replace the system driver, CUDA or global Python packages. [DEPLOYMENT.md](DEPLOYMENT.md) includes the AutoDL download workaround, actual failures, secure Hugging Face login instructions and metric definitions.

Do not run upstream's one-shot `setup.sh` on the 4090: it downloads RTX 5090/sm_120 binaries. This project builds SageAttention 2.2.0 for sm_89. Cross-attention uses upstream's supported PyTorch SDPA fallback; FlashAttention is optional and would also need a compatible build.

## Streaming and metrics

```mermaid
flowchart LR
    K[Browser keyboard / mouse] --> W[WebSocket input]
    W --> I[Upstream InputState / SE3 poses]
    I --> G[One warm LingBot pipeline]
    G --> U[Upstream bounded RGB queue]
    U --> J[CPU resize / JPEG producer]
    J --> Q[16-frame bounded transport queue]
    Q --> A[4 unacknowledged packets maximum]
    A --> B[32-frame browser queue]
    B --> C[requestAnimationFrame Canvas player]
    B -->|receipt ACK| A
```

Inference, RGB copying, JPEG encoding, network I/O and display run separately. Slow clients discard old queued frames. Session IDs discard stale frames on reset. The model loads once per server process; a reset waits for the old GPU worker to exit before replacing its hooks.

The model generates at its original approximately 832×464 output. The default network stream is **512×286 JPEG, quality 60** to fit this SSH connection. For a faster link set `STREAM_WIDTH=832 JPEG_QUALITY=80` before starting the server. This changes CPU transport encoding; the model's resolution and architecture stay the same.

- **Playback FPS:** unique decoded frames actually drawn, measured in the browser over one-second windows.
- **Generation FPS / ms per chunk:** native chunk-start intervals, measured by the live engine. A normal chunk contains 16 frames.
- **Buffer:** decoded frames waiting in the browser, capped at 32. The status line also shows server queue and network credits.
- **GPU allocated / peak / reserved:** real PyTorch counters in GiB. Reserved memory includes reusable allocator caches.

The viewer draws the last available frame during a gap, while keyboard and UI events continue. Upstream's bounded rollout requests 361 frames (349 after chunk rounding), then automatically returns to the anchor image with the next seed. The rollout number appears in the view.

## Tests and source

```bash
source scripts/env.sh
"$LINGBOT_DATA_ROOT/.venv/bin/python" -m pytest -q tests
```

CPU tests cover transport bounds, acknowledgements, reset, exclusive ownership, disconnect cleanup, input validation and download integrity. Actual inference evidence is stored under [validation/](validation/); the full environment freeze is a record of the inspected base image, not an installation requirements file. Model weights, caches and generated recordings are excluded from Git.

The unchanged engine is the [kaarelkaarelson/lingbot-world-v2-realtime](https://github.com/kaarelkaarelson/lingbot-world-v2-realtime) submodule at `89e8b7f66aa835100aac2a7c96d1397021accd22`, derived from [Robbyant LingBot-World 2.0](https://github.com/Robbyant/lingbot-world-v2). The [1.3B checkpoint](https://huggingface.co/robbyant/lingbot-world-v2-1.3b-causal-fast) and shared 14B assets are downloaded separately; no 14B Transformer weights are needed.

## Academic attribution

Read [AI_Usage_Log.md](AI_Usage_Log.md). Students should review and reproduce the integration and be able to explain the camera transformations, buffering and measurements themselves. The derived project follows **CC BY-NC-SA 4.0**; see [LICENSE.txt](LICENSE.txt). Upstream's `reference/wan` retains its Apache 2.0 notices. No trained weights are redistributed.
