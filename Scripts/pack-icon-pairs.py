"""Offline only. Losslessly pack the default PNGs and alternate WebP tiles."""
import io
import plistlib
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import oxipng
from PIL import Image


def verify(path, image, encoded):
    decoded = Image.open(io.BytesIO(encoded)).convert("RGBA")
    if decoded.size != image.size or decoded.tobytes() != image.tobytes():
        raise ValueError(f"RGBA mismatch in {path}")


def optimize_png(path):
    encoded = oxipng.optimize_from_memory(path.read_bytes(), level=4, deflate=oxipng.Deflaters.zopfli(5))
    verify(path, Image.open(path).convert("RGBA"), encoded)
    path.write_bytes(encoded)


def encode(image, method):
    buf = io.BytesIO()
    image.save(buf, "WEBP", lossless=True, exact=True, quality=100, method=method)
    return buf.getvalue()


def pack(folder):
    pairs = []
    for index in range(8):
        pair = []
        for style in (0, 1):
            path = folder / f"{index}-{style}.png"
            image = Image.open(path).convert("RGBA")
            # Small tiles sometimes compress better with a simpler predictor.
            methods = (6, 4, 2) if image.width <= 128 else (6,)
            encoded = min((encode(image, method) for method in methods), key=len)
            verify(path, image, encoded)
            pair.append(encoded)
        pairs.append(pair)
    folder.with_suffix(".bin").write_bytes(plistlib.dumps(pairs, fmt=plistlib.FMT_BINARY))


root = Path(sys.argv[1])
folders = [p for p in root.glob("icon-*") if p.is_dir() and p.name != "icon-green"]
with ThreadPoolExecutor(max_workers=4) as pool:
    pngs = [root / "green.icon/Assets/Mouse.png", *root.glob("icon-green/*-0.png")]
    pending = pool.map(optimize_png, pngs)
    list(pool.map(pack, folders))
    list(pending)
