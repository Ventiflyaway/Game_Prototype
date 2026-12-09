"""Latch actual text conditioning at forward time, preserving camera/video memory."""
import hashlib


class LivePromptModel:
    def __init__(self, model, pipe, engine, session, initial_prompt, chunk_size=4):
        self.model, self.pipe, self.engine, self.session = model, pipe, engine, session
        self.applied = initial_prompt
        self.prompts = engine.prompts
        self.applied_revision = 0
        self.failed_revision = -1
        self.chunk_size = chunk_size
        self.chunks = {}
        self.context = None
        self.cache = None
        self.last_chunk = None

    def __getattr__(self, name):
        return getattr(self.model, name)

    def condition_for(self, chunk):
        return dict(self.chunks.get(chunk, {'prompt_revision': -1}))

    def __call__(self, *args, **kwargs):
        chunk = kwargs.get('current_start')
        boundary = chunk != self.last_chunk
        if boundary:
            self.last_chunk = chunk
            revision, prompt = self.prompts.pending()
            if revision not in (self.applied_revision, self.failed_revision) and self.session == self.engine.session:
                context = self.context
                if prompt != self.applied and self.prompts.encoding(revision):
                    try:
                        context = self.pipe._encode_prompts([prompt])[0]
                    except Exception as exc:
                        self.failed_revision = revision
                        self.prompts.finish_encoding(revision, str(exc))
                    else:
                        self.prompts.finish_encoding(revision)
                    finally:
                        while len(self.pipe._t5_cache) > 32:
                            self.pipe._t5_cache.pop(next(iter(self.pipe._t5_cache)))
                if revision != self.failed_revision and self.prompts.pending()[0] == revision and self.session == self.engine.session:
                    self.context = context
                    self.applied, self.applied_revision = prompt, revision
                    self.cache = None
        if self.context is not None:
            contexts = [self.context[0]] * len(kwargs['context'])
            cache = kwargs['crossattn_cache']
            if cache is not self.cache:
                self.model.init_crossattn_cache(contexts, cache)
                self.cache = cache
            kwargs['context'] = contexts
        output = self.model(*args, **kwargs)
        if boundary:
            self.prompts.adopted(self.applied_revision, self.applied)
            local_chunk = int(chunk) // (int(kwargs.get('frame_seqlen', 1)) * self.chunk_size)
            self.chunks[local_chunk] = dict(prompt_revision=self.applied_revision,
                                           conditioning_sha256=hashlib.sha256(self.applied.encode()).hexdigest())
        return output
