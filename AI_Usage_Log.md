# AI assistance disclosure

## 2026-12-03

- Tool: OpenAI Codex coding agent in the desktop app. The exact underlying model identifier was not exposed in the task context.
- User brief: deploy LingBot-World 2.0 1.3B on an AutoDL RTX 4090, validate actual inference before frontend work, add a minimal asynchronous browser interface, document and upload the completed result to the user's new repository.
- Inputs: user's pasted project specification and the CSC4140 `AI Option.pdf`. The PDF was used as course context; the user's milestone limits scope to an interactive demo.
- AI work so far: environment inspection over SSH, upstream source/API inspection, pinned submodule preparation, isolated environment scripts, selective download scripts, sm_89 attention build, baseline/headless validation wrappers and documentation.
- Engineering issues identified: missing CUDA PATH, noninteractive SSH Python resolution, unavailable direct Hugging Face route, remote Git timeout, 5090-only prebuilt wheels, slow downloads, and the live builder's missing CPU-T5 flag.
- No generated seed images, fabricated model video, trained weights, runtime LLM agents or synthetic demo substitutes were introduced.
- Human review: no manual student bug fix or student authorship claim is recorded by the agent. Students should review the final code, reproduce measurements, and add their own understanding and contributions before course submission.
- Secrets: SSH credentials and any future model/GitHub tokens must remain outside the repository and this log.

## Implementation and validation completed by the agent

- Added `webdemo/engine.py`: one persistent upstream pipeline, CPU T5, serialized session lifecycle, native camera input, separate RGB/JPEG producer and bounded encoded-frame transport.
- Added `webdemo/server.py`: localhost FastAPI/WebSocket service, session ownership, input validation, status metrics, receipt credits and cancellation-safe disconnect cleanup.
- Added a framework-free HTML/CSS/JavaScript Canvas client with WASD/arrows/drag, prompt/scene controls, Start/Reset/Stop, asynchronous bitmap decode, frame pacing and real metric display.
- Significant integration bugs resolved by the agent: cancellation could interrupt ownership release; TCP/WebSocket buffering could accumulate stale frames; old-session receipts could block Reset; recomputing each display deadline from the current refresh lost playback FPS. CPU tests cover the first three; browser validation checks pacing and real camera input.
- Actual original-engine results: generated and decoded a 45-frame H.264 MP4; 10-chunk stable throughput 7.23 FPS; original 20 s headless test recorded 8 taps, zero lost, key-to-visible p50 2548 ms. Initial cold run included about 488 s of compilation. See raw validation logs and DEPLOYMENT.md.
- Tests: 29 existing upstream CPU tests and 14 project CPU tests passed on the server. Transport-test payloads exercise protocol behavior only; the application has no dummy model, replay source or synthetic video mode.
- Browser streaming transmits resized/compressed actual model RGB frames. Default transport 512x286 JPEG quality 60 reduces SSH bandwidth; model inference resolution remains 832x464.
- No manual student bug-fix claim is made. Students should add their own review, explanation and subsequent work to this log.

Browser end-to-end validation passed: a long live run through chunk 147/rollout 6, real W and Right input conditioning, Reset with the same loaded pipeline, and a new custom-prompt session. The tested runtime prompt and rounded UI evidence are saved in `validation/browser-results.json`; original-engine timings and precise counters remain in separate validation records. No runtime LLM or VLM director was used.

## Reactor frontend branch (2026-12-03)

User requested comparison and reuse of the public Reactor LingBot World 2
frontend with the existing AutoDL model, without using Reactor paid inference.
Source template: reactor-team/create-reactor-app at
2d7ad165cc45bab166ad4a172050a66a7dca8cd2 (Apache-2.0 LICENSE/NOTICE retained).
The agent adapted the original controller/editor/prompt logic, replaced cloud
SDK/auth/recording with local transport/browser recording, added validated
command routing, per-latent camera translation and chunk-boundary text K/V
refresh, and retained actual GPU/playback counters. No upstream submodule edits.

Earlier uncommitted work is preserved on this branch: image upload validation,
short-tap input adapter, owner transfer and starry-lake starting reference. That
reference was generated using OpenAI image generation and is labeled as an
AI-created seed; it is not evidence of LingBot text-to-image capability. The
original statement above about no generated seed images described the initial
milestone only. Uploaded user images and recordings remain excluded from Git.

The old page's later connection failure was traced to an exited local SSH
forward. The remote backend still returned HTTP 200 with its model loaded.
The tunnel was restored and localhost health returned HTTP 200. No student
manual bug fix is claimed by the agent.

Reactor adaptation validation completed: 30 project CPU tests on Windows and
AutoDL; production build/type checks; actual GPU video and consumed forward/
camera-pose input; live T5/cross-attention refresh; warm-up and live pause/resume;
local recording download and full FFmpeg decode (69 frames, 9.93 s); reconnect;
saved edits after reload; Reset/Start with model_loads remaining 1.

## Custom scene startup correction (2026-12-03)

The agent reproduced the user report: selected-image/custom-prompt drafts made
Apply custom scene available while the lower Start remained disabled because it
only checked server-accepted conditions. Unified both entry points to upload,
submit and start; added visible blocker reasons, acknowledgement failure checks,
and a server-image preview that survives clearing the selected-file draft.
Three new frontend readiness regression tests and the production/type build
passed. A real browser file selection and lower-button start reached actual
model warm-up with the custom upload. No model code or checkpoint was changed.

Custom-start browser acceptance completed: session 11 generated actual frame
451 from the custom upload, at a 7.0 playback / 7.3 model FPS snapshot with
model_loads still 1. See validation/custom-scene-start.json.

## Godot neural-rendering prototype (2026-12-09)

- Tool: OpenAI Codex desktop coding agent. User requested a Godot 4 client, real LingBot 1.3B camera-conditioned video, asynchronous rendering, real HUD metrics and target-GPU validation on a new branch; VLM, NPC dialogue, puzzles and reconstruction are explicitly deferred.
- Reused the pinned upstream submodule and existing Python model owner, input adapter, JPEG transport, receipt credits and session lifecycle. Added a native Godot scene, a worker-owned WebSocket/JPEG decoder, bounded image/command queues, main-thread texture presentation, controls and telemetry.
- Added a repeatable native-client soak test using actual Godot input events and actual GPU video. Metadata checks require positive and negative movement/rotation conditioning, rather than claiming that generated pixels have known geometric positions.
- Updated environment setup to detect Ada/Blackwell architecture, jointly resolve pinned application/model dependencies and install the matching upstream sm_120 attention wheels in the data-disk venv. No system driver/CUDA/global-package replacement and no model-source edits.
- Credentials are excluded from scripts, Git, metrics and this log. Model assets, generated recordings, virtual environments and caches remain outside version control. No new generative assets or runtime LLM/VLM agents were used for this milestone.
- The course PDF is background context; the user's explicit narrower prototype scope governs this implementation. Students must review and reproduce the camera/buffering work; no manual student bug-fix or student-authorship claim is made here.
- Actual target validation completed: 45-frame decoded MP4; 19.54 FPS steady generation; original headless 20-second interaction with eight taps and zero lost; Godot headless and Windows native 150-second runs with 2,481 / 2,487 real presented frames and both signs of all five camera axes. Native render FPS median 60, video presentation median 16.72, conditioned-frame latency p50 1,367 ms. See `validation/pro6000-results.json` and raw evidence; historical 4090 measurements remain separately labeled.
- Agent fixes included delayed status messages regressing session epochs, GPU-memory HUD counters disappearing after Stop, and WAN stream congestion. The final WAN deployment uses 256×142 JPEG quality 40 while model inference stays 832×464; no-delay sockets, bounded queues and receipt credits preserve responsive rendering. Real Stop/Reset/stale-input/reconnect checks retained one model load. The desktop was locked for part of testing; no human manual-playtesting claim is made.
- All 18,729,186,555 bytes of selected model assets were verified; public ModelScope SHA-256 metadata was matched to the pinned HF manifest before resuming downloads. The tested attention path uses the verified upstream sm_120 SageAttention wheel plus SDPA cross-attention. No FlashAttention performance claim is made. Final CPU checks: 32 project tests on Windows/Linux and 12 Godot protocol/lifecycle checks.

## Godot custom seed images (2026-12-09)

- User requested generating worlds from their own images. Added a native filesystem picker, asynchronous upload, server-normalized thumbnail, explicit preset fallback and seed readiness checks. Reused the existing validated upload store and real model initialization; no model weights or upstream code changed.
- Added command-line image selection through the same code path and seed SHA-256 comparison in the real GPU smoke test. Added 12 CPU checks for upload failure/readiness, endpoint changes, invalid responses and canceled completions. The GPU test uses the existing public AI-created starry-lake asset as a local uploaded file; it does not introduce a new generated asset or replay video.
- Native validation passed: 937 real frames over 75 seconds, both signs of all five camera axes, exact preview/model seed SHA-256 match, first frame 25.26 seconds, median render 60 FPS and video 12.79 FPS. Model loads remained one. All 32 Python and 24 combined Godot checks passed; screenshots and raw metrics are committed under `validation/pro6000-godot-custom-seed*`. The native file dialog itself was not manually exercised.

## Live image quality / original frames (2026-12-09)

- User requested implementation on a new branch after discussing the difference between model, transmitted and displayed resolution. Added native HUD dimensions, JPEG parameters and receive bandwidth; live width/JPEG settings with owner/session checks; a still comparison of an actual original PNG and its matching transport JPEG; zoom, live 1:1 viewing and local original PNG saving.
- Uses one bounded CPU frame cache, on-demand PNG encoding and worker HTTP/image decoding. No inference resolution, model weights or upstream submodule changes. Original RGB integrity is checked with SHA-256; old-session captures are invalidated. No new AI-created assets, video substitutes, VLM, NPC or puzzle logic.
- CPU validation: 41 Python tests on Windows/Linux and 26 Godot protocol/seed checks. Native real-GPU validation switched 256/40 → 512/60 → 832/80 → 256/40 within one session and one model load; verified matching source PNG/transport JPEG, source RGB hash and lossless local save, 1:1 and comparison zoom, continued video, and actual WASD/mouse conditioning after closing the panel. Render FPS at finish 60, process p95 about 16.67 ms, zero JPEG decode errors. These are short functional profile checks, not a sustained high-bandwidth WAN benchmark. Original-frame downloads can briefly reduce video delivery.
- The first screenshot attempt used a child native Window viewport and failed because its readback was empty. Switched to an embedded game panel and captured the main viewport; subsequent native checks passed. A later review also bound frame inspection to the active connection so editing the unconnected endpoint draft cannot redirect captures. No manual dialog interaction is claimed. Evidence is in `validation/pro6000-godot-quality*`.

## Live text events (2026-12-09)

- User requested implementing ongoing text → Apply → subsequent world video changes. Added a separate native instruction field, correlated acknowledgements, distinct model-adoption/frame-arrival states and short Chinese weather templates, retaining free text. No additional runtime LLM/VLM, fake rain/fog overlay or upstream/model changes.
- Reused and extended the existing generation-thread text-cache adapter. Kept one versioned pending condition, discarded superseded/canceled CPU results and recorded immutable condition revisions at actual frame sinks so buffered frames cannot be mislabeled. Added CPU checks for ownership, stale sessions, weather replacement, encoding failures, latest-request replacement and metadata/UI integrity. CPU checks before deployment: 54 Python tests and 10 new Godot event checks.
- Native target validation passed: four live changes, revisions 1–4, one unchanged session and one model load, 557 actual presented frames, zero decode errors, render 60 FPS at completion and process p95 16.67 ms. Apply-to-first-corresponding-frame latency: rain 3,895 ms, dry 4,700 ms, fog 3,941 ms, free text 3,807 ms. Raw PNGs and viewport captures are recorded in `validation/pro6000-godot-events*`.
- Visual inspection is qualified: rain-like streaks/splashes appear but the sky remains mostly blue; the dry sample loses them, fog obscures distant scenery, and the free-text sample reduces the fog without clearly verifying a flock of white birds in the chosen still. No deterministic visual-success claim or automatic VLM judgement is made. Large snapshot downloads temporarily reduce delivered video while the UI continues.
- Extended the real lifecycle check: camera conditioning, live event adoption, Stop, Reset restoring revision zero/original prompt, rejected old-world event and reconnect all passed with one model load. The first native event run stalled waiting for a screenshot draw signal; the test now forces a render for occluded/minimized Windows viewports instead of waiting indefinitely. Remote GitHub fetch timed out; transferred the exact pushed commit through a local Git bundle over the authenticated SSH channel. No credentials or model assets enter Git.

## Local fairy companion (2026-12-09)

- User explicitly expanded the prototype scope to a locally rendered pale-green round cartoon fairy, two flapping wings and a fixed player-relative right-front follow position. Added original procedural Godot 3D geometry/materials, smile/eyes/blush/feet, mirrored wing animation, hover and blinks. No image generator, downloaded character assets, VLM, dialogue, collision or reconstruction was used.
- A transparent local 3D SubViewport composites the reusable character above actual neural video and below the HUD. Its camera-space anchor remains fixed as the camera moves; small visual sway is bounded beneath that anchor. This is not a reconstructed world-space NPC and has no background depth occlusion. A separate studio preview works without GPU inference and is never a replacement world/video source.
- Native local rendering verified alpha coverage, changed wing-pose pixels, camera-relative transforms, mouse pass-through and released movement. The first screenshot comparison ran before transform notifications had flushed and saw identical pixels; sampling subsequent engine frames fixed the test. PRO 6000 live integration passed: 62 real frames, forward/strafe/look conditioning, same-session follow, actual video Pause/Resume and continued wing animation while no new model frames arrived; one model load, zero JPEG errors, render-loop 60 FPS and process p95 16.67 ms. Evidence under `validation/fairy*`; no human manual-playtest claim.
- Existing untracked user weather-reference images under the upstream submodule are preserved and excluded from this change. The pinned submodule, backend, weights and credentials are unchanged.

## Collapsible panels / reference fairy / dialogue UI (2026-12-09)

- User requested two folding panels, a smaller edge-positioned fairy matching an attached reference, and hover/click dialogue with view locking and Enter/button submission. Added collapse headers without discarding settings. Reworked the local 3D fairy with closed-eye curves, a pale green gradient, smaller feet and procedural leaf wings; no image generator or raster character asset was used.
- Added a projected GUI hotspot, hover bubble/highlight, local dialogue card and bounded messages with an integration signal. No AI reply model or external message transmission was added; dialogue text does not alter world prompts. UI immediately freezes presentation and locks camera controls while the existing server Pause runs; resume is scoped to the same world and preserves a pre-existing pause. Reset cancels old dialogue state.
- Local state/input checks and native real-PRO-6000 validation cover panel folding, hover/click, frame-byte freezing, normal W/D text entry, neutral controls, Chinese Enter/Send submission, restore of fold states, rapid close and Reset during dialogue. Render loop 60 FPS at completion, process p95 about 16.67 ms, one model load, zero decode errors. Captures and raw report are under `validation/fairy-dialogue*`. Automated GUI events are not a claim of human manual playtesting.
- Test-driven corrections included replacing manual global-cursor polling with actual GUI hover signals, keeping Send availability synchronized with programmatic/IME drafts, and guarding deferred focus on rapid closure. The user authorized restarting the active world for the real-video test. Existing user images inside the upstream submodule remain untouched and uncommitted.
