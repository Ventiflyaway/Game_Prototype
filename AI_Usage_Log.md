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

Update this log with final implementation, actual test results and any subsequent human changes.
