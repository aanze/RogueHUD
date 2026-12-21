from PIL import Image, ImageDraw
import os, numpy as np
import tempfile
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))).replace('\\', '/')
D = ROOT + '/Nightblade/Media/'
SP = os.path.join(tempfile.gettempdir(), 'roguehud-tex').replace('\\', '/') + '/'
os.makedirs(SP, exist_ok=True)
names = sorted(f for f in os.listdir(D) if f.endswith('.tga'))
for n in names:
    im = Image.open(D + n); a = np.asarray(im.convert('RGBA'))
    print(n, im.size, im.mode, 'corners', [a[0,0,3], a[0,-1,3], a[-1,0,3], a[-1,-1,3]], 'border max', max(a[0,:,3].max(), a[-1,:,3].max(), a[:,0,3].max(), a[:,-1,3].max()), 'bytes', os.path.getsize(D + n))
pad = 12; cw = 128 + pad * 2
sheet = Image.new('RGBA', (cw * len(names), cw * 2 + 260), (40, 40, 40, 255))
for i, n in enumerate(names):
    im = Image.open(D + n).convert('RGBA')
    for j, bg in enumerate(((13, 15, 19, 255), (225, 222, 214, 255))):
        tile = Image.new('RGBA', (cw, cw), bg)
        tile.alpha_composite(im, ((cw - im.width) // 2, (cw - im.height) // 2))
        sheet.paste(tile, (i * cw, j * cw))
# ornaments at 1x on a mock 28 px bar at the contract position (bar corner at 16,16)
y0 = cw * 2 + 20
for i, n in enumerate(['orn-elite.tga', 'orn-rare.tga', 'orn-rareelite.tga']):
    scene = Image.new('RGBA', (300, 64), (13, 15, 19, 255))
    d = ImageDraw.Draw(scene); d.rectangle((16, 16, 299, 43), fill=(208, 71, 61, 255))
    d.rectangle((16, 16, 299, 16), fill=(238, 122, 106, 255))
    orn = Image.open(D + n).convert('RGBA').resize((64, 64), Image.LANCZOS)
    scene.alpha_composite(orn, (0, 0))
    d = ImageDraw.Draw(scene); d.text((40, 24), '69 %', fill=(255, 255, 255, 255))
    big = scene.resize((600, 128), Image.NEAREST)
    sheet.paste(big if i < 2 else big, ((i % 2) * 620 + 10, y0 + (i // 2) * 0 + (0 if i < 2 else 0)) if i < 2 else (10, y0 + 0)) if False else None
    sheet.paste(scene.resize((600, 128), Image.NEAREST), (10 + (i % 3) * 0, y0 + i * 0)) if False else None
    sheet.paste(scene, (10 + i * 310, y0))
    sheet.paste(scene.resize((300 * 2, 128), Image.NEAREST).crop((0, 0, 300, 128)), (10 + i * 310, y0 + 80))
sheet.save(SP + 'textures-sheet.png'); print(sheet.size)
