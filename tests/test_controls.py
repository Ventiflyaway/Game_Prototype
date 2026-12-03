import numpy as np
from lingbot.play.control import InputState, make_pose_provider
from webdemo.controls import ResponsiveInputState


class Clock:
    def __init__(self): self.t = 0.0
    def __call__(self): return self.t


def early_tap(state, clock):
    clock.t = .1; state.update(['KeyW'], seq=1)
    clock.t = .2; state.update([], seq=2)
    clock.t = 2.3
    return state.sample(1)


def test_reproduces_native_tap_loss_and_preserves_it_in_adapter():
    clock = Clock(); original = InputState(clock=clock, mode='hold')
    slots, _ = early_tap(original, clock)
    assert all(slot['forward'] == 0 for slot in slots)
    clock = Clock(); responsive = ResponsiveInputState(clock=clock, mode='hold')
    slots, summary = early_tap(responsive, clock)
    assert slots[0]['forward'] == .5
    assert all(slot['forward'] == 0 for slot in slots[1:])
    assert summary['latched_taps'] == ['KeyW']
    clock.t = 4.6
    assert all(slot['forward'] == 0 for slot in responsive.sample(2)[0])


def test_held_keys_keep_native_motion_without_duplicate_taps():
    clock = Clock(); state = ResponsiveInputState(clock=clock, mode='hold')
    state.update(['KeyD', 'ShiftLeft']); clock.t = 2.2
    slots, summary = state.sample(1)
    assert all(slot['strafe'] == 1 for slot in slots)
    assert summary['latched_taps'] == []


def test_short_tap_changes_actual_native_pose_provider():
    clock = Clock(); state = ResponsiveInputState(clock=clock, mode='hold')
    provider = make_pose_provider(state)
    provider(0, 4)
    clock.t = .1; state.update(['KeyW'])
    clock.t = .2; state.update([])
    clock.t = 2.3
    poses = provider(1, 4)
    assert poses.shape == (4, 4, 4)
    assert poses[0, 2, 3] > 0
    assert np.allclose(poses[:, 3], [0, 0, 0, 1])


def test_anchor_slot_and_focus_release():
    clock = Clock(); state = ResponsiveInputState(clock=clock, mode='hold')
    clock.t = .1; state.update(['KeyW']); clock.t = .2; state.update([]); clock.t = 2.3
    slots, _ = state.sample(0)
    assert slots[0]['forward'] == 0 and slots[1]['forward'] > 0
    state.update(['KeyA']); state.release_all(); clock.t = 5
    assert all(slot['strafe'] == 0 for slot in state.sample(1)[0])
