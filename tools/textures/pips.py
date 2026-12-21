"""Combo point pip textures for Nightblade (Media/pip-*.tga).

Each pip is 12 x 9 logical px in game; textures are drawn at 64 x 64 (power-of-two
sides; the game stretches the image back onto the 12 x 9 pip), antialiased by 4x4
supersampling, straight alpha.
  track : dark body + faint inner hairline (bone 30 %), colours baked.
  fill  : white / greyscale (luminance only): the game tints it with
          SetStatusBarColor (gold, amber at 4, red at 5), gradient and the
          1 px top highlight baked as brightness.
Shapes: pill (satin, aplat), slant (lame, parallelogram), round (braise).
"""
import numpy as np
from PIL import Image
import os, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Nightblade', 'Media') + os.sep
W, H = 64, 64              # power-of-two sides (the game refuses other sizes); the pip is shown at 12 x 9
S = 4                       # supersampling
K = W / 12.0                # texture px per logical px, across
KY = H / 9.0                # and down (the image is stretched back to 12 x 9 in game)

def mask(shape, inset=0.0):
    """Coverage (0..1) of the shape, inset by `inset` logical px."""
    ys, xs = np.mgrid[0:H * S, 0:W * S]
    x = (xs + 0.5) / S / K     # logical coordinates
    y = (ys + 0.5) / S / KY
    w, h, i = 12.0, 9.0, inset
    if shape == 'pill' or shape == 'round':
        r = (2.5 if shape == 'pill' else 4.0) - i    # mockup: 2 px corners (satin), 4 px (braise)
        x0, x1, y0, y1 = i, w - i, i, h - i
        cx = np.clip(x, x0 + r, x1 - r); cy = np.clip(y, y0 + r, y1 - r)
        inside = ((x - cx) ** 2 + (y - cy) ** 2 <= r * r) & (x >= x0) & (x <= x1) & (y >= y0) & (y <= y1)
    else:  # slant: parallelogram, 3 px slant (top shifted right)
        sl = 3.0
        left = sl * (1 - y / h) + i * 1.3
        right = w - sl * (y / h) - i * 1.3
        inside = (x >= left) & (x <= right) & (y >= i) & (y <= h - i)
    m = inside.astype(np.float64).reshape(H, S, W, S).mean(axis=(1, 3))
    return m

def ycoord():
    return (np.mgrid[0:H, 0:W][0] + 0.5) / KY  # logical y per pixel
def xcoord():
    return (np.mgrid[0:H, 0:W][1] + 0.5) / K

def save(name, rgb, a):
    img = np.zeros((H, W, 4), np.uint8)
    img[..., :3] = (np.clip(rgb, 0, 1) * 255 + .5).astype(np.uint8)
    img[..., 3] = (np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)
    img[img[..., 3] == 0, :3] = 0
    Image.fromarray(img, 'RGBA').save(os.path.join(OUT, name + '.tga'), compression=None)
    return img

BONE = np.array([0xeb, 0xe6, 0xdc]) / 255
BACK = np.array([0x09, 0x0b, 0x0f]) / 255

def track(shape):
    outer = mask(shape); inner = mask(shape, 1.0)
    ring = np.clip(outer - inner, 0, 1)
    # body .82 opaque dark, hairline bone at 30 % on top
    a_body = outer * 0.82
    a = a_body + ring * 0.30 * (1 - a_body)
    rgb = (BACK[None, None] * (a_body[..., None]) + BONE[None, None] * (ring * 0.30 * (1 - a_body))[..., None]) / np.maximum(a[..., None], 1e-6)
    return save('pip-%s-track' % shape, rgb, a)

def fill(shape, style):
    m = mask(shape, 0.5)
    y = ycoord() / 9.0; x = xcoord() / 12.0
    if style == 'satin':            # f3dc8e -> d7b252 -> a7832f relative to the base gold d7b252
        lum = np.interp(y, [0, .5, 1], [1.13, 1.0, 0.78])
    elif style == 'lame':           # a7832f -> f3dc8e, left to right
        lum = np.interp(x, [0, 1], [0.78, 1.13])
    elif style == 'braise':         # f7d98a -> dba94a -> 94621f, soft inner glow
        lum = np.interp(y, [0, .45, 1], [1.12, 1.0, 0.68])
        glow = (mask(shape, 1.0) + mask(shape, 1.6) + mask(shape, 2.2) + mask(shape, 2.8)) / 4   # soft, no hard edge
        lum = lum + 0.09 * glow
    else:                           # flat
        lum = np.ones_like(y)
    # the base tint is the gold itself: luminance 1.0 = colour as tinted; store /1.15 so highlights fit in 0..1
    lum = lum / 1.15
    if style in ('satin', 'lame'):  # 1 px inner top highlight
        top = (ycoord() >= 0.9) & (ycoord() < 1.9)
        lum = np.where(top & (m > 0.5), np.maximum(lum, 1.0), lum)
    rgb = np.repeat(lum[..., None], 3, axis=2)
    return save('pip-%s-%s' % (shape, 'flat' if style == 'flat' else 'fill'), rgb, m)

out = {}
for shape in ('pill', 'slant', 'round'):
    out['pip-%s-track' % shape] = track(shape)
out['pip-pill-fill'] = fill('pill', 'satin')
out['pip-slant-fill'] = fill('slant', 'lame')
out['pip-round-fill'] = fill('round', 'braise')
out['pip-pill-flat'] = fill('pill', 'flat')

# Contact sheet (scratch): each texture at 4x over a dark and a light ground, fills tinted gold.
if len(sys.argv) > 2:
    gold = np.array([0.89, 0.74, 0.36]) * 1.15
    cells = []
    for name, img in out.items():
        f = img.astype(np.float64) / 255
        rgb = f[..., :3] * (gold if 'track' not in name else 1)
        for ground in (np.array([0.06, 0.07, 0.09]), np.array([0.75, 0.75, 0.75])):
            c = rgb * f[..., 3:4] + ground * (1 - f[..., 3:4])
            cells.append(np.clip(c, 0, 1))
    pad = np.zeros((H, 8, 3))
    row = np.concatenate(sum([[c, pad] for c in cells], []), axis=1)
    Image.fromarray((row * 255).astype(np.uint8)).resize((row.shape[1] * 3, 48 * 3), Image.LANCZOS).save(sys.argv[2])
print('written:', ', '.join(n + '.tga' for n in out))
