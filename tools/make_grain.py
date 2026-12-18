"""A tileable wood grain (grey, about 0.86..1, lines along x) for the lacquered pieces: MarbleJam/Parts/grain.png.

    python3 tools/make_grain.py
"""
import os, sys
import numpy as np
from PIL import Image
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from render_marbles import noise

W, H = 512, 128
x = np.arange(W)[None, :] / W; y = np.arange(H)[:, None] / H
X, Y = np.broadcast_arrays(x, y)
ax, ay = X * 2 * np.pi, Y * 2 * np.pi                     # noise sampled on circles, so the picture tiles both ways
warp = noise(np.cos(ax) * 1.2, np.sin(ax) * 1.2, np.cos(ay) * 0.8 + 3) * 0.9
bands = np.sin((Y * 7 + warp) * 2 * np.pi)
fine = noise(np.cos(ax) * 9, np.sin(ax) * 9, np.cos(ay) * 2 + np.sin(ay) * 2) * 0.5
g = np.clip(0.93 + 0.05 * bands + 0.02 * fine, 0.84, 1.0)
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "MarbleJam", "Parts", "grain.png")
Image.fromarray((g * 255).astype(np.uint8), "L").save(out, optimize=True)
