"""Diagonal hatch for Nightblade's bleed slice: Media/hatch-wide.tga, 512 x 64.

It is used as a status bar's own texture: the game maps it over the whole bar
(about 300 x 40 px on screen, nearly the same proportions) and shows the part
the fill covers, so nothing is tiled or stretched by our code. White, tinted
in game: full alpha on the stripes, a light veil between them. Antialiased
(4x4 supersampling)."""
import numpy as np, sys, os
from PIL import Image
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Nightblade', 'Media') + os.sep
W, H, S = 512, 64, 4
PERIOD, STRIPE, VEIL = 12.8, 5.4, 0.30
ys, xs = np.mgrid[0:H * S, 0:W * S]
X = (xs + .5) / S; Y = (ys + .5) / S
m = ((X + Y) % PERIOD) < STRIPE
cov = m.reshape(H, S, W, S).mean(axis=(1, 3))
a = VEIL + (1 - VEIL) * cov
img = np.zeros((H, W, 4), np.uint8)
img[..., :3] = 255
img[..., 3] = np.round(a * 255).astype(np.uint8)
Image.fromarray(img, 'RGBA').save(OUT + 'hatch-wide.tga')
print('hatch-wide.tga', img.shape, 'alpha range', img[..., 3].min(), img[..., 3].max())
