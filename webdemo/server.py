from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import json
import logging
from pathlib import Path
import queue
from urllib.parse import urlsplit

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, Request, HTTPException
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from .engine import Engine, SCENES, UPSTREAM, DATA
from .uploads import UploadStore, MAX_UPLOAD_BYTES
from .reactor import ControllerSession

STATIC = Path(__file__).parent / 'static'
FRONTEND = Path(__file__).parent / 'reactor-static'


def same_origin(origin, host):
    return not origin or (urlsplit(origin).netloc == host and urlsplit(origin).hostname in ('127.0.0.1', 'localhost', '::1'))


def create_app(engine_factory=Engine, upload_root=None):
    @asynccontextmanager
    async def lifespan(app):
        app.state.engine = engine_factory()
        app.state.owner = None
        app.state.capture_lock = asyncio.Lock()
        app.state.uploads = UploadStore(upload_root or DATA / 'uploads')
        yield
        await asyncio.to_thread(app.state.engine.close)

    app = FastAPI(title='LingBot-World demo', lifespan=lifespan)
    app.mount('/static', StaticFiles(directory=STATIC), name='static')
    for directory in ('_next', 'lingbot-cases', 'logo'):
        if (FRONTEND / directory).is_dir():
            app.mount('/' + directory, StaticFiles(directory=FRONTEND / directory), name=directory)

    @app.get('/')
    async def index():
        return FileResponse(FRONTEND / 'index.html' if (FRONTEND / 'index.html').is_file() else STATIC / 'index.html')

    @app.get('/legacy')
    async def legacy():
        return FileResponse(STATIC / 'index.html')

    @app.get('/api/health')
    async def health():
        return {'engine': app.state.engine.snapshot(), 'scenes': list(SCENES), 'protocol': 2,
                'frontend': 'reactor-local' if (FRONTEND / 'index.html').is_file() else 'legacy',
                'capabilities': {'live_prompt': True, 'camera_pose': True, 'pause': True, 'reactor_cloud': False}}

    @app.get('/api/frame')
    async def original_frame(request: Request, session: int):
        if not same_origin(request.headers.get('origin'), request.headers.get('host')):
            raise HTTPException(403, 'Use the local client')
        if app.state.capture_lock.locked():
            raise HTTPException(429, 'A frame capture is already in progress')
        async with app.state.capture_lock:
            try:
                pair = await asyncio.to_thread(app.state.engine.transport.comparison, session)
                return JSONResponse(pair, headers={'Cache-Control': 'no-store'})
            except ValueError as exc:
                raise HTTPException(409, str(exc)) from exc
            except LookupError as exc:
                raise HTTPException(404, str(exc)) from exc

    @app.post('/api/images')
    async def upload_image(request: Request):
        if not same_origin(request.headers.get('origin'), request.headers.get('host')):
            raise HTTPException(403, 'Use the local demo page to upload')
        body = bytearray()
        async for chunk in request.stream():
            body.extend(chunk)
            if len(body) > MAX_UPLOAD_BYTES:
                raise HTTPException(413, 'Image exceeds the 8 MiB limit')
        try:
            return await asyncio.to_thread(app.state.uploads.save, bytes(body))
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc

    @app.get('/api/images/{image_id}')
    async def uploaded_image(image_id: str):
        try:
            return FileResponse(app.state.uploads.resolve(image_id), media_type='image/jpeg')
        except ValueError as exc:
            raise HTTPException(404, str(exc)) from exc

    @app.get('/api/scenes/{scene}/image')
    async def scene_image(scene: str):
        if scene not in SCENES:
            raise HTTPException(404, 'Unknown scene')
        path = STATIC / 'assets/starry-lake.jpg' if scene == 'starry' else UPSTREAM / 'examples' / SCENES[scene] / 'image.jpg'
        return FileResponse(path, media_type='image/jpeg')

    @app.websocket('/ws')
    async def websocket(ws: WebSocket):
        origin = ws.headers.get('origin')
        if not same_origin(origin, ws.headers.get('host')):
            await ws.close(code=4403)
            return
        await ws.accept()
        engine = app.state.engine
        controller = ControllerSession(app.state.uploads)
        send_lock = asyncio.Lock()
        pending = set()
        credit = asyncio.Event()
        credit.set()

        async def send(message=None, packet=None):
            async with send_lock:
                if packet is not None:
                    await asyncio.wait_for(ws.send_bytes(packet), timeout=3)
                else:
                    await asyncio.wait_for(ws.send_json(message), timeout=3)

        async def publish():
            last_status = 0
            while True:
                if app.state.owner is not ws:
                    pending.clear()
                    await asyncio.sleep(.2)
                while len(pending) >= 4:
                    credit.clear()
                    await asyncio.wait_for(credit.wait(), timeout=30)
                if app.state.owner is ws:
                    try:
                        session, frame_id, packet = await asyncio.to_thread(engine.frames.queue.get, True, .2)
                        if session == engine.session and app.state.owner is ws:
                            pending.add((session, frame_id))
                            await send(packet=packet)
                    except queue.Empty:
                        pass
                now = asyncio.get_running_loop().time()
                if now - last_status >= .5:
                    engine.release_stale_input()
                    await send({'type': 'status', **engine.snapshot(), 'network_inflight': len(pending), 'owns_session': app.state.owner is ws})
                    last_status = now

        async def receive():
            last_start = ('lake', '', None)
            while True:
                try:
                    message = await ws.receive_json()
                    if not isinstance(message, dict):
                        raise ValueError('Message must be a JSON object')
                    kind = message.get('type')
                    if kind == 'command':
                        request_id = message.get('request_id')
                        name = message.get('command')
                        if isinstance(request_id, bool) or not isinstance(request_id, int) or not isinstance(name, str):
                            raise ValueError('Invalid command envelope')
                        try:
                            owns = app.state.owner is ws and message.get('session') == engine.session
                            result = controller.command(name, message.get('payload', {}), engine, owns)
                            if name == 'start':
                                app.state.owner = ws
                                pending.clear()
                                credit.set()
                                await send({'type': 'session', 'session': result['session']})
                            if name == 'reset':
                                pending.clear()
                                credit.set()
                            await send({'type': 'reply', 'session': engine.session, 'request_id': request_id, 'command': name, 'result': result})
                        except (ValueError, TypeError, KeyError) as exc:
                            await send({'type': 'reply', 'session': engine.session, 'request_id': request_id, 'command': name, 'error': str(exc)})
                    elif kind == 'quality':
                        try:
                            if app.state.owner is not ws or message.get('session') != engine.session:
                                raise ValueError('Start a world in this client before applying quality')
                            settings = engine.set_quality(message.get('width'), message.get('jpeg_quality'), message.get('session'))
                            await send({'type': 'quality', 'request_id': message.get('request_id'), **settings})
                        except (ValueError, TypeError, KeyError) as exc:
                            await send({'type': 'quality', 'request_id': message.get('request_id'), 'error': str(exc)})
                    elif kind == 'heartbeat':
                        if app.state.owner is ws and message.get('session') == engine.session:
                            engine.heartbeat()
                    elif kind == 'start' or (kind == 'reset' and any(key in message for key in ('scene', 'prompt', 'image_id'))):
                        scene, prompt = message.get('scene', 'lake'), message.get('prompt', '')
                        image_path = app.state.uploads.resolve(message['image_id']) if message.get('image_id') else None
                        session = engine.start(scene, prompt, image_path) if image_path else engine.start(scene, prompt)
                        app.state.owner = ws
                        pending.clear()
                        credit.set()
                        last_start = (scene, prompt, image_path) if image_path else (scene, prompt)
                        await send({'type': 'session', 'session': session})
                    elif kind == 'reset':
                        session = engine.start(*last_start)
                        app.state.owner = ws
                        pending.clear()
                        credit.set()
                        await send({'type': 'session', 'session': session})
                    elif kind == 'input':
                        if app.state.owner is ws:
                            engine.input(message)
                    elif kind == 'ack':
                        key = message.get('session'), message.get('frame_id')
                        if key in pending:
                            pending.remove(key)
                            credit.set()
                    elif kind == 'stop':
                        if app.state.owner is ws:
                            engine.stop()
                        pending.clear()
                        credit.set()
                    else:
                        raise ValueError('Unknown message type')
                except (ValueError, TypeError, KeyError) as exc:
                    await send({'type': 'warning', 'message': str(exc)})

        tasks = [asyncio.create_task(publish()), asyncio.create_task(receive())]
        try:
            await send({'type': 'hello', 'protocol': 1, 'scenes': list(SCENES)})
            done, _ = await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()
        except TimeoutError:
            logging.getLogger(__name__).warning('Stream send/ack timed out; releasing GPU session')
        except (WebSocketDisconnect, RuntimeError, asyncio.CancelledError):
            pass
        finally:
            for task in tasks:
                task.cancel()
            if app.state.owner is ws:
                engine.stop()
                app.state.owner = None
            try:
                await asyncio.gather(*tasks, return_exceptions=True)
            except asyncio.CancelledError:
                pass
            try:
                await ws.close()
            except (RuntimeError, WebSocketDisconnect, asyncio.CancelledError):
                pass

    return app


app = create_app()
