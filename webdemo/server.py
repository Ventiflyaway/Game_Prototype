from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import json
import logging
from pathlib import Path
import queue
from urllib.parse import urlsplit

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles

from .engine import Engine, SCENES

STATIC = Path(__file__).parent / 'static'


def create_app(engine_factory=Engine):
    @asynccontextmanager
    async def lifespan(app):
        app.state.engine = engine_factory()
        app.state.owner = None
        yield
        await asyncio.to_thread(app.state.engine.close)

    app = FastAPI(title='LingBot-World demo', lifespan=lifespan)
    app.mount('/static', StaticFiles(directory=STATIC), name='static')

    @app.get('/')
    async def index():
        return FileResponse(STATIC / 'index.html')

    @app.get('/api/health')
    async def health():
        return {'engine': app.state.engine.snapshot(), 'scenes': list(SCENES), 'protocol': 1}

    @app.websocket('/ws')
    async def websocket(ws: WebSocket):
        origin = ws.headers.get('origin')
        if origin and (urlsplit(origin).netloc != ws.headers.get('host') or
                       urlsplit(origin).hostname not in ('127.0.0.1', 'localhost', '::1')):
            await ws.close(code=4403)
            return
        if app.state.owner is not None:
            await ws.accept()
            await ws.close(code=4409)
            return
        app.state.owner = ws
        await ws.accept()
        engine = app.state.engine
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
                while len(pending) >= 4:
                    credit.clear()
                    await asyncio.wait_for(credit.wait(), timeout=10)
                try:
                    session, frame_id, packet = await asyncio.to_thread(engine.frames.queue.get, True, .2)
                    if session == engine.session:
                        pending.add((session, frame_id))
                        await send(packet=packet)
                except queue.Empty:
                    pass
                now = asyncio.get_running_loop().time()
                if now - last_status >= .5:
                    engine.release_stale_input()
                    await send({'type': 'status', **engine.snapshot(), 'network_inflight': len(pending)})
                    last_status = now

        async def receive():
            last_start = ('lake', '')
            while True:
                try:
                    message = await ws.receive_json()
                    if not isinstance(message, dict):
                        raise ValueError('Message must be a JSON object')
                    kind = message.get('type')
                    if kind == 'start':
                        scene, prompt = message.get('scene', 'lake'), message.get('prompt', '')
                        session = engine.start(scene, prompt)
                        pending.clear()
                        credit.set()
                        last_start = scene, prompt
                        await send({'type': 'session', 'session': session})
                    elif kind == 'reset':
                        session = engine.start(*last_start)
                        pending.clear()
                        credit.set()
                        await send({'type': 'session', 'session': session})
                    elif kind == 'input':
                        engine.input(message)
                    elif kind == 'ack':
                        key = message.get('session'), message.get('frame_id')
                        if key in pending:
                            pending.remove(key)
                            credit.set()
                    elif kind == 'stop':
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
            engine.stop()
            if app.state.owner is ws:
                app.state.owner = None
            try:
                await asyncio.gather(*tasks, return_exceptions=True)
            except asyncio.CancelledError:
                pass
            try:
                await ws.close()
            except (RuntimeError, asyncio.CancelledError):
                pass

    return app


app = create_app()
