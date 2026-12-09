"""CPU image/transport fixtures only. Real model video is checked separately."""
import base64
import hashlib
import io
import threading

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from webdemo.engine import Engine
from webdemo.quality import FrameTransport
from webdemo.server import create_app
from test_transport import AdmissionEngine, receive_type


@pytest.mark.parametrize('width,quality', [(True, 80), (720, 80), (832, True), (832, 39), (832, 96), (512, 80.0)])
def test_invalid_quality_is_atomic(width, quality):
    transport = FrameTransport(256, 40)
    previous = transport.settings()
    with pytest.raises(ValueError):
        transport.configure(width, quality)
    assert transport.settings() == previous


def test_original_png_and_jpeg_are_same_frame_and_original_is_copied():
    transport = FrameTransport(256, 40)
    transport.clear(3)
    # A CPU fixture, never sent to a game client as model output.
    source = Image.open('webdemo/static/assets/starry-lake.jpg').convert('RGB').resize((832, 464))
    expected = source.tobytes()
    jpeg, metadata = transport.encode(source, dict(session=3, frame_id=9))
    source.paste((0, 0, 0), (0, 0, 832, 464))
    pair = transport.comparison(3)
    original = Image.open(io.BytesIO(base64.b64decode(pair['original_png'])))
    transmitted = Image.open(io.BytesIO(base64.b64decode(pair['stream_jpeg'])))
    assert original.size == (832, 464) and original.tobytes() == expected
    assert transmitted.size == (256, 142)
    assert base64.b64decode(pair['stream_jpeg']) == jpeg
    assert pair['metadata']['frame_id'] == metadata['frame_id'] == 9
    assert pair['metadata']['original_rgb_sha256'] == hashlib.sha256(expected).hexdigest()
    transport.configure(832, 80)
    _, metadata = transport.encode(source, dict(session=3, frame_id=10))
    assert metadata['encoded_width'] == 832 and metadata['stream_height'] == 464
    assert metadata['quality_revision'] == 1
    transport.clear(4)
    with pytest.raises(ValueError): transport.comparison(3)
    # Delayed old-world encoding must never repopulate the current capture cache.
    transport.encode(source, dict(session=3, frame_id=11))
    with pytest.raises(LookupError): transport.comparison(4)


class QualityEngine(AdmissionEngine):
    set_quality = Engine.set_quality

    def __init__(self):
        super().__init__()
        self.transport = FrameTransport(256, 40)
        self.lock = threading.RLock()

    def start(self, *args):
        session = super().start(*args)
        self.transport.clear(session)
        return session


def test_quality_changes_require_current_owner_and_do_not_restart_world(tmp_path):
    engine = QualityEngine()
    with TestClient(create_app(lambda: engine, tmp_path)) as client:
        with client.websocket_connect('/ws') as owner, client.websocket_connect('/ws') as observer:
            receive_type(owner, 'hello'); receive_type(observer, 'hello')
            owner.send_json(dict(type='start'))
            session = receive_type(owner, 'session')['session']
            message = dict(type='quality', session=session, width=832, jpeg_quality=80, request_id=1)
            observer.send_json(message)
            assert 'error' in receive_type(observer, 'quality')
            owner.send_json(dict(message, session=session-1))
            assert 'error' in receive_type(owner, 'quality')
            owner.send_json(message)
            reply = receive_type(owner, 'quality')
            assert reply['quality_revision'] == 1 and reply['request_id'] == 1
            assert engine.session == session and len(engine.starts) == 1
            owner.send_json(dict(message, jpeg_quality=100))
            assert 'error' in receive_type(owner, 'quality')
            assert engine.transport.settings()['quality_revision'] == 1


def test_capture_api_no_cache_and_session_validation(tmp_path):
    engine = QualityEngine()
    engine.session = 5
    engine.transport.clear(5)
    with TestClient(create_app(lambda: engine, tmp_path)) as client:
        assert client.get('/api/frame?session=5').status_code == 404
        assert client.get('/api/frame?session=4').status_code == 409
        assert client.get('/api/frame?session=5', headers={'origin': 'https://example.com'}).status_code == 403
        engine.transport.encode(Image.new('RGB', (64, 64)), dict(session=5, frame_id=1))
        result = client.get('/api/frame?session=5')
        assert result.status_code == 200 and result.headers['cache-control'] == 'no-store'
        assert result.json()['metadata']['original_width'] == 64
