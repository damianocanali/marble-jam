"""Side by side: old body vs new body, each with its gloss, on dark and light backgrounds."""
import sys, numpy as np
from PIL import Image
import render_marbles as r
def comp(body, gloss, bg):
    b = np.asarray(Image.open(body).convert("RGBA")).astype(float) / 255
    g = np.asarray(Image.open(gloss).convert("RGBA")).astype(float) / 255
    out = np.ones(b.shape[:2] + (3,)) * bg
    out = out * (1 - b[..., 3:]) + b[..., :3] * b[..., 3:]
    out = out * (1 - g[..., 3:]) + g[..., :3] * g[..., 3:]
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).resize((240, 240), Image.LANCZOS)
out, gloss, pairs = sys.argv[1], sys.argv[2], sys.argv[3:]
rows = len(pairs) // 2
sheet = Image.new("RGB", (240 * 4, 240 * rows), (40, 40, 50))
for i in range(rows):
    for j, bg in enumerate(((0.18, 0.2, 0.26), (0.62, 0.58, 0.55))):
        sheet.paste(comp(pairs[2 * i], gloss, bg), (j * 480, i * 240))
        sheet.paste(comp(pairs[2 * i + 1], gloss, bg), (j * 480 + 240, i * 240))
sheet.save(out)
