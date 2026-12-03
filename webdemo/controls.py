"""Preserve short key taps across slow generation without modifying upstream."""
import threading
import math
from lingbot.play.control import InputState, KEY_AXES, WALK_SCALE


class ResponsiveInputState(InputState):
    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self._adapter_lock = threading.RLock()
        self._physical = set()
        self._pending_presses = set()
        self.api_pose = []
        self.rotation_degrees = 5.0

    def set_camera(self, pose, rotation):
        with self._adapter_lock:
            self.api_pose = list(pose)
            self.rotation_degrees = rotation

    def update(self, keys, *args, **kwargs):
        with self._adapter_lock:
            current = set(keys)
            self._pending_presses.update((current - self._physical) & KEY_AXES.keys())
            self._physical = current
            super().update(keys, *args, **kwargs)

    def release_all(self):
        with self._adapter_lock:
            self._physical.clear()
            self._pending_presses.clear()
            self.api_pose = []
            super().release_all()

    def sample(self, chunk_id):
        with self._adapter_lock:
            slots, summary = super().sample(chunk_id)
            missing = {}
            for key in self._pending_presses - self._physical:
                axis, sign = KEY_AXES[key]
                if any(slot[axis] * sign > 1e-6 for slot in slots):
                    continue  # upstream already carried this tap
                if any(KEY_AXES[k][0] == axis for k in self._physical if k in KEY_AXES):
                    continue  # current held intent takes priority
                missing.setdefault(axis, []).append((key, sign))
            injected = []
            target_slot = 1 if chunk_id == 0 and len(slots) > 1 else 0
            for axis, presses in missing.items():
                direction = max(-1, min(1, sum(sign for _, sign in presses)))
                if not direction:
                    continue
                scale = (1.0 if self._physical & {'ShiftLeft', 'ShiftRight'} else WALK_SCALE) if axis in ('forward', 'strafe', 'vertical') else 1.0
                slots[target_slot][axis] = max(-1.0, min(1.0, slots[target_slot][axis] + direction * scale))
                injected.extend(key for key, sign in presses if sign == direction)
            summary['latched_taps'] = sorted(injected)
            if self.api_pose:
                pose = self.api_pose * len(slots) if len(self.api_pose) == 6 else self.api_pose
                rotation_unit = math.radians(45.0 * .25)
                rotation_scale = self.rotation_degrees / 5.0
                for i, slot in enumerate(slots):
                    rx, ry, rz, tx, ty, tz = pose[i * 6:i * 6 + 6]
                    # The template uses radians and y-down translation; upstream
                    # takes normalized axes and y-up intent. Pose translations
                    # add to WASD and pose rotations replace discrete look.
                    slot.update(pitch=max(-1., min(1., rx * rotation_scale / rotation_unit)),
                                yaw=max(-1., min(1., ry * rotation_scale / rotation_unit)),
                                roll=max(-1., min(1., rz * rotation_scale / rotation_unit)),
                                strafe=max(-1., min(1., slot['strafe'] + tx)),
                                vertical=max(-1., min(1., slot['vertical'] - ty)),
                                forward=max(-1., min(1., slot['forward'] + tz)))
            summary['api_pose'] = list(self.api_pose)
            summary['slots'] = slots
            for axis in slots[0]:
                summary[axis] = sum(slot[axis] for slot in slots) / len(slots)
            self._pending_presses.clear()
            return slots, summary
