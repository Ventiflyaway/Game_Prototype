import io
import math
import threading
from PIL import Image
import pytest
from fastapi.testclient import TestClient
from webdemo.server import create_app
from webdemo.reactor import ControllerSession, validate_pose
from webdemo.uploads import UploadStore
from webdemo.engine import LatestFrames
from webdemo.controls import ResponsiveInputState
from webdemo.prompt_updates import LivePromptModel
from webdemo.events import WorldPrompts


class Engine:
    def __init__(self):
        self.frames = LatestFrames()
        self.session = 0
        self.phase = 'idle'
        self.starts = []
        self.inputs = []
        self.prompt = ''
        self.paused = False
    def start(self, *args, **kwargs):
        self.starts.append((args, kwargs))
        self.session += 1
        self.phase = 'starting'
        return self.session
    def snapshot(self): return dict(phase=self.phase, session=self.session)
    def stop(self): self.phase = 'idle'; self.session += 1
    def close(self): pass
    def release_stale_input(self): pass
    def controller_input(self, *args): self.inputs.append(args)
    def update_prompt(self, p): self.prompt = p
    def set_paused(self, p): self.paused = p
    def heartbeat(self): pass


def reply(ws, request_id):
    for _ in range(20):
        m = ws.receive_json()
        if m['type'] == 'reply' and m['request_id'] == request_id:
            return m
    raise AssertionError('Missing correlated command reply')


def test_reference_start_commands_and_old_owner_isolation(tmp_path):
    engine = Engine()
    with TestClient(create_app(lambda: engine, tmp_path)) as client:
        output = io.BytesIO(); Image.new('RGB', (64, 64)).save(output, 'PNG')
        uploaded = client.post('/api/images', content=output.getvalue()).json()
        with client.websocket_connect('/ws') as first, client.websocket_connect('/ws') as second:
            def command(ws, index, name, payload=None, session=0):
                ws.send_json(dict(type='command', command=name, payload=payload or {}, request_id=index, session=session))
                return reply(ws, index)
            assert 'error' in command(first, 1, 'start')
            for ws in (first, second):
                assert command(ws, 2, 'set_image', {'image': uploaded})['result']['width'] == 832
                command(ws, 3, 'set_prompt', {'prompt': 'A blue lake at night.'})
            sid = command(first, 4, 'start')['result']['session']
            command(first, 5, 'set_move_longitudinal', {'move_longitudinal': 'forward'}, sid)
            command(first, 6, 'set_move_lateral', {'move_lateral': 'strafe_left'}, sid)
            assert engine.inputs[-1][0] == ['KeyA', 'KeyW']
            command(first, 7, 'set_move_longitudinal', {'move_longitudinal': 'idle'}, sid)
            assert engine.inputs[-1][0] == ['KeyA']
            command(first, 8, 'pause', session=sid); assert engine.paused
            command(first, 9, 'resume', session=sid); assert not engine.paused
            command(first, 10, 'set_prompt', {'prompt': 'The golden leaves shake.'}, sid)
            assert engine.prompt == 'The golden leaves shake.'
            sid2 = command(second, 4, 'start')['result']['session']
            assert sid2 > sid
            assert 'error' in command(first, 11, 'pause', session=sid)
            command(first, 12, 'set_prompt', {'prompt': 'Old tab edits its own preset'}, sid)
            assert engine.prompt == 'The golden leaves shake.'
            command(second, 5, 'reset', session=sid2)
            assert engine.phase == 'idle'


@pytest.mark.parametrize('pose', [[0]*5, [0]*18, [math.nan]*6, [True]*6, [10]*6, 'pose'])
def test_untrusted_camera_pose_rejected(pose):
    with pytest.raises(ValueError): validate_pose(pose)


def test_pose_translation_adds_to_walk_and_y_down_becomes_up():
    state = ResponsiveInputState(mode='hold')
    state.update(['KeyW'])
    state.set_camera([0, .08, 0, 0, -1, 0]*4, 5)
    slots, summary = state.sample(1)
    assert all(s['forward'] == .5 and s['vertical'] == 1 and s['yaw'] > 0 for s in slots)
    assert summary['api_pose']
    state.release_all()
    assert not state.sample(2)[1]['api_pose']


def test_live_prompt_refreshes_cross_attention_once_per_chunk():
    class Model:
        def __init__(self): self.refills=[]
        def init_crossattn_cache(self, context, cache): self.refills.append((context, cache))
        def __call__(self, **kwargs): return kwargs
    class Pipe:
        def __init__(self): self._t5_cache={}; self.encodes=[]
        def _encode_prompts(self, p): self.encodes += p; return [['encoded:'+p[0]]]
    class Owner:
        session=7; lock=threading.RLock()
        def __init__(self): self.prompts = WorldPrompts('initial')
        def _set(self, session, **kwargs): pass
    base, pipe, owner = Model(), Pipe(), Owner()
    model = LivePromptModel(base, pipe, owner, 7, 'initial')
    cache=[]
    model(current_start=0, context=['initial'], crossattn_cache=cache)
    owner.prompts.replace('mist')
    assert model(current_start=4, context=['initial'], crossattn_cache=cache)['context'] == ['encoded:mist']
    owner.prompts.replace('wind')
    model(current_start=4, context=['initial'], crossattn_cache=cache)
    assert pipe.encodes == ['mist']  # no mid-chunk conditioning switch
    model(current_start=8, context=['initial'], crossattn_cache=cache)
    assert pipe.encodes == ['mist', 'wind'] and len(base.refills) == 2
    model(current_start=0, context=['initial'], crossattn_cache=[])
    assert len(base.refills) == 3  # fresh rollout must not restore stale K/V
