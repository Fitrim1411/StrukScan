"""Run the NAFNet restoration model exactly as the app did (RestorationManager.swift):
letterbox to 512x512 on black, RGB in [0, 1], then crop the padding back off.

python benchmark/restore.py path/to/receipt_restoration.onnx  →  benchmark/{dev,test}_restored/
(The 96 MB model is not in this repo: it was dropped from the app after this benchmark.)
"""
import sys
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image

ROOT = Path(__file__).parent
session = ort.InferenceSession(sys.argv[1])


def restore(img: Image.Image) -> Image.Image:
    img = img.convert("RGB")
    r = 512 / max(img.size)
    w, h = round(img.width * r), round(img.height * r)
    canvas = Image.new("RGB", (512, 512))
    canvas.paste(img.resize((w, h), Image.BILINEAR), ((512 - w) // 2, (512 - h) // 2))
    x = np.asarray(canvas, np.float32).transpose(2, 0, 1)[None] / 255
    y = session.run(None, {"input": x})[0][0].clip(0, 1).transpose(1, 2, 0)
    out = Image.fromarray((y * 255).astype(np.uint8))
    return out.crop(((512 - w) // 2, (512 - h) // 2, (512 - w) // 2 + w, (512 - h) // 2 + h))


for split in ["dev", "test"]:
    (ROOT / f"{split}_restored").mkdir(exist_ok=True)
    for f in sorted((ROOT / split).glob("*.jpg")):
        restore(Image.open(f)).save(ROOT / f"{split}_restored" / f.name, quality=95)
    print(split, "done")
