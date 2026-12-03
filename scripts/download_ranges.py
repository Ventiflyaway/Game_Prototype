"""Public-model range downloader for slow AutoDL connections.

Uses a pinned manifest, bounded concurrency, restart journal, and full SHA256 checks.
For gated models use download_models.py with an authenticated official HF client.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
import os
from pathlib import Path
import shutil
import threading
import urllib.request

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, default=Path(__file__).resolve().parents[1] / 'validation/model-manifest.json')
    parser.add_argument('--workers', type=int, default=16, choices=range(1, 33))
    parser.add_argument('--large-endpoint', default='https://huggingface.co')
    parser.add_argument('--small-endpoint', default='https://huggingface.co')
    args = parser.parse_args()
    root = (Path(os.environ['LINGBOT_DATA_ROOT']) / 'models').resolve()
    root.mkdir(parents=True, exist_ok=True)
    plan = json.loads(args.manifest.read_text())
    journal = root / 'range-progress.json'
    state = json.loads(journal.read_text()) if journal.exists() else {}
    lock, jobs = threading.Lock(), []
    segment_size = 32 * 1024**2

    def destination(p):
        path = (root / p['repo'].split('/')[-1] / p['file']).resolve()
        if not path.is_relative_to(root):
            raise ValueError('Manifest path escapes model directory')
        path.parent.mkdir(parents=True, exist_ok=True)
        return path

    def save():
        temp = journal.with_suffix('.tmp')
        temp.write_text(json.dumps(state))
        temp.replace(journal)

    missing = sum(p['size'] for p in plan if not destination(p).exists())
    # A resumed sparse file has already allocated some of the needed disk blocks.
    allocated = sum((destination(p).with_suffix('.ranged').stat().st_blocks * 512)
                    for p in plan if destination(p).with_suffix('.ranged').exists())
    if shutil.disk_usage(root).free < max(0, missing - allocated) + 8 * 1024**3:
        raise RuntimeError('Downloads require an additional 8 GiB reserve')

    for p in plan:
        dest = destination(p)
        if dest.exists() and dest.stat().st_size == p['size']:
            continue
        if not p.get('sha256'):
            url = f"{args.small_endpoint.rstrip('/')}/{p['repo']}/resolve/{p['revision']}/{p['file']}"
            with urllib.request.urlopen(url, timeout=30) as response:
                data = response.read()
            if len(data) != p['size']:
                raise RuntimeError('Size mismatch: ' + p['file'])
            json.loads(data)  # all Git-stored shared files in this manifest are JSON
            temp = dest.with_suffix('.small-partial')
            temp.write_bytes(data)
            temp.replace(dest)
            continue
        key = p['repo'] + '/' + p['revision'] + '/' + p['file']
        temp = dest.with_suffix('.ranged')
        if key not in state:
            state[key] = []
            with temp.open('wb') as stream:
                stream.truncate(p['size'])
        elif not temp.exists():
            raise RuntimeError('Journal exists but partial data is missing: ' + p['file'])
        for start in range(0, p['size'], segment_size):
            if start not in state[key]:
                jobs.append((p, key, temp, start, min(p['size'] - 1, start + segment_size - 1)))
    save()

    def download(job):
        p, key, temp, start, end = job
        for attempt in range(2):
            try:
                url = f"{args.large_endpoint.rstrip('/')}/{p['repo']}/resolve/{p['revision']}/{p['file']}?download=true&range_start={start}"
                request = urllib.request.Request(url, headers={'Range': f'bytes={start}-{end}'})
                with urllib.request.urlopen(request, timeout=30) as response:
                    if response.status != 206 or not response.headers.get('Content-Range', '').startswith(f'bytes {start}-{end}/'):
                        raise RuntimeError('Server did not honor requested range')
                    pos = start
                    with temp.open('r+b', buffering=0) as stream:
                        stream.seek(start)
                        while pos <= end:
                            block = response.read(min(1024**2, end - pos + 1))
                            if not block:
                                break
                            stream.write(block)
                            pos += len(block)
                    if pos != end + 1:
                        raise RuntimeError('Truncated range')
                with lock:
                    state[key].append(start)
                    save()
                print('Downloaded', p['file'], start, end, flush=True)
                return
            except Exception:
                if attempt:
                    raise

    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = [pool.submit(download, job) for job in jobs]
        try:
            for future in as_completed(futures):
                future.result()
        except BaseException:
            for future in futures:
                future.cancel()
            raise

    for p in plan:
        dest = destination(p)
        temp = dest.with_suffix('.ranged')
        candidate = dest if dest.exists() else temp
        if candidate.stat().st_size != p['size']:
            raise RuntimeError('Final size mismatch: ' + p['file'])
        if p.get('sha256'):
            digest = hashlib.sha256()
            with candidate.open('rb') as stream:
                for block in iter(lambda: stream.read(8 * 1024**2), b''):
                    digest.update(block)
            if digest.hexdigest() != p['sha256']:
                raise RuntimeError('SHA256 mismatch: ' + p['file'])
        if candidate == temp:
            temp.replace(dest)
        print('Verified', p['file'], flush=True)
    print('WEIGHTS_READY', flush=True)

if __name__ == '__main__':
    main()
