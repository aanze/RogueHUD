"""Kill marks for Nightblade's « Mise à mort »: Media/kill-skull.tga (the
bleeds will kill) and Media/kill-exec.tga (Eviscerate kills). 64 x 64,
bone / gold on a dark round plate, antialiased (4x4 supersampling)."""
import numpy as np, sys, os
from PIL import Image
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), 'Nightblade', 'Media') + os.sep
N, S = 64, 4
ys, xs = np.mgrid[0:N * S, 0:N * S]
X = (xs + .5) / S; Y = (ys + .5) / S

def cov(m): return m.reshape(N, S, N, S).mean(axis=(1, 3))
def circle(cx, cy, r): return (X - cx) ** 2 + (Y - cy) ** 2 <= r * r
def ellipse(cx, cy, rx, ry): return ((X - cx) / rx) ** 2 + ((Y - cy) / ry) ** 2 <= 1
def rect(x0, y0, x1, y1): return (X >= x0) & (X <= x1) & (Y >= y0) & (Y <= y1)
def poly(pts):
    inside = np.zeros_like(X, bool); n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]; x2, y2 = pts[(i + 1) % n]
        cond = ((y1 > Y) != (y2 > Y)) & (X < (x2 - x1) * (Y - y1) / (y2 - y1 + 1e-9) + x1)
        inside ^= cond
    return inside

DARK = np.array([0.035, 0.043, 0.059]); RIM = np.array([0.89, 0.741, 0.357])
BONE = np.array([0.922, 0.902, 0.863]); GOLD = np.array([0.95, 0.80, 0.42])

def compose(layers):
    rgb = np.zeros((N, N, 3)); a = np.zeros((N, N))
    for m, col, alpha in layers:
        c = cov(m) * alpha
        rgb = rgb * (1 - c[..., None]) + col * c[..., None]
        a = a + c * (1 - a)
    rgb = np.where(a[..., None] > 1e-4, rgb / np.maximum(a[..., None], 1e-4) * 0 + rgb, 0)
    return rgb, a

def save(name, layers):
    # premultiplied composite -> straight alpha
    rgbp = np.zeros((N, N, 3)); a = np.zeros((N, N))
    for m, col, alpha in layers:
        c = cov(m) * alpha
        rgbp = rgbp * (1 - c[..., None]) + col * c[..., None]
        a = c + a * (1 - c)
    rgb = np.where(a[..., None] > 1e-4, rgbp / np.maximum(a[..., None], 1e-4), 0)
    img = np.zeros((N, N, 4), np.uint8)
    img[..., :3] = (np.clip(rgb, 0, 1) * 255 + .5).astype(np.uint8)
    img[..., 3] = (np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)
    img[img[..., 3] == 0, :3] = 0
    Image.fromarray(img, 'RGBA').save(os.path.join(OUT, name + '.tga'), compression=None)
    return img

plate = circle(32, 32, 30); inner = circle(32, 32, 28)
# Skull: cranium + jaw, eye sockets and nose cut out (dark shows through).
cranium = ellipse(32, 27, 15, 14) | rect(22, 30, 42, 41)
jaw = rect(25, 40, 39, 47)
eyes = ellipse(26, 30, 4.2, 4.6) | ellipse(38, 30, 4.2, 4.6)
nose = poly([(32, 34), (29.5, 39), (34.5, 39)])
teeth = rect(28.6, 43, 29.6, 47) | rect(31.5, 43, 32.5, 47) | rect(34.4, 43, 35.4, 47)
skull = (cranium | jaw) & ~eyes & ~nose & ~teeth
sk = save('kill-skull', [(plate, RIM, 0.95), (inner, DARK, 0.92), (skull, BONE, 1.0)])
# Execute: a dagger, point down-left, gold, on the same plate.
c, s = np.cos(np.radians(-45)), np.sin(np.radians(-45))
def rot(pts): return [(32 + (x - 32) * c - (y - 32) * s, 32 + (x - 32) * s + (y - 32) * c) for x, y in pts]
blade = poly(rot([(32, 9), (36, 14), (35.2, 38), (28.8, 38), (28, 14)]))
guard = poly(rot([(22, 38), (42, 38), (42, 42), (22, 42)]))
grip = poly(rot([(29.6, 42), (34.4, 42), (34.4, 52), (29.6, 52)]))
pommel = poly(rot([(28, 52), (36, 52), (36, 56), (28, 56)]))
edge = poly(rot([(32, 11), (33.2, 14), (32.6, 37), (31.6, 37)]))
ex = save('kill-exec', [(plate, RIM, 0.95), (inner, DARK, 0.92), (blade, BONE, 1.0), (edge, np.array([1, 1, 1]), 0.6),
                        (guard | pommel, GOLD, 1.0), (grip, np.array([0.55, 0.42, 0.2]), 1.0)])
if len(sys.argv) > 2:
    cells = []
    for img in (sk, ex):
        f = img.astype(float) / 255
        for ground in (np.array([0.1, 0.12, 0.15]), np.array([0.7, 0.7, 0.7])):
            cells.append(f[..., :3] * f[..., 3:4] + ground * (1 - f[..., 3:4]))
    row = np.concatenate(cells, axis=1)
    Image.fromarray((row * 255).astype(np.uint8)).resize((row.shape[1] * 3, N * 3), Image.NEAREST).save(sys.argv[2])
print('kill-skull.tga, kill-exec.tga written')
