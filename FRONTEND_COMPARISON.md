# Frontend comparison and migration

Compared with the working tree before feat/reactor-frontend (which already
included the uncommitted image-upload and short-key-tap fixes).

| Feature | Previous local frontend | Reactor reference template | Adapted local branch |
| --- | --- | --- | --- |
| Seed image upload / presets | Yes | Yes | Yes, plus existing lake presets |
| Text prompt | Start/Reset only | Live layered composition | Live chunk-boundary conditioning |
| WASD / arrows / mouse | Yes; mouse drag | Yes; pointer-lock mouse | Retained template controls |
| Touch input | Four movement buttons | Analog joystick and control pads | Template joystick and pads |
| Q/E | Down/up | Roll camera | Roll; Space/C handle vertical motion |
| Jump / crouch / orbit | No | Yes; per-step motion patterns | Adapted to four local latents |
| Events (keys 1-9) | No | Per-scene held prompt clauses | Yes; generated effects are model-dependent |
| Prompt editor / inspector | One textbox; actual prompt disclosure | Layer editor, variants, inspector | Retained; actual applied prompt also shown |
| Saved prompt edits | No | localStorage | Retained |
| Pause / resume | Stop / restart only | Chunk-boundary pause/resume | Chunk-boundary pause/resume |
| Video capture | No | Past clip requested from cloud recorder | Next 10 seconds recorded in browser |
| Seed | Fixed | Editable | Editable for next Start |
| Attention / KV controls | Fixed engine settings | Reactor serving options | Explicitly disabled |
| Real playback / GPU / transport metrics | Yes | Basic session/chunk state | Existing measurements retained |
| Model backend | Own AutoDL GPU | Reactor cloud API by default | Own AutoDL GPU; no Reactor API |

Source: https://github.com/reactor-team/create-reactor-app/tree/2d7ad165cc45bab166ad4a172050a66a7dca8cd2/templates/lingbot-world-2
This is a frontend migration, not an upgrade to the model or its serving
algorithm. It does not remove the finite-rollout reset or implement pure text
world creation. Camera effects do not establish game physics or collision.
