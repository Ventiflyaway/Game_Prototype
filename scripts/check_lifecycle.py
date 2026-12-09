"""Real-server lifecycle/camera check. Start the backend and SSH tunnel first."""
import argparse
import asyncio
import json
from pathlib import Path
import struct
import time
import websockets


async def until(ws, predicate, timeout=120):
    deadline = time.monotonic() + timeout
    while True:
        packet = await asyncio.wait_for(ws.recv(), max(.01, deadline - time.monotonic()))
        if isinstance(packet, bytes):
            length, = struct.unpack('!I', packet[:4])
            message = json.loads(packet[4:4+length])
            message['type'] = 'frame'
            await ws.send(json.dumps(dict(type='ack', session=message['session'], frame_id=message['frame_id'])))
        else:
            message = json.loads(packet)
        if message.get('phase') == 'error':
            raise RuntimeError(message.get('message'))
        if predicate(message):
            return message


async def run(url):
    result = {'check': 'real-lingbot-lifecycle', 'success': False}
    async with websockets.connect(url, max_size=4*1024**2) as ws:
        await until(ws, lambda m: m.get('type') == 'hello')
        await ws.send(json.dumps(dict(type='start', scene='lake', prompt='')))
        first = (await until(ws, lambda m: m.get('type') == 'session'))['session']
        initial = await until(ws, lambda m: m.get('type') == 'frame' and m['session'] == first)
        await ws.send(json.dumps(dict(type='input', session=first, keys=['KeyW'], dx=240, dy=-120, seq=1)))
        applied = await until(ws, lambda m: m.get('type') == 'frame' and m.get('applied', {}).get('forward', 0) > 0
                              and m['applied'].get('yaw', 0) > 0 and m['applied'].get('pitch', 0) > 0)
        result['actual_camera_conditioning'] = applied['applied']
        await ws.send(json.dumps(dict(type='command', command='apply_event', request_id=1,
                                     session=first, payload={'text': '下雨'})))
        accepted = await until(ws, lambda m: m.get('type') == 'reply' and m.get('request_id') == 1)
        assert 'error' not in accepted, accepted
        revision = accepted['result']['prompt_revision']
        changed = await until(ws, lambda m: m.get('type') == 'frame' and m.get('prompt_revision') == revision)
        assert changed['conditioning_sha256'] == accepted['result']['prompt_sha256']
        result['event_before_stop'] = dict(revision=revision, frame_id=changed['frame_id'],
                                          conditioning_sha256=changed['conditioning_sha256'])
        await ws.send(json.dumps(dict(type='input', session=first, keys=[], dx=0, dy=0, seq=2)))
        await ws.send(json.dumps(dict(type='stop', session=first)))
        stopped = await until(ws, lambda m: m.get('type') == 'status' and m.get('phase') == 'idle')
        assert stopped['gpu_allocated_gib'] > 0, 'Stopped warm model memory must remain visible'
        assert stopped['model_loads'] == 1
        result['stopped_status'] = stopped
        await ws.send(json.dumps(dict(type='reset')))
        reset = (await until(ws, lambda m: m.get('type') == 'session'))['session']
        assert reset > first
        await ws.send(json.dumps(dict(type='input', session=first, keys=['KeyW'], dx=0, dy=0, seq=3)))
        fresh = await until(ws, lambda m: m.get('type') == 'frame' and m['session'] == reset)
        assert fresh['applied']['forward'] == 0, 'Old-session input leaked into Reset'
        assert fresh['prompt_revision'] == 0, 'Reset retained a previous live change'
        assert fresh['conditioning_sha256'] == initial['conditioning_sha256'], 'Reset did not restore the opening prompt'
        await ws.send(json.dumps(dict(type='command', command='apply_event', request_id=2,
                                     session=first, payload={'text': '起雾'})))
        stale = await until(ws, lambda m: m.get('type') == 'reply' and m.get('request_id') == 2)
        assert 'error' in stale, 'An old-world change affected the Reset world'
        result['reset_cleared_event'] = True
        result['stale_event_rejected'] = True
        result['reset_session'] = reset
        result['reset_frame_id'] = fresh['frame_id']
    async with websockets.connect(url, max_size=4*1024**2) as ws:
        await until(ws, lambda m: m.get('type') == 'hello')
        await ws.send(json.dumps(dict(type='start', scene='lake', prompt='')))
        reconnected = (await until(ws, lambda m: m.get('type') == 'session'))['session']
        await until(ws, lambda m: m.get('type') == 'frame' and m['session'] == reconnected)
        state = await until(ws, lambda m: m.get('type') == 'status')
        assert state['model_loads'] == 1
        result.update(success=True, reconnected_session=reconnected, model_loads=state['model_loads'])
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--url', default='ws://127.0.0.1:8765/ws')
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    result = asyncio.run(run(args.url))
    args.report.write_text(json.dumps(result, indent=2), encoding='utf-8')
    print('Real camera / live event / Stop / Reset / stale input+event / reconnect PASSED')
