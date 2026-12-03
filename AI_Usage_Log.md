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
