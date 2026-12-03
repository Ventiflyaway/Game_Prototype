"""Swap text conditioning at chunk boundaries without modifying the submodule.

The upstream caches text cross-attention K/V once per rollout. Rebuilding that
cache is necessary: changing the frontend string alone has no model effect.
All T5 encoding and GPU cache writes remain on the single generation owner.
"""
import hashlib


class LivePromptModel:
    def __init__(self, model, pipe, engine, session, initial_prompt):
        self.model, self.pipe, self.engine, self.session = model, pipe, engine, session
        self.applied = initial_prompt
        self.context = None
        self.cache = None
        self.last_chunk = None

    def __getattr__(self, name):
        return getattr(self.model, name)

    def __call__(self, *args, **kwargs):
        chunk = kwargs.get('current_start')
        if chunk != self.last_chunk:
            self.last_chunk = chunk
            with self.engine.lock:
                prompt = self.engine.desired_prompt
            if prompt and prompt != self.applied and self.session == self.engine.session:
                self.engine._set(self.session, message='Encoding live prompt on CPU; camera input remains connected')
                self.context = self.pipe._encode_prompts([prompt])[0]
                # Bound resident GPU prompt contexts during long editing sessions.
                while len(self.pipe._t5_cache) > 32:
                    self.pipe._t5_cache.pop(next(iter(self.pipe._t5_cache)))
                self.applied = prompt
                self.cache = None
                self.engine._set(self.session, active_prompt=prompt,
                                 prompt_sha256=hashlib.sha256(prompt.encode()).hexdigest(),
                                 prompt_updates=self.engine.prompt_updates + 1)
                self.engine.prompt_updates += 1
        if self.context is not None:
            contexts = [self.context[0]] * len(kwargs['context'])
            cache = kwargs['crossattn_cache']
            if cache is not self.cache:
                self.model.init_crossattn_cache(contexts, cache)
                self.cache = cache
            kwargs['context'] = contexts
        return self.model(*args, **kwargs)
