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
