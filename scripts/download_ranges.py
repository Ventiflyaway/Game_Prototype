"""Public model/artifact range downloader for slow AutoDL connections.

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
import time
import urllib.request
import urllib.parse


def modelscope_urls(plan):
    """Accept alternate LFS locations only when public metadata matches the pinned HF hash."""
    locations = {}
    for repo in sorted({p['repo'] for p in plan if p.get('sha256')}):
        owner, name = repo.split('/', 1)
        ms_repo = ('Robbyant' if owner.lower() == 'robbyant' else owner) + '/' + name
        url = f'https://modelscope.cn/api/v1/models/{ms_repo}/repo/files?Revision=master&Recursive=true'
        with urllib.request.urlopen(url, timeout=30) as response:
            metadata = json.load(response)
        if metadata.get('Code') != 200:
            raise RuntimeError('ModelScope manifest unavailable: ' + repo)
        files = {item['Path']: item for item in metadata['Data']['Files'] if item.get('Type') == 'blob'}
        for p in (p for p in plan if p['repo'] == repo and p.get('sha256')):
            item = files.get(p['file'], {})
            if item.get('Size') != p['size'] or item.get('Sha256') != p['sha256'] or not item.get('Revision'):
                raise RuntimeError('ModelScope asset does not match pinned SHA256: ' + p['file'])
            locations[(repo, p['file'])] = (
                f"https://modelscope.cn/models/{ms_repo}/resolve/{urllib.parse.quote(item['Revision'], safe='')}/"
                + urllib.parse.quote(p['file'])
            )
    print('ModelScope SHA256 metadata matched', len(locations), 'pinned LFS assets', flush=True)
    return locations

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, default=Path(__file__).resolve().parents[1] / 'validation/model-manifest.json')
    parser.add_argument('--workers', type=int, default=16, choices=range(1, 129),
                        help='Bounded range-request concurrency (default 16; up to 128 for high-latency links)')
    parser.add_argument('--large-endpoint', default='https://huggingface.co')
    parser.add_argument('--small-endpoint', default='https://huggingface.co')
    parser.add_argument('--fallback-large-endpoint', help='Optional endpoint retried after the primary fails')
    parser.add_argument('--attempts', type=int, default=4, choices=range(1, 9))
    parser.add_argument('--modelscope', action='store_true', help='Prefer official ModelScope LFS assets after matching the pinned SHA256 manifest')
    parser.add_argument('--output-root', type=Path, help='Override the default data-disk models directory')
    parser.add_argument('--include-file', action='append', help='Select exact filenames from the manifest (repeatable)')
    parser.add_argument('--segment-mib', type=int, default=32, choices=(1, 2, 4, 8, 16, 32, 64),
                        help='Range size; smaller segments retain more progress on unstable links')
    args = parser.parse_args()
    root = (args.output_root or (Path(os.environ['LINGBOT_DATA_ROOT']) / 'models')).resolve()
    root.mkdir(parents=True, exist_ok=True)
    plan = json.loads(args.manifest.read_text())
    if args.include_file:
        selected = set(args.include_file)
        if not selected <= {p['file'] for p in plan}:
            raise ValueError('Requested file is absent from the pinned manifest')
        plan = [p for p in plan if p['file'] in selected]
    alternate_urls = modelscope_urls(plan) if args.modelscope else {}
    journal = root / 'range-progress.json'
    state = json.loads(journal.read_text()) if journal.exists() else {}
    lock, jobs = threading.Lock(), []
    segment_size = args.segment_mib * 1024**2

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
        if args.segment_mib != 32:
            key += f'#segment-mib={args.segment_mib}'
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
        for attempt in range(args.attempts):
            try:
                endpoint = args.fallback_large_endpoint if attempt and args.fallback_large_endpoint else args.large_endpoint
                base_url = p.get('url') or (alternate_urls.get((p['repo'], p['file'])) if attempt % 2 == 0 else None)
                base_url = base_url or f"{endpoint.rstrip('/')}/{p['repo']}/resolve/{p['revision']}/{p['file']}"
                url = f'{base_url}?download=true&range_start={start}'
                request = urllib.request.Request(url, headers={'Range': f'bytes={start}-{end}'})
                with urllib.request.urlopen(request, timeout=30) as response:
                    ranged = response.status == 206 and response.headers.get('Content-Range', '').startswith(f'bytes {start}-{end}/')
                    complete = (response.status == 200 and start == 0 and end == p['size'] - 1
                                and response.headers.get('Content-Length') == str(p['size']))
                    if not (ranged or complete):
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
            except Exception as exc:
                # Report only public manifest coordinates/error types, never signed redirect URLs.
                print('Range retry', p['file'], start, type(exc).__name__, getattr(exc, 'code', ''), flush=True)
                if attempt + 1 == args.attempts:
                    raise
                time.sleep(min(8, 2**attempt))

    failures = []
    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = [pool.submit(download, job) for job in jobs]
        try:
            for future in as_completed(futures):
                try:
                    future.result()
                except Exception as exc:
                    failures.append(type(exc).__name__)
        except BaseException:
            for future in futures:
                future.cancel()
            raise
    if failures:
        raise RuntimeError(f'{len(failures)} ranges failed; successful ranges are journaled. Rerun to resume.')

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
