"""Exact allowlist; no 14B transformer weights, tokens, or duplicate cache copies."""
import json
import os
from pathlib import Path
import shutil
from huggingface_hub import HfApi, hf_hub_download

SHARED = {
    'Wan2.1_VAE.pth', 'config.json', 'models_t5_umt5-xxl-enc-bf16.pth',
    'google/umt5-xxl/tokenizer.json', 'google/umt5-xxl/tokenizer_config.json',
    'google/umt5-xxl/special_tokens_map.json', 'google/umt5-xxl/spiece.model',
}

def main():
    root = Path(os.environ['LINGBOT_DATA_ROOT']) / 'models'
    root.mkdir(parents=True, exist_ok=True)
    api, plan = HfApi(), []
    for repo, allow in [('robbyant/lingbot-world-v2-1.3b-causal-fast', None),
                        ('robbyant/lingbot-world-v2-14b-causal-fast', SHARED)]:
        info = api.model_info(repo, files_metadata=True)
        selected = [f for f in info.siblings if (f.rfilename in allow if allow else
                    f.rfilename.endswith('.safetensors') or f.rfilename == 'model.safetensors.index.json')]
        if allow and {f.rfilename for f in selected} != allow:
            raise RuntimeError('Shared asset manifest is incomplete')
        plan.extend(dict(repo=repo, revision=info.sha, file=f.rfilename, size=f.size or 0) for f in selected)
    missing = sum(max(0, p['size'] - ((root / p['repo'].split('/')[-1] / p['file']).stat().st_size
                  if (root / p['repo'].split('/')[-1] / p['file']).exists() else 0)) for p in plan)
    if shutil.disk_usage(root).free < missing + 8 * 1024**3:
        raise RuntimeError('Insufficient disk space: downloads plus 8 GiB reserve required')
    (root / 'download-manifest.json').write_text(json.dumps(plan, indent=2))
    print(f'Downloading {len(plan)} files; missing approximately {missing / 1024**3:.2f} GiB', flush=True)
    for p in plan:
        print(p['repo'], p['file'], flush=True)
        hf_hub_download(p['repo'], p['file'], revision=p['revision'],
                        local_dir=root / p['repo'].split('/')[-1])

if __name__ == '__main__':
    main()
