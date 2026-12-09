# Godot + LingBot-World playable pipeline prototype

A native **Godot 4** exploration client over real **LingBot-World 2.0 1.3B causal-fast** inference. WASD and mouse look condition the model's camera; generated frames form the background under a collapsible Godot HUD and a locally rendered mint-green fairy with a 2D dialogue interface. This is the engine/neural-rendering foundation for the planned 2.5D puzzle game. AI NPC replies, VLM, puzzles, collision and 3D reconstruction are deferred.

Branch: `prototype/godot-fairy-dialogue` (based on `prototype/godot-fairy-companion`). The existing Python model owner, camera adapter and WebSocket service are reused. The unchanged engine is pinned as the `upstream` submodule at `89e8b7f66aa835100aac2a7c96d1397021accd22`. The previous browser client remains available; its historical RTX 4090 measurements and instructions are in [BROWSER_DEMO.md](BROWSER_DEMO.md) and [DEPLOYMENT.md](DEPLOYMENT.md).

## Run the deployed prototype

On the remote GPU server:

```bash
cd /root/autodl-tmp/lingbot-demo/project
export LINGBOT_DATA_ROOT=/root/autodl-tmp/lingbot-demo
export CUDA_HOME=/usr/local/cuda-12.8
export STREAM_WIDTH=256 JPEG_QUALITY=40  # tested SSH/WAN profile
bash scripts/start_demo.sh
```

Use one server process (`--workers 1`), optionally inside `tmux`. If a server is already listening on 8765, reuse it. All network services bind to loopback. In a separate terminal on your local computer, keep this SSH tunnel running:

```powershell
ssh -N -o ServerAliveInterval=20 -o ServerAliveCountMax=3 -L 127.0.0.1:8765:127.0.0.1:8765 -p 26158 root@connect.westb.seetacloud.com
```

Enter the SSH password interactively. For later instances, replace host and port. Passwords are not part of any launch script. [Health status](http://127.0.0.1:8765/api/health) is available while the tunnel is running.

Install the standard **Godot 4.6.1** build (no .NET or plugins required) from the [official release](https://github.com/godotengine/godot-builds/releases/tag/4.6.1-stable). Clone this branch locally; a Godot-only client does not require the model weights, CUDA, Python or the submodule:

```powershell
git clone --branch prototype/godot-fairy-dialogue https://github.com/Ventiflyaway/Game_Prototype.git
cd Game_Prototype
powershell -ExecutionPolicy Bypass -File scripts/start_godot.ps1 -Godot 'C:\Tools\Godot_v4.6.1-stable_win64.exe'
```

Alternatively, import `godot/project.godot` in the Godot Project Manager and press F6/F5, or run:

```powershell
& 'C:\Tools\Godot_v4.6.1-stable_win64.exe' --path .\godot
```

On Linux/macOS: `GODOT=/path/to/godot bash scripts/start_godot.sh`. Override the tunnel endpoint with `-ServerUrl ws://127.0.0.1:LOCAL_PORT/ws` on Windows or `SERVER_URL=...` on Linux/macOS. In the client select a scene, optionally enter a prompt and click **Start world**. Loading, compilation and warm-up are shown without blocking the interface. Click the world after frames appear to capture the mouse.

| Control | Action |
| --- | --- |
| WASD | Camera forward/back/strafe |
| Mouse | Yaw and pitch while captured |
| Q / E | Move down / up |
| Shift | Sprint conditioning |
| Esc / loss of focus | Release mouse and held inputs |
| Start world | Start selected scene with the current prompt |
| Reset | Restart the last scene/prompt with the same loaded pipeline |
| Stop | Cancel generation; retain the loaded model |
| Reconnect | Join the old client thread and reconnect to the endpoint |

One client owns the active generation session. Starting a world in another Godot/browser client transfers ownership. Closing the owning client stops generation. Closing a different idle client does not. The old browser at [localhost](http://127.0.0.1:8765/legacy) remains useful for diagnostics.

### 用自己的图片生成世界 / Custom seed images

在 Godot 客户端点击 **Choose image...**，选择本机 PNG/JPG。等缩略图和 `cropped seed ready` 出现后，点击 **Start world**。可在旁边输入提示词描述希望探索的环境；留空会使用保持原图外观的默认提示词。生成画面出现后，点击画面，用 WASD 和鼠标探索。

**Use preset** 清除图片选择，下一次 Start 使用场景下拉框中的预设。**Reset** 始终重启上一次已启动的世界及其图片、提示词；修改图片后使用 **Start world** 应用。图片只作为神经视频的初始参考，模型无法保证后续细节完全一致，也不会恢复可碰撞的三维场景。

Images must be PNG/JPEG, nonempty and at most **8 MiB**, at least **64×64**, and at most **16 megapixels**. The existing server corrects EXIF orientation, composites transparency over a dark background and center-crops to **832×480**; the thumbnail is that actual normalized input. Inference then uses the pipeline's **832×464** aligned output. Prefer landscape images with useful space around the subject. Uploaded images are stored on the remote data disk in `$LINGBOT_DATA_ROOT/uploads`, outside Git and model weights.

The native picker sends raw bytes to `POST /api/images`, then fetches the normalized JPEG preview, using a threaded `HTTPRequest` with a 60-second timeout. Start stays disabled until both operations succeed; errors remain visible until another selection or **Use preset**. Uploading does not stop an existing world or block its renderer. Reconnecting to the same endpoint retains the image; changing endpoints clears its server-specific token. Upload/preview requests are canceled when selection changes. Video continues through the independent bounded stream worker.

For repeatable runs, `--image=ABSOLUTE_PATH` uses the same selection/upload path:

```powershell
& 'C:\Tools\Godot_v4.6.1-stable_win64.exe' --path .\godot -- '--image=C:/Pictures/my-world.jpg'
```

Click Start after the preview is ready. Combining `--image` with the existing `--smoke-test` flag automatically starts and also verifies that the GPU consumed the exact SHA-256 of the preview seed. Run the picker failure/cancellation checks with `godot --headless --path godot --script res://tests/test_seed_picker.gd`.

Verified on the same PRO 6000 server and Windows native client on 2026-12-09: uploaded the existing `starry-lake.jpg` through this picker path, matched the preview SHA-256 to the model's `seed_source=upload`, and presented **937 actual frames in 75 seconds** with both signs of all five camera axes. First frame took **25.26 s** including upload/preview and warm start; median render FPS was **60**, median video presentation **12.79 FPS**, and process p95 **16.666 ms**. The model remained loaded once. This is a separate WAN run from the baseline measurements below. Evidence: [report](validation/pro6000-godot-custom-seed.json), [initial viewport](validation/pro6000-godot-custom-seed-initial.png), [final viewport](validation/pro6000-godot-custom-seed.png). All 32 Python tests and 24 combined Godot checks passed; file selection was exercised through the shared programmatic path, with no claim of manual desktop-dialog testing.

## Architecture

### 本地精灵 NPC / Mint fairy companion

Start world 后，第一批真实视频帧到达时，右前方会出现一个淡绿色圆形精灵。当前外观按用户参考图调整为闭眼弧线、柔和绿色渐变、小脚和两片浅色叶形翅膀；比初版缩小到 65%，靠近屏幕右侧。翅膀持续扇动，角色轻微悬浮，提交描述后会露出开心表情。释放鼠标后可悬停和点击它，进入下方 2D 对话界面。

This is conventional local **3D rendering**, not a generated sprite or part of the neural video. `godot/npc/fairy.tscn` / `fairy.gd` use shared sphere meshes, curved cylinder facial strokes, procedural closed leaf meshes, a soft body-gradient shader and an inverted-hull outline. `fairy_overlay.gd` renders into its own transparent, 4× MSAA `SubViewport`, composited above video and below UI. The render overlay ignores mouse input; a separate projected 2D hotspot handles interaction. The default layout targets about **87.5% screen width / 64% height**, at depth **−2.65**, and faces the player. It moves lower to avoid an expanded HUD and moves just above the dialogue card while talking. Normal player movement preserves the camera-relative follow position; hover/sway remains a small child transform. The client does not infer a geometric player pose or background depth from LingBot pixels.

Animation runs independently of generation/JPEG arrival and continues during dialogue. Rendering is disabled before the first video frame or after a reset clears video. Customize `character_scale`, `place_at_screen()` and the layout target in `main.gd`, or `body_color` / `flap_hz` in `fairy.gd`. The reusable 3D scene can also be instanced directly in a later geometric game world.

独立查看角色（不需要 SSH 或 GPU 推理）：

```powershell
& 'C:\Tools\Godot_v4.6.1-stable_win64.exe' --path .\godot res://npc/preview.tscn
```

This studio preview uses a plain background and is explicitly separate from the live game; it never supplies substitute model frames. [Studio render](validation/fairy-studio.png), [second wing pose](validation/fairy-wings.png), [transparent local render](validation/fairy-transparent.png), [in-game screenshot](validation/fairy-live.png).

The images above retain the first companion milestone. Current reference-matched model: [studio](validation/fairy-dialogue-model-studio.png), [transparent](validation/fairy-dialogue-model-transparent.png), [second pose](validation/fairy-dialogue-model-wings.png).

Validation on 2026-12-09: the native Windows / Intel Iris Xe character test checked camera-relative transforms after translating/rotating the rig, mirrored wing animation, input pass-through, released motion, alpha coverage and changing rendered pixels. The [live PRO 6000 integration check](validation/fairy-live.json) presented **62 actual model frames**, confirmed forward/strafe/look conditioning while the anchor stayed fixed, paused and drained real video to verify wings continued without new model frames, then resumed video. The same session used one model load, zero JPEG decode errors, render-loop **60 FPS** at completion and process p95 **16.67 ms**. These are short functional checks, not a long performance soak or human manual playtest. Local results: [fairy-local.json](validation/fairy-local.json).

```bash
godot --headless --path godot --script res://tests/test_fairy.gd
# Omit --headless to verify actual local 3D pixels/alpha.
godot --path godot --script res://tests/test_fairy.gd -- --capture-prefix=ABS_PREFIX --report=ABS_JSON
# Requires the actual backend and SSH tunnel; closes its test world afterward.
godot --path godot --script res://tests/test_fairy_live.gd -- --report=ABS_JSON --screenshot=ABS_PNG
```

### 折叠面板与精灵对话 / Dialogue UI

右上角 **参数 / HUD** 和左下角 **世界设置** 各有 **收起 / 展开** 按钮。收起后保留可点击的标题栏；重新展开保留原来的图片、提示词和设置。对话期间暂时隐藏两框，退出时恢复之前的折叠状态。

1. 按 **Esc** 释放鼠标，将指针移到小精灵身上，出现白色描边和“这里是什么样子的呢？”气泡。
2. 点击精灵进入对话：背景变暗并立即定格，移动和转向锁定；翅膀与界面仍在本地动画。底部出现“小精灵”对话卡片。
3. 点击输入框输入描述，按 **Enter** 或点击 **发送** 提交。W/A/S/D 可正常作为输入文字，不会控制玩家。空白输入不会提交。
4. 按 **Esc** 或点 **返回探索** 关闭对话，恢复探索后点击背景重新捕获鼠标。

Messages are local, bounded to the latest 50 strings (at most 1,000 characters each), cleared on world/session change and not saved to disk. `npc_message_submitted(text, world_session)` exposes a future integration hook. Submitting updates the visible local acknowledgement and fairy expression; **there is no AI NPC reply service yet**, and dialogue text is never sent as `apply_event` or used to alter the world.

`godot/ui/npc_dialogue.gd` owns the projected hotspot, GUI hover signals, bubble, input card and submission path. The client immediately stops presenting new model frames and gates both keyboard/mouse handling and outgoing controls. It requests the existing backend Pause command for the current owned session. Closing resumes only a pause initiated by this dialogue, drops accumulated decoded frames, preserves pre-existing pauses, and does not recapture the mouse automatically. The backend pauses at a chunk boundary, so resuming can skip a small amount of generated video rather than restoring an exact neural state. Reset/Stop/Reconnect cancel the dialogue without resuming a different session. Pause/Resume replies are epoch-filtered and stored in two bounded worker slots; the scene tree itself is never paused.

Validation: [17 local dialogue/input checks](godot/tests/test_dialogue.gd), the existing 36 Godot protocol/upload/event checks and local character rendering checks pass. A [native PRO 6000 check](validation/fairy-dialogue-live.json) used real model video and Godot mouse/key events to fold panels, hover/click the smaller fairy, verify frozen background bytes and neutral movement, type W/D normally, submit Chinese via Enter and Send, resume, rapidly open/close, and Reset while talking. One model load, zero JPEG decode errors, render-loop 60 FPS at completion and process p95 about 16.67 ms. This is a functional test, not a sustained throughput benchmark or a claim of manual playtesting.

Screenshots: [normal / folded](validation/fairy-dialogue-normal.png), [hover](validation/fairy-dialogue-hover.png), [dialogue](validation/fairy-dialogue-open.png), [submitted](validation/fairy-dialogue-submitted.png). The background in each is actual LingBot output. Run `godot --headless --path godot --script res://tests/test_dialogue.gd`; the real-GPU test is `godot --path godot --script res://tests/test_dialogue_live.gd -- --capture-prefix=ABS_PREFIX --report=ABS_JSON`.

### Live text changes / 运行中文字改变世界

**Start world** 并等到视频出现后，在下方 **Live change** 输入框输入变化描述，点击 **Apply change** 或按回车。无需重新点击 Start。输入框获得焦点时会释放鼠标和移动按键，结束编辑后点击画面继续探索。

- 支持自由文本，最多 2,000 字符。`下雨` / `雨停` / `起雾`（以及 `rain` / `stop rain` / `fog`）会转换为英文天气模板，其余文字原样作为最新变化要求送给模型，无额外 LLM 或翻译服务。常见模板替换旧天气条件，基础场景主体描述保留；自由文本替换上一次自由变化要求，可覆盖原有天气，但模型的理解与场景保持能力需要实测。
- 状态依次区分：发送/等待确认、已接受等待生成块、正在编码、模型已采用、正在显示对应条件的画面。最后一项只证明对应文本条件进入了生成视频，不是“雨已经出现”的视觉判定。
- Apply 不更换 session、初始图片或相机，不重载模型。新的条件在生成块边界生效，刷新文本注意力 K/V，保留视频历史和相机状态。CPU 文本编码可能暂缓视频生成，UI 保持运行。网络和已有帧缓冲会进一步增加画面到达时间。
- 连续提交时仅保留最新待处理条件；已开始的 CPU 编码完成后如已被替代，会丢弃其结果。普通文本编码失败会显示错误并继续旧条件，允许重新提交。只有当前控制该世界的客户端可以 Apply。
- Start / Reset 创建新世界并清除这些运行中指令；Reset 使用上次 Start 的图片和开局提示词。重连或控制权变化会清除客户端的待处理状态，避免旧请求被误认成新世界的更新。重复相同文字仍会获得新的更新编号。

`webdemo/events.py` maintains one pending versioned condition and weather templates. The existing `command/reply` envelope carries `apply_event` with text, request ID and world session. `LivePromptModel` performs encoding and text-cache updates only on the generation thread, rechecks session/version after encoding, and latches the actual condition at forward time. A local `PromptSource` subclass records that tag at the real frame sink, keyed by global chunk ID (bounded to 128 entries). JPEG encoding reads this immutable tag rather than the latest requested text, so queued older frames cannot claim a newer condition. No pinned upstream files, weights or inference resolution are changed.

Run the real-GPU/native text check with `godot --path godot --script res://tests/test_events_live.gd -- --report=ABS_JSON --capture-prefix=ABS_PATH_PREFIX`. It exercises the three short Chinese instructions and a free-text request, checks acknowledgement and actual frame revision/hash, captures original model PNGs, verifies unchanged session/model and continued movement. It needs the live backend and tunnel; captures are for visual inspection and do not constitute an automated semantic weather-success test. CPU UI/state checks: `godot --headless --path godot --script res://tests/test_events.gd`.

Target validation on 2026-12-09 (PRO 6000 + Windows native client, low-bandwidth 256/JPEG40 transport): **557 actual presented frames**, unchanged world session **3**, **one model load**, zero JPEG decode errors, render loop **60 FPS** at completion and process p95 **16.67 ms**. Measured Apply → first presented frame with the exact condition revision/hash:

| Input | Acknowledgement | First matching frame |
| --- | --- | --- |
| 下雨 | 228 ms | 3,895 ms |
| 雨停 | 367 ms | 4,700 ms |
| 起雾 | 124 ms | 3,941 ms |
| Free text: birds over the lake, fog lifting | 806 ms | 3,807 ms |

Original-frame inspection: the rain sample has rain-like streaks and water splashes, but the sky remains largely blue rather than becoming a full storm. The dry sample loses those streaks; fog visibly obscures distant scenery, and the free-text sample reduces the haze, although a clearly resolved flock of white birds is not verified in that still. This is partial visual instruction following, not deterministic weather/object control. Short English requests generally make interpretation easier; arbitrary Chinese text is passed through except for the documented short templates. Long inputs remain subject to the model's tokenizer/text window. The underlying finite rollouts can still return toward their image anchor even while the text condition persists.

Evidence: [native event report](validation/pro6000-godot-events.json), [before](validation/pro6000-godot-events-before.png), [rain](validation/pro6000-godot-events-rain.png), [dry](validation/pro6000-godot-events-dry.png), [fog](validation/pro6000-godot-events-fog.png), [free text](validation/pro6000-godot-events-free.png), [UI](validation/pro6000-godot-events-rain-ui.png). Original PNG downloads share the SSH route and temporarily lower video delivery; the render-loop figure is not a claim of 60 unique video frames/s. A separate [lifecycle check](validation/pro6000-events-lifecycle.json) verified real camera input, live text adoption, Stop, Reset restoring the opening condition at revision zero, stale-event rejection and reconnect without a second model load. Automation exercised the actual UI callbacks/input path; no human manual-playtesting claim is made.

### Live image quality and original-frame inspection

点击右上角 **Image quality / original frame** 打开画质面板。HUD 和面板显示模型输出尺寸、实际收到的视频尺寸、该帧的 JPEG 质量参数、窗口像素尺寸及视频接收带宽。JPEG 参数不是画面清晰度百分比；目标参数与已经收到的帧分别显示，网络积压时不会把新目标误报成当前画质。

- **Smooth / Balanced / Native quality** 分别选择 `256 / JPEG 40`、`512 / JPEG 60`、`832 / JPEG 80`。也可直接选择宽度并调整 JPEG 40–95 的滑块，再点击 **Apply to live stream**。只有当前世界的控制客户端能应用设置；设置在之后编码的帧中生效，保持同一 session 和已加载模型。预设按钮只改变选择，需要点击 Apply。
- **Live video at 1:1 pixels** 按收到的视频原生像素显示，取消后恢复适应窗口。它不会提高视频本身的分辨率。
- **Compare model frame** 按需获取一帧模型原始 RGB 的无损 PNG，以及这同一帧在当前传输设置下产生的 JPEG。两张图的 session、frame ID 一致，带尺寸和 JPEG 参数。它是明确标注的静态对比图，背景视频继续运行。默认 Fit 放大到相同区域便于比较，也可以选择 100% / 200% 并滚动查看。
- **Save original PNG...** 将左侧原始帧保存到本机选择的位置；保存的是 VAE 解码后、转成 8-bit RGB 的实际模型帧，不含 HUD，不经过传输缩小或 JPEG 压缩。客户端校验 RGB SHA-256 和尺寸。切换世界会清除旧对比，下载或解码中发生切换时会丢弃过期结果。

Backend `FrameTransport` atomically snapshots width/quality for each encoded frame, tags its dimensions/revision and retains just one copied original plus its corresponding JPEG. Old-world encoders cannot repopulate the cache after Stop/Reset. `GET /api/frame?session=N` returns the pair without caching; PNG encoding runs in a CPU worker only on request, with one server capture at a time. Godot uses a threaded HTTP request and a separate CPU JSON/base64/image decoder, then creates textures on the main thread. Video remains on its existing bounded socket/JPEG worker. No model source, inference resolution or checkpoint is changed.

Higher stream quality needs more network bandwidth and may reduce delivered video FPS or cause congestion on the SSH route. The default remains the tested low-bandwidth profile. An original-frame download also shares this route and may briefly lower delivered video FPS; it does not pause inference. If a quality acknowledgement times out, retry or select Smooth; after a disconnected socket use Reconnect and Start world. Quality settings last for the backend process; Start/Reset retains them and a server restart returns to its environment defaults.

The repeatable GPU check is `godot --path godot --script res://tests/test_quality_live.gd -- --report=ABS_JSON --screenshot=ABS_COMPARISON_PNG --original=ABS_ORIGINAL_PNG` (append `--server=ws://.../ws` for a different tunnel). It requires real inference, exercises all three transport profiles and restoration, verifies unchanged world/model, fetches the same-frame comparison, validates lossless PNG saving, tests 1:1/zoom, and requires video to keep advancing afterward. Native rendering is needed for the comparison-window screenshot; headless mode checks protocol/images only.

Validated on the PRO 6000 and native Windows Godot client on 2026-12-09: received **256×142 / JPEG 40**, **512×286 / JPEG 60**, **832×464 / JPEG 80**, then restored 256×142 within one world session with one model load. The original 832×464 PNG matched its RGB SHA-256, saved losslessly, and was paired with the same frame's 256×142 JPEG. Closing the panel and clicking the world restored WASD/mouse input, verified in actual model conditioning. Render FPS at completion was 60, process p95 about 16.67 ms, and JPEG decode errors were zero. These are short functional profile checks, not sustained high-quality WAN throughput benchmarks; a comparison download briefly reduced video delivery while the UI kept rendering.

Evidence: [raw report](validation/pro6000-godot-quality.json), [comparison screenshot](validation/pro6000-godot-quality.png), [HUD screenshot](validation/pro6000-godot-quality-hud.png), [actual original PNG](validation/pro6000-godot-quality-original.png). The automated check uses the game callbacks and Godot input events; it does not claim manual native-dialog testing. It closes its own world afterward. The panel is embedded in the game window; opening it releases held controls, and closing it lets the player click the world to recapture the camera.

```mermaid
flowchart LR
    INPUT[Godot input / 30 Hz] --> WS[Localhost WebSocket via SSH]
    WS --> CTRL[ResponsiveInputState / SE3 poses]
    CTRL --> MODEL[One warm LingBot pipeline on GPU]
    MODEL --> RGB[Bounded upstream RGB queue]
    RGB --> JPEG[Separate CPU JPEG producer]
    JPEG --> SERVER[16 packet queue / 4 receipt credits]
    SERVER --> WORKER[Godot worker: socket + JPEG decode]
    WORKER --> BUFFER[12 frame mutex-protected buffer]
    BUFFER --> MAIN[Godot main thread: ImageTexture + HUD]
```

`webdemo/engine.py` serializes model loading, generation, cancellation and reset. Its model owner waits for the upstream GPU and host-copy threads to exit before replacing pipeline hooks. CPU text encoding stays on the CPU; the model is loaded only once per server process. A dedicated producer resizes and JPEG-encodes actual model RGB, independently of network I/O.

`godot/scripts/stream_client.gd` owns `WebSocketPeer` exclusively on a worker thread. It polls the socket, validates frame envelopes, acknowledges receipt and decodes JPEG into CPU `Image` objects. Short mutex sections transfer commands, status and decoded frames. The worker never accesses the scene tree or GPU textures. The main thread uploads an image to a reused `ImageTexture`; `Control` nodes and input processing remain independent of inference. See Godot's [WebSocketPeer API](https://docs.godotengine.org/en/stable/classes/class_websocketpeer.html) and [thread safety guidance](https://docs.godotengine.org/en/stable/tutorials/performance/thread_safe_apis.html).

Queues have fixed limits: upstream RGB capacity is two chunks, Python transport is 16 packets, network credit is four unacknowledged frames, Godot decoded storage is 12 images and outbound input/action storage is 32 messages. On presentation a burst above eight images is trimmed to eight, keeping the newest data. The display rate tracks measured generation throughput (2–16 unique frames/s, with a small backlog catch-up). A gap holds the last real frame while Godot continues its normal rendering/input loop. No replay, placeholder generator, fabricated frame source, frame interpolation or inferred geometry is used. Session changes clear decoded old-world frames.

The engine's default network stream is **512×286 JPEG quality 60** for the lake seed. The tested SSH/WAN deployment uses **256×142 JPEG quality 40** to avoid congestion on this particular connection; inference remains at its native **832×464**. Aspect ratio depends on the seed image. Set `STREAM_WIDTH=512 JPEG_QUALITY=60` or `STREAM_WIDTH=832 JPEG_QUALITY=80` before launching the backend on a faster link. This changes CPU transport encoding, not model inference resolution. TCP no-delay is enabled in the native client, its internal socket queues are bounded at 64 packets, and application receipt credits tolerate up to 30 seconds of temporary congestion.

### Camera conditioning and protocol

Godot sends physical key states and accumulated relative mouse pixels at approximately 30 Hz, with immediate key-transition messages. Empty input is sent on focus loss/Esc. The server also releases input after a 1.5 s heartbeat gap. Short WASD taps are retained by the existing `ResponsiveInputState` adapter.

Inputs are sampled at each inference chunk boundary into four latent slots. WASD maps to forward/strafe, Q/E to elevation. Walking is scaled by 0.5 and Shift by 1.0; diagonal translation is bounded. Mouse X adds yaw and mouse Y subtracts pitch, normalized by `1200 × slot_wall_seconds`; axes are clamped to [-1,1]. The upstream `CameraMotionPlanner` integrates framewise relative OpenCV camera transforms in SE(3), one pose per four decoded video frames, using 45 degrees/s at a full rotation axis and a nominal 0.25 s latent interval. OpenCV translation is `(strafe, -vertical, forward)`. The first latent of a rollout is the identity anchor. Seed intrinsics are reused. Translation is a learned normalized motion command, not a calibrated number of world metres.

The existing `/ws` protocol uses JSON text messages (`hello`, `start`, `session`, `input`, `status`, `ack`, `reset`, `stop`) plus binary frames:

```text
4-byte unsigned big-endian JSON length | UTF-8 JSON metadata | JPEG bytes
```

Metadata includes session, frame/chunk/rollout IDs, the actual consumed control axes, chunk timing, GPU memory and model dimensions. Receipt acknowledgements release network credits independently of rendering. Session IDs reject obsolete frames and inputs. The service also serves `/api/health`. Future gameplay systems can connect the main scene's `frame_presented(metadata)` and `session_changed(epoch)` signals or add scene-tree foreground layers without entering the inference thread; they are not implemented here.

## Fresh server setup

Validated stack: Linux x86_64, Python 3.12, PyTorch 2.8.0/cu128, torchvision 0.23.0, CUDA toolkit 12.8, SageAttention 2.2.0, plus pinned Python dependencies in `requirements.txt` and `upstream/requirements.txt`. Cross-attention uses the supported PyTorch SDPA fallback. FlashAttention 2.8.3.post1 is optional (`INSTALL_FLASH_ATTN=1 bash scripts/build_attention.sh` on Blackwell). Godot 4.6.1 runs on the local client. No server display or local GPU inference is required.

```bash
git clone --branch prototype/godot-lingbot --recurse-submodules https://github.com/Ventiflyaway/Game_Prototype.git
cd Game_Prototype
export LINGBOT_DATA_ROOT=/root/autodl-tmp/lingbot-demo
export CUDA_HOME=/usr/local/cuda-12.8
export PYTHON=/root/miniconda3/bin/python  # or another compatible Python 3.12
bash scripts/inspect_env.sh
bash scripts/setup_env.sh
bash scripts/build_attention.sh
source scripts/env.sh
"$LINGBOT_DATA_ROOT/.venv/bin/python" scripts/download_ranges.py --modelscope --workers 16
bash scripts/validate_baseline.sh
bash scripts/start_demo.sh
```

Setup creates an isolated data-disk venv that can reuse compatible base PyTorch. It changes no NVIDIA driver, system CUDA or global Python packages. `TORCH_CUDA_ARCH_LIST` defaults to the visible GPU capability and honors an explicit override. On sm_120 (RTX PRO 6000 Blackwell/5090), the attention script installs the upstream release's matching Python 3.12/PyTorch 2.8 CUDA SageAttention wheel and runs a real kernel smoke check. On sm_89 (4090), it builds SageAttention from the existing pinned source. FlashAttention remains optional, matching the existing working deployment's SDPA fallback.

Model assets need **18,729,186,555 bytes**, with at least 8 GiB additional reserve before download. Only the 1.3B DiT shards and shared VAE/T5/tokenizer assets are downloaded; no 14B DiT. Weights, venv, compiler/pip/HF caches and recordings stay on the data disk, outside Git. A resumable downloader with pinned SHA-256 manifest is available:

```bash
"$LINGBOT_DATA_ROOT/.venv/bin/python" scripts/download_ranges.py --modelscope --workers 16
```

The optional `--modelscope` path uses the official Robbyant ModelScope repositories only after matching every selected LFS asset's published size and SHA-256 to the pinned Hugging Face manifest. Its per-file revisions are then fixed for download, and full file hashes are verified before use. Existing completed ranges can be resumed across these byte-identical sources. The default path remains Hugging Face; failed ranges use bounded retries and do not cancel unrelated successful downloads. Use 16 workers on this instance: a 128-worker trial caused connection timeouts. Smaller resumable ranges are available with `--segment-mib 4`; journals distinguish segment sizes. Blackwell kernel wheels use the same downloader and pinned GitHub release sizes/SHA-256 values in `validation/attention-wheels.json`.

On the tested AutoDL instance, direct Hugging Face was unreachable and its mirror returned 403 for a pinned small file. Sourcing the already-provided `/etc/network_turbo` with output suppressed enabled the official endpoint, but large transfers remained slow; verified ModelScope assets provided a faster alternative. No proxy credentials are copied into this repository. Official PyPI downloads also timed out through that proxy, so installation used the instance's configured Aliyun PyPI mirror with a longer timeout, inside the isolated venv. On another server use your own working network. Public assets needed no Hugging Face token here; if authentication is needed, use interactive `hf auth login` with `HF_HOME` on the data disk.

GitHub kernel downloads also returned 503 on this route. The deployed SageAttention wheel was downloaded from the same official release on the local computer, checked against the manifest SHA-256 and transferred with `scp -P 26158` into `$LINGBOT_DATA_ROOT/build/attention-wheels/`. Running `scripts/build_attention.sh` verifies that cached file again before installation. FlashAttention was left optional; this deployment uses the supported SDPA cross-attention path. The matching wheel filename is `sageattention-2.2.0-cp312-cp312-linux_x86_64.whl`; its public source and digest are in the manifest above.

## Validation and measured performance

Current target: **NVIDIA RTX PRO 6000 Blackwell Server Edition**, 97,887 MiB reported VRAM, sm_120; driver 595.71.05, CUDA toolkit 12.8.93, Python 3.12.3. The container has a 120 GiB memory limit and 25 CPU cores of quota. Results from the old RTX 4090 are not measurements of this deployment.

All results below were measured on this target on **2026-12-09**. The native client ran Godot 4.6.1 / OpenGL Compatibility on **Intel Iris Xe** in Windows. Automated input used the same Godot player-input path; viewport screenshots were inspected. The desktop was locked during part of the run, so this is an automated native-rendering test, not a claim of human manual playtesting.

| Check | Actual result |
| --- | --- |
| Generated MP4 / full frame count | 45 frames, 832×464, H.264/yuv420p, nominal 16 FPS |
| Initial cold generation | 439.927 s, including first compilation |
| Warm generation benchmark | **19.54 FPS**; chunk interval p50 **819.0 ms**, p95 820.5 ms; last five of ten chunks |
| Original headless interaction | 20 s; 378 presented frames; 8 taps, **zero lost**; visible-frame latency p50 2,193 ms |
| Godot Linux headless soak | **150 s**, 2,481 real frames; 512×286 transport; all ten signed movement/look axes consumed by the model |
| Godot Windows native soak | **150 s**, **2,487 real frames**; 256×142 transport; all ten signed axes consumed; zero JPEG decode errors |
| Native render / presented video | **60 FPS median** render loop; **16.72 FPS median** unique video presentation (16.58 FPS aggregate) |
| Native frame loop timing | p95 16.67 ms; maximum 142.61 ms, including diagnostic PNG capture |
| Native key-to-conditioned-frame | p50 **1,367 ms** |
| Native client buffer | Maximum sampled depth 10, hard capacity 12 |
| Native GPU memory | Peak allocated **14.63 GiB**; peak reserved **91.88 GiB** |
| First frame, fresh backend with compiler cache | 83.26 s headless / 84.52 s native; subsequent starts retain the loaded pipeline |
| Stop / Reset / stale epoch / reconnect | Passed on real GPU video; model load count stayed **1**; idle GPU memory remained visible |
| CPU checks | **32 Python tests** on Windows and Linux; **12 Godot protocol/lifecycle checks** |

The initial 512-pixel WAN run stalled and disconnected after 104 presented frames. The successful native run used the lower-bandwidth profile, TCP no-delay, larger bounded socket queues and congestion-tolerant receipt waiting. The 512-pixel headless run used the server's loopback connection. Rendering, transport and generation numbers are intentionally reported separately. Frame hashes changed across 188 sampled native chunks; receipt drops kept the queues bounded rather than accumulating delay.

See [structured results](validation/pro6000-results.json), [runtime versions](validation/pro6000-runtime.json), [native raw report](validation/pro6000-godot-native.json), [headless raw report](validation/pro6000-godot-headless.json), [lifecycle evidence](validation/pro6000-lifecycle.json), and the prefixed baseline/benchmark/headless logs in `validation/`. The model recordings stay under `$LINGBOT_DATA_ROOT/recordings/` and are excluded from Git.

![Native Godot client with actual LingBot video](validation/pro6000-godot-native.png)

Metric definitions:

- **Render FPS:** Godot render/process loop, including repeated display of the last frame. A headless run does not measure real graphics presentation.
- **Video presented FPS:** unique model frames uploaded by the Godot client per one-second window.
- **Video generated FPS / chunk interval:** `16 / chunk_start_interval` and that interval in milliseconds, measured by the upstream live source.
- **Frame-ready latency:** server GPU-chunk start to the decoded RGB group's host-ready timestamp, before JPEG/network delivery. It is displayed separately from chunk-start intervals and client input latency.
- **Buffer depth:** images waiting in Godot and encoded packets waiting in Python; network credits are separate.
- **GPU allocated / reserved / peak:** real PyTorch counters in GiB. These exclude other processes and are different from total device memory in `nvidia-smi`.
- **Conditioned-frame latency:** same-client monotonic time from a key onset to the first presented frame whose reported control slot contains that input. It is a conditioning acknowledgement, not a vision-based proof of precise geometric motion.

Run CPU protocol/lifecycle checks:

```bash
source scripts/env.sh
"$LINGBOT_DATA_ROOT/.venv/bin/python" -m pytest -q tests
godot --headless --path godot --script res://tests/test_stream.gd
godot --headless --path godot --script res://tests/test_seed_picker.gd
godot --headless --path godot --script res://tests/test_events.gd
```

On Windows, set `$env:PYTHONUTF8='1'` in PowerShell before running `python -m pytest -q tests`, so both parent and subprocess tracebacks in Unicode checkout paths decode consistently. Current checks: **54 Python tests** on Windows/Linux; **14 Godot protocol/lifecycle checks**, **12 image-picker checks** and **10 event checks** (36 combined). They exercise envelope bounds, reset/stop invalidation, delayed replies, bounded queues, quality/event replies, thread shutdown, upload readiness, text encoding failure/supersession and exact condition tracking; they do not supply demo/model video. The baseline table above retains the original milestone's counts.

For a reproducible real-model client soak test, start the backend and tunnel first, then run the actual game with:

```powershell
& 'C:\Tools\Godot_v4.6.1-stable_win64_console.exe' --path .\godot -- --smoke-test --duration=150 --report=C:/Temp/godot-live.json --screenshot=C:/Temp/godot-live.png
```

The test uses Godot input events through the same player input path, cycles WASD/QE and mouse motion, and requires both signs of all five forward/strafe/vertical/yaw/pitch axes to appear in metadata consumed by real model chunks. It also checks changing RGB hashes, continued streaming, ownership and decode errors. It waits for actual GPU frames, records timings and exits nonzero on failure. `--duration` counts after the first real frame; loading has a 20-minute deadline. Screenshots include the final viewport and an `-initial.png` viewport. `--headless` is supported for protocol/decoding checks, but its FPS must not be reported as a GPU-rendering benchmark.

Run the real-server lifecycle check with no other active controlling client:

```bash
python scripts/check_lifecycle.py --report /path/to/lifecycle.json
```

This starts and controls actual generation, verifies forward/yaw/pitch conditioning and a live text update, Stop with retained GPU memory, Reset restoring the opening prompt and rejecting old-session input/events, and reconnect without another model load. It closes its own generation session afterward.

## Known limitations

- This milestone provides interactive exploration and a 2D compositing foundation. It has no puzzle objectives or geometric game state yet; pixel generation does not supply collision or reliable NPC positions.
- Camera effects appear after chunk generation, transport and buffering. Smooth native UI/render FPS does not imply equally fast model video or immediate visual camera response.
- Cold startup compiles several graph/KV-cache variants; UI status stays responsive but there is initially no video. Warm starts still perform model-source warm-up.
- The reused live source uses finite 361-requested-frame rollouts (349 after chunk rounding), returning to its anchor with the next seed. Rollout IDs expose these resets. It is not an indefinitely persistent spatial world.
- Old frames are deliberately dropped for bounded latency on slow connections. JPEG resizing/compression reduces fidelity. Holding the last image does not create additional generated frames.
- The tested WAN profile is visibly low resolution. Larger transport frames need more bandwidth; model output remains 832×464.
- PyTorch reserved memory reached 91.88 GiB on this 96 GB card while live allocated memory peaked at 14.63 GiB. Reserved allocator/cache memory is distinct from active tensors and may fall after Stop; sharing the GPU with another model has not been validated.
- No interpolation, motion reprojection, reconstructed depth/mesh or runtime LLM/VLM is included. NPC dialogue currently has local input/submission UI without AI replies. The fairy is camera-relative and cannot be occluded by neural background objects. The opening prompt applies on Start; Live change updates ongoing generation. Weather changes are neural video output without engine rain/fog overlays.
- The backend supports one model owner and one active controlling client, with explicit takeover on Start. Reconnect is manual; open a fresh world after reconnecting.
- This transport is intended for localhost/SSH. It has no public-internet account/auth service and should retain its loopback binding.

## Attribution and AI disclosure

See [AI_Usage_Log.md](AI_Usage_Log.md), [LICENSE.txt](LICENSE.txt), and the retained upstream notices. LingBot-derived work follows **CC BY-NC-SA 4.0** (noncommercial academic/research use). Godot is separately distributed under the MIT license; its binaries and model weights are not redistributed in this repository. The existing `starry` seed is an AI-created image, not LingBot text-to-image output. Students should reproduce and understand camera math, buffering and measurements before their course defense.
