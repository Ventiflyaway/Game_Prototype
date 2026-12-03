import io
from PIL import Image
from fastapi.testclient import TestClient
from webdemo.server import create_app
from webdemo.uploads import UploadStore, MAX_UPLOAD_BYTES
from test_transport import AdmissionEngine, receive_type


def png(size=(128, 128)):
    output = io.BytesIO(); Image.new('RGB', size, 'red').save(output, 'PNG'); return output.getvalue()


class ImageEngine(AdmissionEngine):
    def start(self, scene, prompt, image_path=None):
        self.last_image = image_path
        return super().start(scene, prompt)


def test_upload_normalizes_preview_and_reuses_image_on_reset(tmp_path):
    engine = ImageEngine()
    with TestClient(create_app(lambda: engine, tmp_path)) as client:
        response = client.post('/api/images', content=png(), headers={'Content-Type':'image/png'})
        assert response.status_code == 200
        data = response.json()
        assert data['seed_size'] == [832, 480]
        preview = client.get(data['url'])
        image = Image.open(io.BytesIO(preview.content))
        assert image.size == (832, 480) and image.mode == 'RGB'
        assert image.getpixel((400, 200))[0] > 245
        with client.websocket_connect('/ws') as ws:
            receive_type(ws, 'hello')
            ws.send_json({'type':'start','scene':'lake','prompt':'new prompt','image_id':data['image_id']})
            receive_type(ws, 'session')
            assert engine.last_image == tmp_path / (data['image_id']+'.jpg')
            ws.send_json({'type':'reset'})
            receive_type(ws, 'session')
            assert engine.last_image.exists()
            ws.send_json({'type':'reset','scene':'lake','prompt':'edited prompt','image_id':data['image_id']})
            receive_type(ws, 'session')
            assert engine.starts[-1] == ('lake', 'edited prompt')


def test_upload_rejects_bad_data_size_and_foreign_origin(tmp_path):
    with TestClient(create_app(AdmissionEngine, tmp_path)) as client:
        assert client.post('/api/images', content=b'not an image').status_code == 400
        assert client.post('/api/images', content=b'x'*(MAX_UPLOAD_BYTES+1)).status_code == 413
        assert client.post('/api/images', content=png(), headers={'origin':'https://example.com'}).status_code == 403
        assert client.get('/api/images/'+'a'*32).status_code == 404
        with client.websocket_connect('/ws') as ws:
            receive_type(ws, 'hello')
            ws.send_json({'type':'start','scene':'lake','image_id':'../../etc/passwd'})
            assert 'Invalid' in receive_type(ws, 'warning')['message']
        assert not list(tmp_path.glob('*.jpg'))
