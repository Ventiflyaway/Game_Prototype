"""CPU command/conditioning tests only; no substitute game/video source."""
import threading
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from webdemo.engine import Engine
from webdemo.events import WorldPrompts
from webdemo.prompt_updates import LivePromptModel
from webdemo.server import create_app
from test_transport import AdmissionEngine, receive_type


@pytest.mark.parametrize('text', ['', '  ', 1, True, None, 'x' * 2001])
def test_bad_event_does_not_change_pending_state(text):
    prompts = WorldPrompts('a lake and a tree')
    with pytest.raises(ValueError): prompts.apply(text)
    assert prompts.pending() == (0, 'a lake and a tree')


def test_weather_replaces_previous_event_and_preserves_base():
    prompts = WorldPrompts('A lake and a golden tree beneath stars.')
    assert prompts.apply('下雨。')['weather'] == 'rain'
    assert 'Heavy rain' in prompts.pending()[1]
    assert prompts.apply('雨停')['weather'] == 'dry'
    assert 'Heavy rain' not in prompts.pending()[1]
    assert prompts.apply('起雾')['weather'] == 'fog'
    assert 'The rain has stopped' not in prompts.pending()[1]
    assert prompts.apply('The tree glows green')['prompt_revision'] == 4
    assert 'The tree glows green' in prompts.pending()[1]
    assert 'Thick pale' in prompts.pending()[1]
    assert prompts.base == 'A lake and a golden tree beneath stars.'
    assert prompts.snapshot()['applied_prompt_revision'] == 0


class Model:
    def __init__(self): self.refills = []
    def init_crossattn_cache(self, context, cache): self.refills.append((context, cache))
    def __call__(self, **kwargs): return kwargs


class Pipe:
    def __init__(self): self._t5_cache = {}; self.encodes = []; self.during_encode = lambda: None
    def _encode_prompts(self, prompts):
        self.encodes.extend(prompts)
        self.during_encode()
        return [['encoded:' + prompts[0]]]


def setup_model():
    owner = SimpleNamespace(session=7, prompts=WorldPrompts('initial'))
    pipe, base = Pipe(), Model()
    model = LivePromptModel(base, pipe, owner, 7, 'initial')
    return owner, pipe, base, model


def forward(model, chunk, cache):
    return model(current_start=chunk * 4 * 1508, frame_seqlen=1508,
                 context=['initial'], crossattn_cache=cache)


def test_delayed_frames_keep_their_original_condition_and_rollover_keeps_event():
    owner, pipe, base, model = setup_model()
    cache = []
    forward(model, 0, cache)
    original = model.condition_for(0)
    owner.prompts.apply('下雨')
    forward(model, 1, cache)
    assert model.condition_for(0) == original and original['prompt_revision'] == 0
    assert model.condition_for(1)['prompt_revision'] == 1
    assert len(base.refills) == 1
    forward(model, 0, [])  # next rollout initializes a fresh text cache
    assert model.condition_for(0)['prompt_revision'] == 1 and len(base.refills) == 2


def test_superseded_cpu_encoding_is_not_adopted():
    owner, pipe, base, model = setup_model()
    owner.prompts.apply('下雨')
    pipe.during_encode = lambda: owner.prompts.apply('起雾')
    cache = []
    forward(model, 0, cache)
    assert model.condition_for(0)['prompt_revision'] == 0 and not base.refills
    pipe.during_encode = lambda: None
    forward(model, 1, cache)
    assert model.condition_for(1)['prompt_revision'] == 2
    assert owner.prompts.snapshot()['applied_prompt_revision'] == 2


def test_reset_during_encoding_cannot_swap_the_old_gpu_context():
    owner, pipe, base, model = setup_model()
    owner.prompts.apply('下雨')
    def reset():
        owner.session = 8
        owner.prompts = WorldPrompts('new world')
    pipe.during_encode = reset
    forward(model, 0, [])
    assert not base.refills and owner.prompts.pending() == (0, 'new world')


def test_encoding_error_preserves_previous_condition_and_new_request_can_retry():
    owner, pipe, base, model = setup_model()
    owner.prompts.apply('下雨')
    def fail(): raise RuntimeError('Text encoder unavailable')
    pipe.during_encode = fail
    cache = []
    forward(model, 0, cache)
    forward(model, 1, cache)
    assert len(pipe.encodes) == 1 and not base.refills
    assert model.condition_for(1)['prompt_revision'] == 0
    assert owner.prompts.snapshot()['prompt_error_revision'] == 1
    pipe.during_encode = lambda: None
    owner.prompts.apply('雨停')
    forward(model, 2, cache)
    assert model.condition_for(2)['prompt_revision'] == 2


class EventEngine(AdmissionEngine):
    apply_event = Engine.apply_event
    record_prompt_chunk = Engine.record_prompt_chunk

    def __init__(self):
        super().__init__()
        self.lock = threading.RLock()
        self.prompts = WorldPrompts('lake')
        self.prompt_chunks = {}
        self.state = {'phase': 'idle'}

    def start(self, *args):
        session = super().start(*args)
        self.state['phase'] = 'streaming'
        return session


def test_chunk_tags_bounded_and_stale_generation_cannot_write():
    engine = EventEngine()
    engine.session = 4
    for chunk in range(200): engine.record_prompt_chunk(4, chunk, {'prompt_revision': chunk})
    assert len(engine.prompt_chunks) == 128 and 0 not in engine.prompt_chunks
    engine.record_prompt_chunk(3, 300, {'prompt_revision': 99})
    assert 300 not in engine.prompt_chunks
    with pytest.raises(ValueError): engine.apply_event('下雨', 3)
    with pytest.raises(ValueError): engine.apply_event('下雨', 4)  # idle, not streaming


def test_event_owner_session_errors_and_correlation(tmp_path):
    engine = EventEngine()
    with TestClient(create_app(lambda: engine, tmp_path)) as client:
        with client.websocket_connect('/ws') as owner, client.websocket_connect('/ws') as observer:
            receive_type(owner, 'hello'); receive_type(observer, 'hello')
            owner.send_json({'type': 'start'})
            session = receive_type(owner, 'session')['session']
            message = dict(type='command', command='apply_event', request_id=9, session=session, payload={'text': '下雨'})
            observer.send_json(message)
            assert 'error' in receive_type(observer, 'reply')
            owner.send_json(dict(message, session=session-1))
            assert 'error' in receive_type(owner, 'reply')
            owner.send_json(message)
            accepted = receive_type(owner, 'reply')
            assert accepted['request_id'] == 9 and accepted['session'] == session
            assert accepted['result']['prompt_revision'] == 1
            assert len(engine.starts) == 1 and engine.session == session
            owner.send_json(dict(message, payload={'text': ''}))
            assert 'error' in receive_type(owner, 'reply')
            assert engine.prompts.pending()[0] == 1
