"""Diagonal hatch for RogueHUD's bleed slice: Media/hatch.tga, 64 x 64,
white stripes on transparent (tinted in game), tiles seamlessly in both
directions (period 8 px, 45 degrees), antialiased (4x4 supersampling)."""
import numpy as np, sys, os
from PIL import Image
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'RogueHUD', 'Media') + os.sep
N, S, PERIOD, WIDTH = 64, 4, 8.0, 3.2
ys, xs = np.mgrid[0:N * S, 0:N * S]
X = (xs + .5) / S; Y = (ys + .5) / S
m = ((X + Y) % PERIOD) < WIDTH
a = m.reshape(N, S, N, S).mean(axis=(1, 3))
img = np.zeros((N, N, 4), np.uint8)
img[..., :3] = 255
img[..., 3] = np.round(a * 255).astype(np.uint8)
Image.fromarray(img, 'RGBA').save(OUT + 'hatch.tga')
print('hatch.tga', img.shape, 'alpha range', img[..., 3].min(), img[..., 3].max())
