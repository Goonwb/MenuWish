"""Offline only. Encode the matching Sequoia and Tahoe tiles as lossless WebP."""
import io
import plistlib
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image, ImageChops


def encode(image):
    buf = io.BytesIO()
    image.save(buf, "WEBP", lossless=True, exact=True, quality=100, method=6)
    return buf.getvalue()


def decode(data):
    return Image.open(io.BytesIO(data)).convert("RGBA")


def pack(folder):
    pairs = []
    for index in range(8):
        base, target = (Image.open(folder / f"{index}-{style}.png").convert("RGBA")
                        for style in (0, 1))
        # Bias by -1 so unchanged alpha is 255. Arithmetic wraps independently per byte.
        delta = ImageChops.subtract_modulo(target, base).point([(i - 1) % 256 for i in range(256)] * 4)
        if delta.getextrema()[3][0] == 0:
            raise ValueError(f"Transparent delta could discard RGB in {folder}, tile {index}")
        pair = [encode(base), encode(delta)]
        original, diff = map(decode, pair)
        restored = ImageChops.add_modulo(original, diff).point([(i + 1) % 256 for i in range(256)] * 4)
        if original.tobytes() != base.tobytes() or restored.tobytes() != target.tobytes():
            raise ValueError(f"RGBA mismatch in {folder}, tile {index}")
        pairs.append(pair)
    folder.with_suffix(".bin").write_bytes(plistlib.dumps(pairs, fmt=plistlib.FMT_BINARY))


folders = [file.parent for file in Path(sys.argv[1]).glob("icon-*/0-0.png")]
with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(pack, folders))
