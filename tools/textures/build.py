import re, subprocess, os, sys, math
from PIL import Image
import tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))).replace('\\', '/')
SP = os.path.join(tempfile.gettempdir(), 'roguehud-tex').replace('\\', '/') + '/'
os.makedirs(SP, exist_ok=True)
SRC = ROOT + '/mockups/barres-variantes.html'
OUT = ROOT + '/Nightblade/Media/'
EDGE = r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
s = open(SRC, encoding='utf-8').read()
def sym(i):
    m = re.search(r'<symbol id="%s" viewBox="[^"]*">(.*?)</symbol>' % i, s, re.S); return m.group(1)
def block(name):  # gradient defs
    m = re.search(r'<linearGradient id="%s".*?</linearGradient>' % name, s, re.S); return m.group(0)
main, plus = sym('o-rocaille'), sym('o-rocaille-plus')
BONE = '#ebe6dc'
# 24-grid glyphs from the page
G = {}
for k in ('vial', 'boxLocked', 'boxOpen'):
    G[k] = re.search(k + r": '(.*?)',?\n", s).group(1)
blade_mh = re.search(r"const BLADE_MH = '<svg class=\"blade\" viewBox=\"0 0 24 24\" aria-hidden=\"true\">(.*?)</svg>';", s).group(1)
blade_oh = re.search(r"const BLADE_OH = '<svg class=\"blade\" viewBox=\"0 0 24 24\" aria-hidden=\"true\">(.*?)</svg>';", s).group(1)
drop = re.search(r'<svg class="drop \' \+ \(cls \|\| \'\'\) \+ \'" viewBox="0 0 12 12" aria-hidden="true">(.*?)</svg>', s).group(1)

CELL = 70   # logical spacing between items on the render page
items = []  # (name, logical size, svg markup)
def orn(name, grad, oo, og, withplus):
    gid = grad + '_' + name.replace('-', '')
    attrs = {
        'm':   'fill="url(#%s)" stroke="%s" stroke-width=".9" paint-order="stroke" stroke-linejoin="round"' % (gid, oo),
        'lo':  'fill="none" stroke="%s" stroke-width="3.1" stroke-linecap="round" stroke-linejoin="round"' % oo,
        'ln':  'fill="none" stroke="url(#%s)" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round"' % gid,
        'gem': 'fill="%s" stroke="%s" stroke-width=".9"' % (og, oo),
        'hl':  'fill="#ffffff" fill-opacity=".8"',
    }
    body = main + (plus if withplus else '')
    body = re.sub(r'class="(m|lo|ln|gem|hl)"', lambda m: attrs[m.group(1)], body)
    defs = block(grad).replace('id="%s"' % grad, 'id="%s"' % gid)
    return (name, 64, '<svg width="64" height="64" viewBox="0 0 64 64" overflow="hidden"><defs>%s</defs><g transform="translate(2 4)">%s</g></svg>' % (defs, body))
items.append(orn('orn-elite', 'gGold', '#2a1a06', '#7a1d16', True))
items.append(orn('orn-rare', 'gSilver', '#161a21', '#1f3a5c', False))
items.append(orn('orn-rareelite', 'gSilverHi', '#12151b', '#2a4e7a', True))
def glyph(name, inner, css, vb='0 0 24 24', size=28):
    o = (32 - size) / 2
    css = re.sub(r'(^|\})\s*([^{}]+)\{', lambda m: m.group(1) + ','.join('#g-%s %s' % (name, x.strip().replace('svg *', '*')) for x in m.group(2).split(',')) + '{', css)
    return (name, 32, '<svg id="g-' + name + '" width="32" height="32" viewBox="0 0 32 32"><style>%s</style><svg x="%g" y="%g" width="%g" height="%g" viewBox="%s" overflow="visible">%s</svg></svg>' % (css, o, o, size, size, vb, inner))
STROKE = 'svg *{fill:none;stroke:%s;stroke-width:1.6;stroke-linecap:round;stroke-linejoin:round}.liq{fill:%s;fill-opacity:.35;stroke:none}' % (BONE, BONE)
BLADE = 'path{fill:%s;fill-opacity:.15;stroke:%s;stroke-width:1.1;stroke-linejoin:round}.edge{fill:none;stroke-opacity:.5}' % (BONE, BONE)
items.append(glyph('blade-mh', blade_mh, BLADE))
items.append(glyph('blade-oh', blade_oh, BLADE))
items.append(glyph('drop', drop, 'path{fill:%s}' % BONE, '0 0 12 12', 26))
items.append(glyph('lockbox', G['boxLocked'], STROKE))
items.append(glyph('lockbox-open', G['boxOpen'], STROKE))
items.append(glyph('vial', G['vial'], STROKE))
items.append(('dash-border', 32, '<svg width="32" height="32" viewBox="0 0 32 32"><rect x="1" y="1" width="30" height="30" fill="none" stroke="#fff" stroke-width="1" stroke-dasharray="3 2" stroke-dashoffset="1.5"/></svg>'))

html = ['<!DOCTYPE html><html><head><meta charset="utf-8"><style>html,body{margin:0;background:transparent}div{position:absolute;line-height:0}</style></head><body>']
for i, (n, sz, svg) in enumerate(items):
    html.append('<div style="left:%dpx;top:0">%s</div>' % (i * CELL, svg))
html.append('</body></html>')
open(SP + 'render.html', 'w', encoding='utf-8').write(''.join(html))
W = len(items) * CELL
for bg, f in (('00000000', 'r_t.png'), ('000000ff', 'r_k.png'), ('ffffffff', 'r_w.png')):
    subprocess.run([EDGE, '--headless=new', '--hide-scrollbars', '--force-device-scale-factor=2', '--default-background-color=' + bg,
                    '--window-size=%d,%d' % (W, 80), '--screenshot=' + SP + f, 'file:///' + SP + 'render.html'], capture_output=True)
t = Image.open(SP + 'r_t.png').convert('RGBA'); k = Image.open(SP + 'r_k.png').convert('RGB'); w = Image.open(SP + 'r_w.png').convert('RGB')
# alpha from the black/white pair (robust even if the transparent render is not)
import numpy as np
K = np.asarray(k, dtype=np.float64) / 255; Wt = np.asarray(w, dtype=np.float64) / 255
A = 1 - (Wt - K).mean(axis=2); A = np.clip(A, 0, 1)
C = np.where(A[..., None] > 1e-3, K / np.maximum(A[..., None], 1e-3), 0); C = np.clip(C, 0, 1)
rgba = np.dstack([C, A]); rgba = (rgba * 255 + .5).astype(np.uint8)
recon = Image.fromarray(rgba, 'RGBA')
ta = np.asarray(t)[..., 3]
print('transparent render alpha range:', ta.min(), ta.max(), ' reconstructed alpha max:', rgba[..., 3].max())
os.makedirs(OUT, exist_ok=True)
for i, (n, sz, svg) in enumerate(items):
    x = i * CELL * 2; px = sz * 2
    im = recon.crop((x, 0, x + px, px))
    a = np.array(im); a[0, :, 3] = 0; a[-1, :, 3] = 0; a[:, 0, 3] = 0; a[:, -1, 3] = 0
    edge = max(np.asarray(im)[0, :, 3].max(), np.asarray(im)[-1, :, 3].max(), np.asarray(im)[:, 0, 3].max(), np.asarray(im)[:, -1, 3].max())
    a[a[..., 3] == 0, :3] = 0
    if n.startswith('orn') is False:  # single tone: snap colour to bone (or white), keep alpha
        tone = (255, 255, 255) if n == 'dash-border' else (0xeb, 0xe6, 0xdc)
        a[..., 0], a[..., 1], a[..., 2] = tone
        a[a[..., 3] == 0, :3] = 0
    Image.fromarray(a, 'RGBA').save(OUT + n + '.tga', compression=None)
    print(n, px, 'edge alpha before clearing:', edge)
# soft glow, computed
N = 64; c = (N - 1) / 2; R = 31
yy, xx = np.mgrid[0:N, 0:N]; r = np.hypot(xx - c, yy - c) / R
a = np.clip(1 - r, 0, 1); a = a * a * (3 - 2 * a)   # smoothstep falloff
g = np.zeros((N, N, 4), np.uint8); g[..., :3] = 255; g[..., 3] = (a * 255 + .5).astype(np.uint8)
g[g[..., 3] == 0, :3] = 0
Image.fromarray(g, 'RGBA').save(OUT + 'glow-soft.tga', compression=None)
print('done')
