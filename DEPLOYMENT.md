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

Required model files total **18,729,186,555 bytes** according to model metadata. Downloads are restricted to six 1.3B safetensors shards, their index, and seven shared asset files. The initial free-space check required this sum plus an 8 GiB reserve. All LFS files passed their published SHA-256 checks.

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
| Dependencies / SageAttention / model assembly | Complete; real sm_89 SageAttention smoke passed |
| Original offline MP4, complete decode | Passed: 45 RGB frames, 832x464, H.264/yuv420p, nominal 16 FPS, 2.81 s |
| Original headless interactive test | Passed: 20 s, 148 presented frames, 8 taps, zero lost |
| Browser live stream and camera input | Passed: actual RGB/JPEG output, W and Right applied, Reset and custom prompt; model loads stayed at 1 |

The initial short clip took **488.489 s**, including cold compilation. Peak PyTorch allocation was **15,320,710,656 bytes** (14.27 GiB); peak reservation was **24,532,484,096 bytes** (22.85 GiB). Reservation includes allocator caches and is not the live tensor footprint. GPU context/driver memory is outside these PyTorch counters. The actual output has 45 frames because upstream rounds the requested 49 frames down to complete four-latent chunks.

The video was decoded and a generated frame was visually inspected. The 10-chunk benchmark measured **7.23 FPS** over the last 5 chunks, frame-ready interval p50 **2214.3 ms**, p95 **2218.2 ms**, p99 **2218.8 ms**. Its first frame took **93,565 ms** in a fresh process with the previously populated compiler cache; CPU graph capture and startup still contribute. Benchmark peak allocated/reserved bytes were **16,014,902,784 / 24,574,427,136**.

The original headless player warmed for **111.1 s**, then presented **148 frames in 20.0 s** with **8 taps and zero lost**. Key-to-pixel onset p50 was **2454 ms**, visible p50 **2548 ms**, each over 3 matched onsets. Native presentation reported 152 nominal-16-FPS underruns because generation was about 7.3 FPS; the browser player instead follows measured generation cadence. Headless peak allocated/reserved bytes were **15,716,821,504 / 24,473,763,840**. These are short-run samples, not a long-duration latency distribution.

Upstream's RTX 5090 benchmark and estimated RTX 4090 speed are not local results.

## Reproducing the AutoDL download route

The committed manifest pins the exact model revisions and SHA-256 values. On this server the existing network accelerator made the official endpoint available for small Git-stored JSON files, while the mirror served the large LFS ranges:

```bash
source scripts/env.sh
source /etc/network_turbo  # AutoDL only; never copy its credentials into project files
"$LINGBOT_DATA_ROOT/.venv/bin/python" scripts/download_ranges.py \
  --workers 32 --large-endpoint https://hf-mirror.com \
  --small-endpoint https://huggingface.co
```

The initial deployment used the same range/resume/SHA-256 strategy through task-local bootstrap helpers. The portable project helper additionally separates the small-file endpoint and avoids promoting incomplete files. Its local tests verify correct assembly and rejection of a mismatched checksum. On normal Linux/WSL2 networks use the official endpoint defaults or `download_models.py` instead.

## Integration decisions and observed fixes

- `webdemo/engine.py` reuses `build_pipe`, `LiveSource` and `InputState(mode='hold')`. CPU T5 is selected before the lazily constructed text encoder runs. The original upstream submodule is unchanged.
- A single model-owner thread serializes Start/Reset/Stop and waits for the previous source's GPU and host threads to exit before replacing pipeline hooks. A separate CPU producer resizes and JPEG-encodes actual RGB frames. FastAPI's event loop handles only network/control work.
- Four independently bounded stages control memory and latency: upstream's native RGB queue, a 16-frame encoded queue, at most 4 unacknowledged network frames, and 32 decoded browser frames. The JPEG producer discards the oldest unsent frame when full. Packet session IDs reject frames from previous resets.
- Initial full-size JPEG streaming accumulated transport delay and eventually disconnected. Added explicit browser receipt ACKs so WebSocket/TCP buffering cannot grow without a frame-count limit. The default transport is 512x286, JPEG quality 60; inference remains 832x464. A representative generated frame encoded to 62,481 bytes at full-size quality 80 and 16,685 bytes at the selected transport size/quality. Actual sizes vary with content.
- The display uses `requestAnimationFrame`, asynchronous `createImageBitmap`, an independent frame queue and a cadence accumulator. Advancing a due timestamp by the frame period avoids losing FPS through repeated rounding to the next browser refresh. Holding the previous image during a gap keeps input and UI independent of inference.
- A WebSocket disconnect cancellation race appeared in the server's test environment. Cleanup now releases session ownership synchronously before awaiting cancelled tasks, and handles cancellation during socket closure. A rejected second browser receives close code 4409.
- Tests verify that a fifth packet waits for a receipt, a valid ACK releases credit, and Reset clears old credits without deadlock. The complete project CPU suite passed **14 tests** on the server. The separate upstream camera/pacer/benchmark suite passed **29 tests**.
- While actual GPU warm-up ran, 5 HTTP health requests through the Windows SSH tunnel took **108.3–165.5 ms**, median **131.6 ms** (`validation/network-warmup-check.json`). A final 5-request check during live streaming measured **105.3–177.2 ms**, median **121.6 ms**. Both second-client probes received 4409. See `validation/network-check.json`.

## Camera conditioning and timing

Browser key codes are sent as held state at 20 Hz and on key edges. Mouse deltas are accumulated independently. Blur, visibility loss and a 1.5 s server input lease release held controls. The native hold mode carries short taps into a subsequent latent slot.

For each nominal 0.25 s latent slot (4 RGB frames at the model's 16 FPS), the native planner constructs a relative rigid transform:

```text
Delta = [ Rz(roll) Ry(yaw) Rx(-pitch)    bounded(strafe, -vertical, forward) ]
        [             0 0 0                            1                   ]
C_next = C_previous @ Delta
relative_pose = inverse(C_previous) @ C_next
```

Each rotation is orthogonal with determinant +1; their product remains in SO(3), and the homogeneous transform is in SE(3). OpenCV coordinates use +z forward and -y for upward movement. The first latent of a rollout is the identity anchor. Four such poses condition a normal 16-frame chunk. A full rotation axis gives 45 degrees per nominal model second, or 11.25 degrees per latent slot; wall-clock display speed follows measured generation cadence. Translation values are model-conditioning units, not measured meters.

`make_pose_provider` supplies these native relative poses with fixed walk/run scaling. The engine loads each example's intrinsics and calls `get_Ks_transformed` to adapt them from the original image to actual output dimensions before constructing its camera/Plucker conditioning. The backend reuses these conventions instead of inventing another action encoding.

The first chunk emits 13 frames (1 anchor plus 3x4); later chunks emit 16. The browser HUD's generation number uses chunk-start intervals, while the offline benchmark uses frame-ready intervals. Playback FPS counts unique frames drawn. These measurements serve different parts of the pipeline and are reported separately.

## Final browser acceptance

The visible Windows in-app browser opened the forwarded localhost page and displayed actual generated video. The final default scene ran from the admitted stream through **chunk 147 / rollout 6**, across several native automatic rollouts, exceeding two minutes of live playback. Both client and transport drop counters stayed **0**. This run used the 512x286 transport setting and the 832x464 model output.

- Held W in the real browser: displayed native model-consumed acknowledgement **Applied: W**, chunk 119/frame 10.
- Held Right: acknowledgement **Applied: Right**, chunk 147/frame 4. These acknowledgements are matched to the chunk whose generated pixels are displayed, not merely keydown events.
- Clicked Reset: old decoded frames cleared; the new session produced frames again (observed session 3/chunk 13), while **model_loads remained 1**.
- Entered a new custom prompt and clicked Start: a new session produced live output, again with **model_loads 1**. The T5 prompt-cache file for that exact new prompt was created (297,144 bytes). Its first admitted stream frame was queued **37.399 s after the model owner's session start**, including CPU text encoding and warm-up.
- The final custom-prompt UI snapshot showed **8.0 playback FPS**, **7.2 generation FPS**, buffer **7/32**, live GPU allocation **10.3 GiB**, peak **14.6 GiB**, reservation **17.6 GiB**, server queue **0**, and **0 drops**. These rounded one-second/single-frame readings are snapshots, not a long-run throughput average.
- The server continues to bind to localhost. Browser ownership rejection, disconnect cleanup and reconnection were exercised. No public inference port was opened.

Machine-readable browser evidence is in `validation/browser-results.json`; a precise backend snapshot is in `validation/browser-engine-health.json`. The original benchmark/headless logs remain separate from these browser readings. No prerecorded or synthetic video is served by the application.

## Reactor template frontend acceptance (2026-12-03)

The feat/reactor-frontend branch retains the reference controller/editor from
reactor-team/create-reactor-app at 2d7ad165cc45bab166ad4a172050a66a7dca8cd2,
with its Apache-2.0 notices. The cloud SDK, token route and cloud clip API are
replaced by our own same-origin WebSocket transport and browser recording.
An emitted-bundle scan confirms no Reactor API/token endpoints. HTTP and WS
are served together at the existing localhost port; /legacy remains available.

30 project CPU tests passed locally with loopback access and on the AutoDL
server. The Next.js production build and its TypeScript checks passed. The
existing real model generated the new page's displayed frames; no replay source
was introduced. Original baseline/headless evidence remains above.

Actual visible browser checks:

- Connect and Daylight lake card uploaded its starting image and started the
  single local model. Initial compilation/warm-up completed before video.
- Generated frame 948 displayed model-consumed KeyW; frame 1038 displayed actual
  camera-pose conditioning. Both use per-frame native applied-input metadata.
- Pause settled at frame 895 and remained there across a separate backend
  health check. Resume continued the same generated session.
- A 10-second browser recording was downloaded as WebM. The server's bundled
  FFmpeg decoded all 69 VP9 frames at 512x286, ending at 9.93 seconds, exit 0.
- Editing Daylight lake's Base layer persisted an EDITED marker; real text
  cross-attention conditioning refreshed on the generation owner. At least six
  live prompt cache updates were observed without reloading the video model.
- Typical individual HUD snapshots showed 7.3 model FPS, 7-8 playback FPS and
  10.1 GiB allocated. These are snapshots, not a throughput benchmark. The
  cumulative drop counter reached 39 during the interactive/background test;
  the bounded queues continue dropping stale frames when delivery falls behind.

A novel dynamic prompt produced a roughly 23-second chunk interval because T5
runs on CPU; steady intervals were about 2.2 seconds. This migration preserves
actual conditioning, not a string-only prompt UI, but does not promise that
all described actions appear faithfully. The model still needs an initial
image and still restarts finite rollouts. Attention/KV options are unavailable.

The earlier unreachable old page was an exited Windows SSH forwarding process,
not a stopped remote service. Restoring the tunnel yielded HTTP 200 and valid
WebSocket hello/status messages. Keep the tunnel process open while using the
page. Machine-readable evidence: validation/reactor-browser-results.json.

Final deployment additionally verified warm-up Pause at 0/6 chunks, Resume,
reconnect, saved scene edits after reload, and Reset followed by Start. The
new session (6) displayed frame 260 at 7.0 playback FPS / 7.3 model FPS with
0 drops in that run and model_loads still 1. The earlier extended interaction
run reached 56 cumulative drops while using/backgrounding the page; that is
not a zero-drop acceptance claim for the whole test.
