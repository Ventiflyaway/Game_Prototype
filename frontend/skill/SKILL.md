---
name: building-local-lingbot-frontends
description: Extend the locally adapted Reactor LingBot World 2 frontend without reintroducing cloud dependencies.
---
# Local adaptation rules

User authorization to reuse the template with AutoDL takes precedence over the
upstream cloud SDK/auth instructions. This app deliberately replaces that SDK
with lib/local-model.tsx; no Reactor API key or cloud service is involved.

Keep all steering in LingbotWorldController and its single sendCameraPoseChunk
sender. CHUNK_LATENTS is four. Keep prompt changes in recomputePromptAndSend
and preserve the layered editor, inspector and localStorage override store.

The provider owns a local WebSocket; commands have correlated request IDs and
all video is actual model JPEG frames. Preserve session checks, ACK credits,
bounded decode queues, input release on blur/hidden/reset and owner isolation.
Python webdemo/reactor.py validates commands. Live text changes rebuild T5
cross-attention conditioning on the generation owner through prompt_updates.py.
Do not edit the pinned model submodule. Pause blocks only at chunk boundaries.

Local recording captures the next ten seconds from the displayed canvas.
Never call Reactor clip/token APIs. Keep attention/KV controls disabled until
implemented and tested on the actual local inference engine.

Build with npm run build; validate commands and lifecycle with root pytest.
Then test with actual GPU frames: start, movement, prompt edit, pause/resume,
record/download, reset and reconnect. Do not report GPU validation from a mock.
Retain the frontend Apache-2.0 LICENSE/NOTICE and pinned source attribution.
