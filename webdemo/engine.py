from __future__ import annotations

import gc
import io
import json
import logging
import math
import os
from pathlib import Path
import queue
import struct
import threading
import time

log = logging.getLogger(__name__)
ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = Path(os.environ.get('LINGBOT_UPSTREAM', ROOT / 'upstream'))
DATA = Path(os.environ.get('LINGBOT_DATA_ROOT', ROOT / '.data'))
SCENES = {'lake': '03', 'wall': '04', 'stonehenge': '01', 'alley': '02', 'castle': '00', 'dragon': '05'}
KEYS = {'KeyW', 'KeyA', 'KeyS', 'KeyD', 'KeyQ', 'KeyE', 'ArrowUp', 'ArrowDown',
        'ArrowLeft', 'ArrowRight', 'ShiftLeft', 'ShiftRight'}


class LatestFrames:
    """A slow network drops old frames rather than blocking the model owner."""
    def __init__(self, capacity=32):
        self.queue = queue.Queue(maxsize=capacity)
        self.dropped = 0

    def put(self, packet):
        while True:
            try:
                self.queue.put_nowait(packet)
                return
            except queue.Full:
                try:
                    self.queue.get_nowait()
                    self.dropped += 1
                except queue.Empty:
                    pass

    def clear(self):
        while True:
            try:
                self.queue.get_nowait()
            except queue.Empty:
                return


def pack_frame(metadata, jpeg):
    header = json.dumps(metadata, allow_nan=False, separators=(',', ':')).encode()
    return struct.pack('!I', len(header)) + header + jpeg


def validate_controls(message):
    keys = message.get('keys', [])
    if not isinstance(keys, list) or len(keys) > 16 or any(k not in KEYS for k in keys):
        raise ValueError('Unknown keyboard control')
    deltas = []
    for name in ('dx', 'dy'):
        value = message.get(name, 0)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or abs(value) > 1200:
            raise ValueError('Mouse delta must be finite and within ±1200 pixels')
        deltas.append(float(value))
    seq = message.get('seq', 0)
    if isinstance(seq, bool) or not isinstance(seq, int) or not 0 <= seq < 2**31:
        raise ValueError('Invalid input sequence')
    return keys, *deltas, seq


class Engine:
    """One pipeline per process, one GPU generation owner, one active browser."""
    def __init__(self):
        self.frames = LatestFrames(16)
        self.jpeg_quality = max(35, min(95, int(os.environ.get('JPEG_QUALITY', '60'))))
        self.stream_width = max(160, min(832, int(os.environ.get('STREAM_WIDTH', '512'))))
        self.commands = queue.Queue(maxsize=1)
        self.lock = threading.RLock()
        self.shutdown = threading.Event()
        self.cancel = threading.Event()
        self.session = 0
        self.control = None
        self.last_input = 0.0
        self.pipe = None
        self.model_loads = 0
        self.state = {'phase': 'idle', 'message': 'Ready to start', 'session': 0}
        self.thread = threading.Thread(target=self._run, name='model-owner', daemon=False)
        self.thread.start()

    def _set(self, epoch, **values):
        with self.lock:
            if epoch == self.session:
                self.state.update(values)

    def snapshot(self):
        with self.lock:
            return dict(self.state, session=self.session, model_loads=self.model_loads,
                        server_buffer=self.frames.queue.qsize(), transport_dropped=self.frames.dropped,
                        jpeg_quality=self.jpeg_quality)

    def _command(self, command):
        while True:
            try:
                self.commands.put_nowait(command)
                return
            except queue.Full:
                try:
                    self.commands.get_nowait()
                except queue.Empty:
                    pass

    def start(self, scene, prompt):
        if scene not in SCENES:
            raise ValueError('Unknown scene')
        if not isinstance(prompt, str) or len(prompt) > 2000:
            raise ValueError('Prompt must contain at most 2000 characters')
        with self.lock:
            self.session += 1
            session = self.session
            self.cancel.set()
            if self.control:
                self.control.release_all()
            self.frames.clear()
            self.state = {'phase': 'starting', 'message': 'Waiting for model owner', 'session': session}
            self._command((session, scene, prompt.strip()))
            return session

    def stop(self):
        with self.lock:
            self.session += 1
            self.cancel.set()
            if self.control:
                self.control.release_all()
            self.control = None
            self.frames.clear()
            self.state = {'phase': 'idle', 'message': 'Stopped; model remains loaded', 'session': self.session}
            self._command(None)

    def input(self, message):
        keys, dx, dy, seq = validate_controls(message)
        with self.lock:
            if message.get('session') != self.session or self.control is None:
                return
            self.last_input = time.monotonic()
            self.control.update(keys, dx, dy, seq=seq)

    def release_stale_input(self):
        with self.lock:
            if self.control and time.monotonic() - self.last_input > 1.5:
                self.control.release_all()

    def _build(self):
        from lingbot.play.live import build_pipe
        ckpt = os.environ.get('LINGBOT_CKPT', str(DATA / 'models/lingbot-world-v2-1.3b-causal-fast'))
        assets = os.environ.get('LINGBOT_ASSETS', str(DATA / 'models/lingbot-world-v2-14b-causal-fast'))
        pipe = build_pipe(ckpt, assets, preset='fast')
        # The upstream live builder constructs T5 lazily, so this precedes encoding.
        pipe.t5_cpu = True
        self.model_loads += 1
        return pipe

    def _run(self):
        while not self.shutdown.is_set():
            try:
                command = self.commands.get(timeout=.2)
            except queue.Empty:
                continue
            if command is None or self.shutdown.is_set():
                continue
            session, scene, prompt = command
            with self.lock:
                if session != self.session:
                    continue
                self.cancel.clear()
            source = None
            pump = None
            started = time.monotonic()
            try:
                if self.pipe is None:
                    self._set(session, phase='loading', message='Loading model once; T5 stays on CPU')
                    self.pipe = self._build()
                if self.cancel.is_set() or session != self.session:
                    continue
                import torch
                from PIL import Image
                from lingbot.play.control import InputState
                from lingbot.play.live import LiveSource, output_size
                path = UPSTREAM / 'examples' / SCENES[scene]
                image = Image.open(path / 'image.jpg').convert('RGB')
                prompt = prompt or (path / 'prompt.txt').read_text().strip()
                control = InputState(mode='hold')
                with self.lock:
                    if session != self.session:
                        continue
                    self.control = control
                    self.last_input = time.monotonic()
                torch.cuda.reset_peak_memory_stats()
                width, height = output_size(*image.size)
                self._set(session, phase='warming', message='Warming compiled pipeline', width=width, height=height)
                source = LiveSource(self.pipe, image, str(path), prompt, frame_num=361, chunk_size=4,
                                    width=width, height=height, loop=True, control=control,
                                    max_chunks_queued=2, pool_chunks=4)
                finished = threading.Event()

                def encode_frames():
                    first_sent = None
                    try:
                        for frame in source.frames():
                            if self.cancel.is_set() or session != self.session:
                                break
                            if not source.ready.is_set():
                                continue
                            last = source.timing_rows[-1] if source.timing_rows else {}
                            interval = last.get('s_per_chunk')
                            interval = interval if interval and math.isfinite(interval) and interval > 0 else None
                            applied = next((s for c, s in reversed(control.consumed) if c == frame.chunk), {})
                            metadata = {
                                'session': session, 'chunk': frame.chunk, 'index': frame.idx,
                                'frame_id': frame.frame_id, 'rollout': source.rollouts,
                                'chunk_ms': interval * 1000 if interval else None,
                                'generation_fps': 16 / interval if interval else None,
                                'frame_ready_ms': (frame.t_ready - frame.chunk_gen_start) * 1000,
                                'gpu_allocated_gib': torch.cuda.memory_allocated() / 1024**3,
                                'gpu_reserved_gib': torch.cuda.memory_reserved() / 1024**3,
                                'gpu_peak_allocated_gib': torch.cuda.max_memory_allocated() / 1024**3,
                                'source_dropped_groups': source.dropped_chunks,
                                'model_width': width, 'model_height': height,
                                'applied': applied,
                            }
                            buffer = io.BytesIO()
                            rgb = Image.fromarray(frame.rgb)
                            if rgb.width > self.stream_width:
                                stream_height = max(2, 2 * round(rgb.height * self.stream_width / rgb.width / 2))
                                rgb = rgb.resize((self.stream_width, stream_height), Image.Resampling.BILINEAR)
                            rgb.save(buffer, 'JPEG', quality=self.jpeg_quality)
                            if self.cancel.is_set() or session != self.session:
                                break
                            jpeg = buffer.getvalue()
                            metadata['jpeg_bytes'] = len(jpeg)
                            self.frames.put((session, frame.frame_id, pack_frame(metadata, jpeg)))
                            if first_sent is None:
                                first_sent = time.monotonic() - started
                            self._set(session, phase='streaming', message='Live model inference',
                                      startup_seconds=first_sent, **metadata)
                    except Exception as exc:
                        log.exception('Frame transport failed')
                        self._set(session, phase='error', message=str(exc))
                        self.cancel.set()
                    finally:
                        finished.set()

                pump = threading.Thread(target=encode_frames, name='jpeg-producer')
                pump.start()
                while not self.cancel.wait(.1) and not finished.is_set() and not self.shutdown.is_set():
                    self.release_stale_input()
                    self._set(session, warm_progress=source.warm_progress, warm_chunks=source.warm_chunks)
                if source.error:
                    self._set(session, phase='error', message=str(source.error))
                elif finished.is_set() and not self.cancel.is_set():
                    self._set(session, phase='idle', message='Generation ended')
            except Exception as exc:
                log.exception('Model session failed')
                self._set(session, phase='error', message=f'{type(exc).__name__}: {exc}')
            finally:
                # Do not replace pipeline hooks until both original GPU/host threads have exited.
                if source is not None:
                    source.close(timeout=.2)
                    while source._gen.is_alive() or source._host.is_alive():
                        source._gen.join(.5)
                        source._host.join(.5)
                    if pump:
                        pump.join()
                    self.pipe.frame_sink = self.pipe.pose_provider = self.pipe.chunk_gate = None
                source = pump = None
                with self.lock:
                    if session == self.session:
                        self.control = None
                gc.collect()

    def close(self):
        self.shutdown.set()
        self.stop()
        self.thread.join()
