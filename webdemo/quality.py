"""Bounded CPU-only transport settings and a single immutable comparison frame."""
import base64
import hashlib
import io
import threading

from PIL import Image


class FrameTransport:
    def __init__(self, width=512, quality=60):
        self.lock = threading.RLock()
        self.width, self.quality, self.revision = width, quality, 0
        self.epoch = 0
        self.latest = None

    def settings(self):
        with self.lock:
            return dict(stream_width=self.width, jpeg_quality=self.quality, quality_revision=self.revision)

    def configure(self, width, quality):
        if type(width) is not int or width not in (256, 512, 832):
            raise ValueError('Stream width must be 256, 512 or 832')
        if type(quality) is not int or not 40 <= quality <= 95:
            raise ValueError('JPEG quality must be an integer from 40 to 95')
        with self.lock:
            self.width, self.quality = width, quality
            self.revision += 1
            return self.settings()

    def clear(self, epoch):
        with self.lock:
            self.epoch = epoch
            self.latest = None

    def encode(self, rgb, metadata):
        settings = self.settings()
        transmitted = rgb
        if rgb.width > settings['stream_width']:
            height = max(2, 2 * round(rgb.height * settings['stream_width'] / rgb.width / 2))
            transmitted = rgb.resize((settings['stream_width'], height), Image.Resampling.BILINEAR)
        output = io.BytesIO()
        transmitted.save(output, 'JPEG', quality=settings['jpeg_quality'])
        jpeg = output.getvalue()
        metadata = dict(metadata, **settings, stream_height=transmitted.height,
                        encoded_width=transmitted.width, jpeg_bytes=len(jpeg))
        # Upstream recycles its host buffers. Copy before returning them to the pool.
        original = rgb.copy()
        with self.lock:
            if metadata['session'] == self.epoch and settings['quality_revision'] == self.revision:
                self.latest = (original, jpeg, metadata)
        return jpeg, metadata

    def comparison(self, epoch):
        with self.lock:
            if epoch != self.epoch:
                raise ValueError('World changed; request a new frame')
            if self.latest is None:
                raise LookupError('No generated frame yet; start a world and wait for video')
            original, jpeg, metadata = self.latest
        # Encoding is on demand, outside all locks and outside the inference thread.
        output = io.BytesIO()
        original.save(output, 'PNG')
        png = output.getvalue()
        return dict(metadata=dict(metadata, original_width=original.width, original_height=original.height,
                                  original_rgb_sha256=hashlib.sha256(original.tobytes()).hexdigest()),
                    original_png=base64.b64encode(png).decode('ascii'),
                    stream_jpeg=base64.b64encode(jpeg).decode('ascii'))
