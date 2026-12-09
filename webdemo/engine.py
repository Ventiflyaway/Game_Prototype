from __future__ import annotations

import gc
import hashlib
import json
import logging
import math
import os
from pathlib import Path
import queue
import struct
import sys
import threading
import time

from .quality import FrameTransport
from .events import WorldPrompts

log = logging.getLogger(__name__)
ROOT = Path(__file__).resolve().parents[1]
UPSTREAM = Path(os.environ.get('LINGBOT_UPSTREAM', ROOT / 'upstream'))
DATA = Path(os.environ.get('LINGBOT_DATA_ROOT', ROOT / '.data'))
SCENES = {'lake': '03', 'wall': '04', 'stonehenge': '01', 'alley': '02', 'castle': '00', 'dragon': '05'}
STARRY_PROMPT = "An immense blue lake stretches to the horizon beneath a starry night sky. A single tree with golden leaves stands in the water, its crown illuminated by soft heavenly light. Stars and golden light reflect on gentle ripples. A soft wind stirs the leaves."
SCENES['starry'] = '03'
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
        self.transport = FrameTransport(max(160, min(832, int(os.environ.get('STREAM_WIDTH', '512')))),
                                        max(35, min(95, int(os.environ.get('JPEG_QUALITY', '60')))))
        self.commands = queue.Queue(maxsize=1)
        self.lock = threading.RLock()
        self.shutdown = threading.Event()
        self.cancel = threading.Event()
        self.session = 0
        self.control = None
        self.last_input = 0.0
        self.received_keys = []
        self.pipe = None
        self.model_loads = 0
        self.paused = threading.Event()
        self.prompts = WorldPrompts()
        self.prompt_chunks = {}
        self.controller_pose = []
        self.controller_rotation = 5.0
        self.state = {'phase': 'idle', 'message': 'Ready to start', 'session': 0}
        self.thread = threading.Thread(target=self._run, name='model-owner', daemon=False)
        self.thread.start()

    def _set(self, epoch, **values):
        with self.lock:
            if epoch == self.session:
                self.state.update(values)

    def snapshot(self):
        with self.lock:
            snapshot = dict(self.state, session=self.session, model_loads=self.model_loads,
                        server_buffer=self.frames.queue.qsize(), transport_dropped=self.frames.dropped,
                        **self.transport.settings(),
                        **self.prompts.snapshot(),
                        paused=self.paused.is_set(), camera_pose_active=bool(self.controller_pose),
                        received_keys=self.received_keys if time.monotonic()-self.last_input < 1.5 else [],
                        input_seq=getattr(self.control, 'seq', 0))
            # Keep memory truthful during load/warm-up and after Stop retains the model.
            # Reading counters must not import torch or initialize CUDA on idle health checks.
            cuda = getattr(sys.modules.get('torch'), 'cuda', None)
            if cuda and getattr(cuda, 'is_initialized', lambda: False)():
                snapshot.update(gpu_allocated_gib=cuda.memory_allocated() / 1024**3,
                                gpu_reserved_gib=cuda.memory_reserved() / 1024**3,
                                gpu_peak_allocated_gib=cuda.max_memory_allocated() / 1024**3)
            return snapshot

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

    def start(self, scene, prompt, image_path=None, seed=42):
        if scene not in SCENES:
            raise ValueError('Unknown scene')
        if not isinstance(prompt, str) or len(prompt) > 12000:
            raise ValueError('Prompt must contain at most 12000 characters')
        with self.lock:
            self.session += 1
            session = self.session
            self.transport.clear(session)
            self.cancel.set()
            self.paused.clear()
            self.prompts = WorldPrompts(prompt.strip())
            self.prompt_chunks.clear()
            self.controller_pose = []
            if self.control:
                self.control.release_all()
            self.frames.clear()
            self.received_keys = []
            self.state = {'phase': 'starting', 'message': 'Waiting for model owner', 'session': session}
            self._command((session, scene, prompt.strip(), image_path, seed))
            return session

    def stop(self):
        with self.lock:
            self.session += 1
            self.transport.clear(self.session)
            self.prompts = WorldPrompts()
            self.prompt_chunks.clear()
            self.cancel.set()
            self.paused.clear()
            self.controller_pose = []
            if self.control:
                self.control.release_all()
            self.control = None
            self.received_keys = []
            self.frames.clear()
            self.state = {'phase': 'idle', 'message': 'Stopped; model remains loaded', 'session': self.session}
            self._command(None)

    def set_quality(self, width, quality, session):
        with self.lock:
            if session != self.session:
                raise ValueError('World changed; apply quality again')
            settings = self.transport.configure(width, quality)
            self.frames.clear()
            return settings

    def input(self, message):
        keys, dx, dy, seq = validate_controls(message)
        with self.lock:
            if message.get('session') != self.session:
                return
            self.last_input = time.monotonic()
            self.received_keys = sorted(set(keys))
            if self.control is not None:
                self.control.update(keys, dx, dy, seq=seq)

    def release_stale_input(self):
        with self.lock:
            if self.control and time.monotonic() - self.last_input > 1.5:
                self.control.release_all()
                self.controller_pose = []

    def update_prompt(self, prompt):
        with self.lock:
            self.prompts.replace(prompt)

    def apply_event(self, text, session):
        with self.lock:
            if session != self.session or self.state.get('phase') != 'streaming':
                raise ValueError('Wait for live video in this world before applying a change')
            return dict(self.prompts.apply(text), session=self.session)

    def record_prompt_chunk(self, session, chunk, condition):
        with self.lock:
            if session == self.session:
                self.prompt_chunks[chunk] = dict(condition)
                while len(self.prompt_chunks) > 128:
                    self.prompt_chunks.pop(next(iter(self.prompt_chunks)))

    def set_paused(self, paused):
        with self.lock:
            if paused:
                self.paused.set()
                if self.control:
                    self.control.release_all()
                self.received_keys = []
                self.controller_pose = []
            else:
                self.paused.clear()

    def controller_input(self, keys, pose, rotation):
        with self.lock:
            self.last_input = time.monotonic()
            self.received_keys = keys
            self.controller_pose, self.controller_rotation = list(pose), rotation
            if self.control:
                self.control.update(keys)
                self.control.set_camera(pose, rotation)

    def heartbeat(self):
        with self.lock:
            self.last_input = time.monotonic()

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
            session, scene, prompt, image_path, seed = command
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
                from .controls import ResponsiveInputState
                from lingbot.play.live import LiveSource, output_size
                path = UPSTREAM / 'examples' / SCENES[scene]
                seed_path = image_path or (ROOT / 'webdemo/static/assets/starry-lake.jpg' if scene == 'starry' else path / 'image.jpg')
                image = Image.open(seed_path).convert('RGB')
                prompt = prompt or ('Explore this scene naturally with coherent camera motion and preserve its appearance.' if image_path else STARRY_PROMPT if scene == 'starry' else (path / 'prompt.txt').read_text().strip())
                control = ResponsiveInputState(mode='hold')
                with self.lock:
                    if session != self.session:
                        continue
                    self.control = control
                    self.prompts.set_base(prompt)
                    if time.monotonic()-self.last_input < 1.5:
                        control.update(self.received_keys)
                        control.set_camera(self.controller_pose, self.controller_rotation)
                    self.last_input = time.monotonic()
                torch.cuda.reset_peak_memory_stats()
                width, height = output_size(*image.size)
                self._set(session, phase='warming', message='Warming compiled pipeline', width=width, height=height,
                          active_prompt=prompt, prompt_sha256=hashlib.sha256(prompt.encode()).hexdigest(),
                          seed_source='upload' if image_path else scene,
                          seed_sha256=hashlib.sha256(Path(seed_path).read_bytes()).hexdigest())
                from .prompt_updates import LivePromptModel
                original_model = self.pipe.model
                prompt_model = LivePromptModel(original_model, self.pipe, self, session, prompt)
                self.pipe.model = prompt_model
                owner = self

                class PromptSource(LiveSource):
                    def _sink(source_self, chunk_id, *args, **kwargs):
                        owner.record_prompt_chunk(session, source_self._chunk_base + chunk_id,
                                                  prompt_model.condition_for(chunk_id))
                        return super()._sink(chunk_id, *args, **kwargs)
                # LiveSource calls this through chunk_gate on the generation thread.
                def pause_gate():
                    while self.paused.is_set() and not self.cancel.wait(.1) and session == self.session:
                        pass
                source = PromptSource(self.pipe, image, str(path), prompt, frame_num=361, chunk_size=4, seed=seed,
                                    width=width, height=height, loop=True, control=control,
                                    max_chunks_queued=2, pool_chunks=4)
                source.throttle = pause_gate
                native_gate = source._chunk_gate
                def local_gate(chunk_id):
                    native_gate(chunk_id)
                    # Upstream's throttle begins only after warm-up. Respect
                    # Pause during warm-up as well, at the next chunk boundary.
                    pause_gate()
                self.pipe.chunk_gate = local_gate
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
                            with self.lock:
                                condition = dict(self.prompt_chunks.get(frame.chunk, {'prompt_revision': -1}))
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
                                **condition,
                            }
                            jpeg, metadata = self.transport.encode(Image.fromarray(frame.rgb), metadata)
                            if self.cancel.is_set() or session != self.session:
                                break
                            with self.lock:
                                if session != self.session or metadata['quality_revision'] != self.transport.settings()['quality_revision']:
                                    continue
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
                if self.pipe is not None and hasattr(self.pipe.model, 'engine'):
                    self.pipe.model = self.pipe.model.model
                source = pump = None
                with self.lock:
                    if session == self.session:
                        self.control = None
                gc.collect()

    def close(self):
        self.shutdown.set()
        self.stop()
        self.thread.join()
