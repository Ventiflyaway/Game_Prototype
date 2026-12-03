"""Use the original upstream headless player; only select CPU T5 at construction."""
import json
from pathlib import Path
import sys
import time
import torch

def main():
    from lingbot.play import live
    original = live.build_pipe
    def build(*args, **kwargs):
        pipe = original(*args, **kwargs)
        pipe.t5_cpu = True
        return pipe
    live.build_pipe = build
    from lingbot.cli import cmd_play
    torch.cuda.reset_peak_memory_stats()
    start = time.monotonic()
    result = cmd_play(sys.argv[1:])
    torch.cuda.synchronize()
    print(json.dumps(dict(check='upstream-headless', exit_code=result,
                         wall_seconds=time.monotonic()-start,
                         peak_allocated_bytes=torch.cuda.max_memory_allocated(),
                         peak_reserved_bytes=torch.cuda.max_memory_reserved())))
    raise SystemExit(result)

if __name__ == '__main__':
    main()
