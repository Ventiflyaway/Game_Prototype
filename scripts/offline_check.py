"""Run upstream generation in this process so actual CUDA peaks can be recorded."""
import json
import runpy
import time
import torch

if __name__ == '__main__':
    torch.cuda.reset_peak_memory_stats()
    start = time.monotonic()
    runpy.run_module('lingbot.generate', run_name='__main__')
    torch.cuda.synchronize()
    print(json.dumps(dict(check='upstream-offline', wall_seconds=time.monotonic()-start,
                         peak_allocated_bytes=torch.cuda.max_memory_allocated(),
                         peak_reserved_bytes=torch.cuda.max_memory_reserved())))
