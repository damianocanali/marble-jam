"""Contact sheet of rendered marbles (body + gloss) for looking at: python3 tools/sheet.py out.png [ids...]"""
import os, sys
import numpy as np
from PIL import Image
import render_marbles as r
from skins_art import SKINS

def main(out, ids, cell=200, cols=4):
    ids = ids or list(SKINS)
    rows = (len(ids) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * cell, rows * cell), (46, 50, 64))
    for i, sid in enumerate(ids):
        kind = SKINS[sid][0]
        img = r.composite(f"marble-{sid}.png", f"gloss-{kind}.png", bg=(0.18, 0.2, 0.26) if (i // cols + i) % 2 == 0 else (0.62, 0.58, 0.55))
        tile = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8)).resize((cell - 16, cell - 16), Image.LANCZOS)
        sheet.paste(tile, ((i % cols) * cell + 8, (i // cols) * cell + 8))
    sheet.save(out)

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
