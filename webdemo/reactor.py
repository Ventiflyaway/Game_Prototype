"""Local implementation of the reference controller's command surface.

Each WebSocket stages its own seed/prompt. Only Start transfers ownership.
No command contacts Reactor or any other hosted inference provider.
"""
import math


def validate_pose(value):
    if not isinstance(value, list) or len(value) not in (0, 6, 24):
        raise ValueError('Camera pose must be empty, one delta, or four six-value deltas')
    if any(isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(v) or abs(v) > 4 for v in value):
        raise ValueError('Camera deltas must be finite and within ±4')
    return list(value)


class ControllerSession:
    def __init__(self, uploads):
        self.uploads = uploads
        self.image = None
        self.prompt = ''
        self.seed = 42
        self.keys = set()
        self.pose = []
        self.rotation = 5.0

    def conditions(self):
        return dict(has_image=self.image is not None, has_prompt=bool(self.prompt))

    def command(self, name, payload, engine, owns):
        if not isinstance(payload, dict):
            raise ValueError('Command payload must be an object')
        if name == 'set_image':
            if owns and engine.snapshot()['phase'] not in ('idle', 'error'):
                raise ValueError('Reset before changing the starting image')
            image = payload.get('image')
            if not isinstance(image, dict):
                raise ValueError('Upload a starting image first')
            path = self.uploads.resolve(image.get('image_id'))
            self.image = path
            return dict(width=832, height=480)
        if name == 'set_prompt':
            prompt = payload.get('prompt')
            if not isinstance(prompt, str) or not prompt.strip() or len(prompt) > 12000:
                raise ValueError('Prompt must contain 1–12000 characters')
            self.prompt = prompt.strip()
            if owns:
                engine.update_prompt(self.prompt)
            return dict(type='prompt_accepted')
        if name == 'apply_event':
            if not owns:
                raise ValueError('Start a world in this client to apply a live change')
            return engine.apply_event(payload.get('text'), engine.session)
        if name == 'set_seed':
            seed = payload.get('seed')
            if isinstance(seed, bool) or not isinstance(seed, int) or not 0 <= seed < 2**32:
                raise ValueError('Seed must be an integer between 0 and 4294967295')
            self.seed = seed
            return {}
        if name == 'set_rotation_speed_deg':
            value = payload.get('rotation_speed_deg')
            if isinstance(value, bool) or not isinstance(value, (float, int)) or not math.isfinite(value) or not 0 <= value <= 30:
                raise ValueError('Rotation must be within 0–30 degrees per step')
            self.rotation = value
            if owns:
                engine.controller_input(sorted(self.keys), self.pose, self.rotation)
            return {}
        if name == 'start':
            if self.image is None or not self.prompt:
                raise ValueError('Choose both a starting image and a prompt')
            self.keys.clear()
            self.pose = []
            session = engine.start('lake', self.prompt, self.image, seed=self.seed)
            return dict(session=session)
        if name in ('set_attn_window', 'set_kv_cache_reset', 'trigger_kv_cache_reset'):
            raise ValueError('This backend does not support Reactor attention or KV-cache controls')
        if name not in ('set_move_longitudinal', 'set_move_lateral', 'set_camera_pose', 'reset', 'pause', 'resume'):
            raise ValueError('Unknown local model command')
        if not owns:
            # Initial neutral commands are harmless while a tab prepares its scene.
            neutral = (name == 'set_camera_pose' and payload.get('camera_pose') == []) or (
                name in ('set_move_longitudinal', 'set_move_lateral') and payload.get(name.removeprefix('set_')) == 'idle')
            if neutral:
                return {}
            raise ValueError('Start a world in this tab to obtain control')
        if name == 'reset':
            engine.stop()
            self.keys.clear()
            self.pose = []
            return dict(type='generation_reset')
        if name in ('pause', 'resume'):
            self.keys.clear()
            self.pose = []
            engine.set_paused(name == 'pause')
            return dict(type='generation_paused' if name == 'pause' else 'generation_resumed')
        if name == 'set_camera_pose':
            self.pose = validate_pose(payload.get('camera_pose'))
        else:
            longitudinal = name == 'set_move_longitudinal'
            field = 'move_longitudinal' if longitudinal else 'move_lateral'
            mapping = {'idle': None, 'forward': 'KeyW', 'back': 'KeyS'} if longitudinal else {'idle': None, 'strafe_left': 'KeyA', 'strafe_right': 'KeyD'}
            value = payload.get(field)
            if not isinstance(value, str) or value not in mapping:
                raise ValueError('Unknown movement direction')
            self.keys.difference_update({'KeyW', 'KeyS'} if longitudinal else {'KeyA', 'KeyD'})
            if mapping[value]:
                self.keys.add(mapping[value])
        engine.controller_input(sorted(self.keys), self.pose, self.rotation)
        return {}
