"""One pending text condition per world; no LLM, command execution or GPU work."""
import hashlib
import threading

WEATHER = {
    'rain': 'Heavy rain is falling continuously through the existing scene. Dark storm clouds cover the sky. Clearly visible raindrops streak down across the view, splashing and making dense circular ripples on water. Surfaces become wet.',
    'dry': 'The rain has stopped. No raindrops are falling. Clouds gradually part and visibility improves. Surfaces remain wet and residual ripples fade naturally.',
    'fog': 'Thick pale atmospheric fog rolls into the existing scene. Distant scenery and the horizon fade into dense mist, with low visibility and soft diffused lighting.',
}
ALIASES = {'下雨': 'rain', '开始下雨': 'rain', 'rain': 'rain', 'start rain': 'rain',
           '雨停': 'dry', '停雨': 'dry', '停止下雨': 'dry', 'stop rain': 'dry',
           '起雾': 'fog', '雾': 'fog', 'fog': 'fog', 'add fog': 'fog'}


class WorldPrompts:
    def __init__(self, base=''):
        self.lock = threading.RLock()
        self.base = self.desired = self.active = base
        self.revision = self.applied_revision = self.updates = 0
        self.encoding_revision = self.error_revision = -1
        self.error = self.event_text = self.weather = ''

    def set_base(self, base):
        with self.lock:
            self.base = base
            self.active = base
            if self.revision == 0:
                self.desired = base

    def replace(self, prompt):
        """Compatibility with the existing browser's full-prompt command."""
        if not isinstance(prompt, str) or not prompt.strip() or len(prompt) > 12000:
            raise ValueError('Prompt must contain 1–12000 characters')
        with self.lock:
            self.revision += 1
            self.base = self.desired = prompt.strip()
            self.event_text = self.weather = self.error = ''
            return self.revision

    def apply(self, text):
        if not isinstance(text, str) or not text.strip() or len(text) > 2000:
            raise ValueError('Change instruction must contain 1–2000 characters')
        text = text.strip()
        with self.lock:
            weather = ALIASES.get(text.lower().strip('。.!！?？ '))
            if weather:
                self.weather = weather
                change = WEATHER[weather]
            else:
                change = text
            prefix = 'Update the current scene continuously without a cut. Latest instruction takes priority: ' + change
            if self.weather and not weather:
                prefix += '\nExisting weather, unless the latest instruction overrides it: ' + WEATHER[self.weather]
            prefix += '\nKeep the same subjects, scene layout and camera continuity. Original scene reference (its weather and lighting may change): '
            self.desired = prefix + self.base[:max(0, 12000 - len(prefix))]
            self.event_text = text
            self.revision += 1
            self.error = ''
            return dict(prompt_revision=self.revision, event_text=text, weather=self.weather,
                        prompt_sha256=hashlib.sha256(self.desired.encode()).hexdigest())

    def pending(self):
        with self.lock:
            return self.revision, self.desired

    def encoding(self, revision):
        with self.lock:
            if revision != self.revision:
                return False
            self.encoding_revision = revision
            return True

    def finish_encoding(self, revision, error=''):
        with self.lock:
            if self.encoding_revision == revision:
                self.encoding_revision = -1
            if error:
                self.error_revision, self.error = revision, error[:300]

    def adopted(self, revision, prompt):
        with self.lock:
            if revision != self.applied_revision:
                self.updates += 1
            self.applied_revision, self.active = revision, prompt

    def snapshot(self):
        with self.lock:
            return dict(desired_prompt_revision=self.revision, applied_prompt_revision=self.applied_revision,
                        prompt_encoding_revision=self.encoding_revision, prompt_error_revision=self.error_revision,
                        prompt_error=self.error, prompt_updates=self.updates, event_text=self.event_text,
                        weather=self.weather, active_prompt=self.active,
                        prompt_sha256=hashlib.sha256(self.active.encode()).hexdigest())
