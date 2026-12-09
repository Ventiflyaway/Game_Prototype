# Project rules

Build the minimum interactive LingBot-World frontend requested for the current milestone (browser or Godot).
Keep the upstream model as a pinned submodule; put integration code outside it.
Never replace live model inference with a replay or a synthetic frame source.
Run a real offline MP4 and upstream headless interaction before frontend integration.
Measure latency, playback and memory separately; never copy upstream benchmark numbers as local results.
Use a single model owner and bounded queues. Stop and join generation before resetting hooks.
Bind to loopback and access through SSH forwarding. Do not log credentials.
Store weights, venvs, caches and recordings on the data disk; exclude them from Git.
Use isolated environments; ask before destructive changes or replacing system software.
Document failed stages honestly. Do not mark the milestone complete without live GPU validation.
