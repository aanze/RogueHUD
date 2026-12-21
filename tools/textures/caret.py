"""Caret (down-pointing triangle) for Nightblade drop-down menus and arrow
buttons: Media/caret.tga, 16 x 16, white, antialiased (4x4 supersampling).
Rotated in game (Texture:SetRotation) for the other directions."""
import numpy as np, sys, os
from PIL import Image
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Nightblade', 'Media') + os.sep
N, S = 16, 4
ys, xs = np.mgrid[0:N * S, 0:N * S]
x = (xs + .5) / S; y = (ys + .5) / S
# triangle: top edge y=5 from x=3 to 13, apex (8, 11)
inside = (y >= 5) & (y <= 11) & (x >= 3 + (y - 5) * 5 / 6) & (x <= 13 - (y - 5) * 5 / 6)
a = inside.reshape(N, S, N, S).mean(axis=(1, 3))
img = np.zeros((N, N, 4), np.uint8); img[..., :3] = 255; img[..., 3] = (a * 255 + .5).astype(np.uint8)
img[img[..., 3] == 0, :3] = 0
Image.fromarray(img, 'RGBA').save(os.path.join(OUT, 'caret.tga'), compression=None)
print('caret.tga written')
