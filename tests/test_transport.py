"""CPU protocol/admission tests. Actual inference is validated separately on the GPU."""
import json
import math
import struct
import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect
from webdemo.engine import LatestFrames, pack_frame, validate_controls
from webdemo.server import create_app


def test_slow_consumer_keeps_newest_frames():
    frames = LatestFrames(2)
    for value in range(5):
        frames.put(value)
    assert frames.queue.qsize() == 2
    assert [frames.queue.get_nowait(), frames.queue.get_nowait()] == [3, 4]
    assert frames.dropped == 3


def test_frame_envelope_is_length_delimited():
    packet = pack_frame({'session': 4, 'chunk': 7}, b'encoded-rgb-frame')
    length, = struct.unpack('!I', packet[:4])
    assert json.loads(packet[4:4+length]) == {'session': 4, 'chunk': 7}
    assert packet[4+length:] == b'encoded-rgb-frame'


@pytest.mark.parametrize('message', [
    {'keys': ['Delete']}, {'keys': 'KeyW'}, {'dx': math.nan},
    {'dy': math.inf}, {'dx': 5000}, {'seq': True}, {'seq': -1},
])
def test_invalid_input_cannot_reach_camera(message):
    with pytest.raises(ValueError):
        validate_controls(message)


class AdmissionEngine:
    """No model and no frame source: tests lifecycle messages only."""
    def __init__(self):
        self.frames = LatestFrames()
        self.session = 0
        self.starts = []
        self.stops = 0
        self.closed = False
    def snapshot(self):
        return dict(phase='idle', session=self.session, model_loads=0)
    def start(self, scene, prompt):
        if scene not in ('lake', 'dragon'):
            raise ValueError('Unknown scene')
        self.starts.append((scene, prompt))
        self.session += 1
        return self.session
    def stop(self):
        self.stops += 1
    def input(self, message):
        validate_controls(message)
    def release_stale_input(self):
        pass
    def close(self):
        self.closed = True


def receive_type(ws, kind):
    for _ in range(10):
        message = ws.receive_json()
        if message['type'] == kind:
            return message
    raise AssertionError(f'Missing {kind}')


def test_start_reset_owner_transfer_and_disconnect_cleanup():
    engine = AdmissionEngine()
    with TestClient(create_app(lambda: engine)) as client:
        with client.websocket_connect('/ws') as first:
            receive_type(first, 'hello')
            first.send_json({'type': 'start', 'scene': 'dragon', 'prompt': 'Test prompt'})
            assert receive_type(first, 'session')['session'] == 1
            # Idle tabs may connect, but do not consume frames or stop the owner's world.
            with client.websocket_connect('/ws') as second:
                receive_type(second, 'hello')
            assert engine.stops == 0
            first.send_json({'type': 'reset'})
            assert receive_type(first, 'session')['session'] == 2
            first.send_json({'type': 'input', 'keys': ['bad']})
            assert 'keyboard' in receive_type(first, 'warning')['message']
        assert engine.starts == [('dragon', 'Test prompt')] * 2
        assert engine.stops >= 1
        with client.websocket_connect('/ws') as next_owner:
            receive_type(next_owner, 'hello')
    assert engine.closed


def test_start_transfers_control_and_old_tab_cannot_stop_new_owner():
    engine = AdmissionEngine()
    with TestClient(create_app(lambda: engine)) as client:
        with client.websocket_connect('/ws') as first, client.websocket_connect('/ws') as second:
            receive_type(first,'hello'); receive_type(second,'hello')
            first.send_json({'type':'start'})
            assert receive_type(first,'session')['session']==1
            second.send_json({'type':'start'})
            assert receive_type(second,'session')['session']==2
            first.send_json({'type':'stop'})
            first.send_json({'type':'invalid'})
            receive_type(first,'warning')
            assert engine.stops==0
            second.send_json({'type':'stop'})
            second.send_json({'type':'invalid'})
            receive_type(second,'warning')
            assert engine.stops==1


def test_foreign_origin_rejected():
    with TestClient(create_app(AdmissionEngine)) as client:
        with pytest.raises(WebSocketDisconnect) as rejected:
            with client.websocket_connect('/ws', headers={'origin': 'https://example.com'}):
                pass
        assert rejected.value.code == 4403


def receive_packet(ws):
    for _ in range(10):
        message = ws.receive()
        if 'bytes' in message:
            data = message['bytes']
            size, = struct.unpack('!I', data[:4])
            return json.loads(data[4:4+size])
    raise AssertionError('No binary protocol packet')


def test_network_credit_limit_ack_and_reset():
    engine = AdmissionEngine()
    with TestClient(create_app(lambda: engine)) as client:
        with client.websocket_connect('/ws') as ws:
            receive_type(ws, 'hello')
            ws.send_json({'type': 'start'})
            session = receive_type(ws, 'session')['session']
            # Protocol bytes only; these are never decoded or presented as model video.
            for index in range(5):
                engine.frames.put((session, index, pack_frame({'session': session, 'frame_id': index}, b'protocol-test')))
            assert [receive_packet(ws)['frame_id'] for _ in range(4)] == list(range(4))
            assert engine.frames.queue.qsize() == 1  # fifth waits for a receipt
            ws.send_json({'type': 'ack', 'session': session, 'frame_id': 0})
            assert receive_packet(ws)['frame_id'] == 4
            ws.send_json({'type': 'reset'})
            new_session = receive_type(ws, 'session')['session']
            engine.frames.put((new_session, 0, pack_frame({'session': new_session, 'frame_id': 0}, b'protocol-test')))
            assert receive_packet(ws)['session'] == new_session  # old receipts cannot deadlock reset
