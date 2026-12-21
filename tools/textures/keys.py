"""Key shapes for the "Galet" style of Nightblade's gamepad bars (Media/key-*.tga).

A slot is 32 x 32 logical px in game; textures are drawn at 64 x 64 (power-of-two
sides, 2 texture px per logical px), white, antialiased by 4x4 supersampling,
straight alpha. The game tints them with SetVertexColor.
  key-round      : rounded square (8 px corners), filled; also the icon mask
  key-round-ring : its 1 px outline
  key-disc       : circle (face buttons), filled; also the icon mask
  key-disc-ring  : its 1 px outline
"""
import numpy as np
from PIL import Image
import os, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Nightblade', 'Media') + os.sep
N, S = 64, 4
K = N / 32.0                  # texture px per logical px

def cover(shape, inset):
    ys, xs = np.mgrid[0:N * S, 0:N * S]
    x = (xs + 0.5) / S / K
    y = (ys + 0.5) / S / K
    w, i = 32.0, inset
    if shape == 'round':
        r = 8.0 - i
        x0, x1 = i, w - i
        cx = np.clip(x, x0 + r, x1 - r); cy = np.clip(y, x0 + r, x1 - r)
        inside = ((x - cx) ** 2 + (y - cy) ** 2 <= r * r) & (x >= x0) & (x <= x1) & (y >= x0) & (y <= x1)
    else:
        r = 16.0 - i
        inside = (x - 16.0) ** 2 + (y - 16.0) ** 2 <= r * r
    return inside.astype(np.float64).reshape(N, S, N, S).mean(axis=(1, 3))

def save(name, a):
    img = np.zeros((N, N, 4), np.uint8)
    img[..., :3] = 255
    img[..., 3] = (np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)
    img[img[..., 3] == 0, :3] = 0
    Image.fromarray(img, 'RGBA').save(os.path.join(OUT, name + '.tga'), compression=None)
    print(name + '.tga written')

for shape, base in (('round', 'key-round'), ('disc', 'key-disc')):
    full = cover(shape, 0.0)
    save(base, full)
    save(base + '-ring', full - cover(shape, 1.0))
