# Local Reactor-template frontend

Adapted from reactor-team/create-reactor-app, commit
2d7ad165cc45bab166ad4a172050a66a7dca8cd2, templates/lingbot-world-2.
Original source: https://github.com/reactor-team/create-reactor-app/tree/2d7ad165cc45bab166ad4a172050a66a7dca8cd2/templates/lingbot-world-2
The copied template retains Apache-2.0 LICENSE and NOTICE. README.upstream.md
is a historical description of the Reactor cloud version, not setup instructions
for this local adaptation. The repository's model integration retains its
existing CC BY-NC-SA-4.0 license; model licensing is separate from this template.

This version runs against our own FastAPI/LingBot backend. It contains no Reactor
cloud SDK, token-minting route, API key requirement or runtime cloud API calls.

## Build and serve

    cd frontend
    npm ci --legacy-peer-deps
    npm run build

Copy the contents of frontend/out into webdemo/reactor-static, then run the
existing scripts/start_demo.sh. The same 127.0.0.1:8765 SSH forward serves the
page, API and WebSocket. The old page remains at /legacy. Node is needed only
to build, not on the inference server. Generated output and node_modules are
ignored by Git. The root scripts/build_frontend.ps1 automates local packaging.

## Retained and adapted features

- Original controller, layered scene editor, prompt inspector and scene presets.
- Custom uploaded image, own starry-lake and daylight-lake examples.
- WASD two-axis movement, arrow/mouse look, joystick, Q/E roll, orbit.
- Space jump and C crouch, held/prompt/pattern modes, editable motion patterns.
- Per-scene event keys 1-9 and live prompt composition with localStorage edits.
- Four latent steps per chunk, matching this local engine (cloud used three).
- Pause/resume at generation boundaries and seed selection for the next Start.
- Local recording of the NEXT ten seconds; WebM or MP4 depends on browser codec.
  This replaces the cloud-only retrospective clip endpoint.
- Our real playback/inference/memory/resolution/drop/input metrics stay visible.

## Limits

Attention-window and KV/RoPE-reset controls are disabled because the local
engine does not implement the Reactor serving stack's options. A bounded
rollout still returns to its initial image. This frontend migration does not
increase model quality, resolution or inference FPS. Text still conditions an
image-to-video model; automatic text-to-image world creation is not included.
Live prompt updates encode on CPU and refresh text cross-attention K/V at a
chunk boundary; unseen prompts can stall generation while encoding. Camera
translation and jump/crouch remain learned video behavior, not game physics.

The local transport implementation lives in lib/local-model.tsx and the Python
command adapter in ../webdemo/reactor.py. Preserve same-origin checks, bounded
queues, ownership, ACK credits and session IDs when extending them.

## Custom scene start fix (2026-12-03)

Selecting a file and editing the custom prompt creates a local draft. Previously
the lower Start button required server acknowledgements, so it stayed disabled
until the separate Apply custom scene action uploaded and started everything.
Both Start custom scene buttons now submit that draft and start automatically.
Missing connection/image/prompt and in-progress uploads have visible reasons.
The post-upload preview uses the normalized server image, avoiding revocation
of the temporary selected-file blob. Failed reset/prompt/start acknowledgements
stop the sequence instead of optimistically marking generation as started.

Regression checks (Node 24):

    node --test --experimental-strip-types tests/custom-scene-status.test.ts

Three tests passed, plus the production build/type checks. Actual browser
validation selected a JPEG, edited Base prose, clicked the LOWER Start custom
scene button, and reached real local-model warm-up. The resulting normalized
image preview loaded successfully from /api/images rather than a revoked blob.
