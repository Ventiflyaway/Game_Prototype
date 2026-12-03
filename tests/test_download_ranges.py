"""Transport tests only: no stand-in model or demo frames are involved."""
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
import threading

SCRIPT = Path(__file__).resolve().parents[1] / 'scripts/download_ranges.py'
PAYLOAD = bytes(range(256)) * 1024

@contextmanager
def asset_server():
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            start, end = map(int, self.headers['Range'][6:].split('-'))
            self.send_response(206)
            self.send_header('Content-Range', f'bytes {start}-{end}/{len(PAYLOAD)}')
            self.send_header('Content-Length', str(end - start + 1))
            self.end_headers()
            self.wfile.write(PAYLOAD[start:end + 1])
        def log_message(self, *args):
            pass
    server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f'http://127.0.0.1:{server.server_port}'
    finally:
        server.shutdown()
        thread.join()
        server.server_close()

def run_download(tmp_path, digest):
    manifest = tmp_path / 'manifest.json'
    manifest.write_text(json.dumps([dict(repo='test/model', revision='pinned', file='weights.bin',
                                         size=len(PAYLOAD), sha256=digest)]))
    with asset_server() as endpoint:
        return subprocess.run([sys.executable, str(SCRIPT), '--manifest', str(manifest),
                               '--workers', '2', '--large-endpoint', endpoint],
                              env=dict(os.environ, LINGBOT_DATA_ROOT=str(tmp_path)),
                              capture_output=True, text=True, timeout=15)

def test_complete_file_matches_manifest(tmp_path):
    result = run_download(tmp_path, hashlib.sha256(PAYLOAD).hexdigest())
    assert result.returncode == 0, result.stderr
    assert (tmp_path / 'models/model/weights.bin').read_bytes() == PAYLOAD
    assert 'WEIGHTS_READY' in result.stdout

def test_corrupt_download_is_never_promoted(tmp_path):
    result = run_download(tmp_path, '0' * 64)
    assert result.returncode != 0
    assert 'SHA256 mismatch' in result.stderr
    assert not (tmp_path / 'models/model/weights.bin').exists()
