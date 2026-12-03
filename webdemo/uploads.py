"""Bounded local seed-image storage. Never trusts filenames or supplied paths."""
import io
from pathlib import Path
import re
import shutil
import uuid
import warnings

from PIL import Image, ImageOps, UnidentifiedImageError

MAX_UPLOAD_BYTES = 8 * 1024**2
MAX_PIXELS = 16_000_000
SEED_SIZE = (832, 480)


def normalize_seed(data):
    if not data or len(data) > MAX_UPLOAD_BYTES:
        raise ValueError('Choose a PNG or JPEG image no larger than 8 MiB')
    try:
        with warnings.catch_warnings():
            warnings.simplefilter('error', Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(data)) as check:
                if check.format not in ('JPEG', 'PNG'):
                    raise ValueError('Only PNG and JPEG are supported')
                if min(check.size) < 64 or check.width * check.height > MAX_PIXELS:
                    raise ValueError('Image must be at least 64x64 and at most 16 megapixels')
                original = check.size
                check.verify()
            with Image.open(io.BytesIO(data)) as source:
                image = ImageOps.exif_transpose(source).convert('RGBA')
                background = Image.new('RGBA', image.size, (16, 22, 30, 255))
                background.alpha_composite(image)
                image = ImageOps.fit(background.convert('RGB'), SEED_SIZE, method=Image.Resampling.LANCZOS)
                output = io.BytesIO()
                image.save(output, 'JPEG', quality=95)
                return output.getvalue(), original
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError, Image.DecompressionBombWarning) as exc:
        raise ValueError('Cannot decode this image safely; choose another PNG/JPEG') from exc


class UploadStore:
    def __init__(self, root):
        self.root = Path(root)
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)

    def save(self, data):
        if shutil.disk_usage(self.root).free < 1024**3 or len(list(self.root.glob('*.jpg'))) >= 512:
            raise ValueError('Image storage is full; free space in the uploads directory first')
        jpeg, original = normalize_seed(data)
        image_id = uuid.uuid4().hex
        path = self.root / (image_id + '.jpg')
        path.write_bytes(jpeg)
        return dict(image_id=image_id, url='/api/images/' + image_id,
                    original_size=list(original), seed_size=list(SEED_SIZE))

    def resolve(self, image_id):
        if not isinstance(image_id, str) or not re.fullmatch('[0-9a-f]{32}', image_id):
            raise ValueError('Invalid uploaded image ID')
        path = self.root / (image_id + '.jpg')
        if not path.is_file():
            raise ValueError('Uploaded image not found; upload it again')
        return path
