"""App Store pictures: a headline over the simulator screenshot. Raw screenshots come from CI and hold invented data only.
Usage: python -X utf8 store/compose.py <raw dir with st-<device>/ and panel/> <out dir>"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

RAW, OUT = Path(sys.argv[1]), Path(sys.argv[2])
TEXT = {
    'panel': ('Take it or skip it?', 'The answer, on top of your delivery app'),
    '1-take': ('What you really keep', 'Dollars an hour, after gas and car costs'),
    '2-skip': ('Skip the bad ones', 'With the reason, in plain words'),
    'blocks': ('A mark for every block', 'See the good one in the list at a glance'),
    '3b-extra': ('Extra order? Compare', 'The extra, your order, and both together (Pro)'),
    '3c-numbers': ('What did that shift pay?', 'Waiting and car costs included (Pro)'),
    '4b-orders': ('Every order, per hour', 'Read from your own earnings page'),
    '5-rules': ('Three simple goals', 'Works in all 50 states'),
}
SETS = {
    'iphone': [('iphone', n) for n in ('panel', '1-take', '2-skip', 'blocks', '3b-extra', '3c-numbers', '4b-orders', '5-rules')],
    'ipad': [('ipad', n) for n in ('1-take', '2-skip', '3b-extra', '3c-numbers', '4b-orders', '5-rules')],
    'duo': [('duo-inner', n) for n in ('2-skip', '3b-extra', '3c-numbers', '4b-orders')] + [('duo-outer', n) for n in ('1-take', '2-skip', '3b-extra', '4b-orders')],
}

BLOCKS = [('Northtown', '14:00 - 17:00', '$51.00'), ('Hillview', '15:00 - 18:00', '$55.50'), ('Harborside', '16:30 - 20:00', '$108.00')]

def font(bold, size):
    return ImageFont.truetype('C:/Windows/Fonts/' + ('segoeuib.ttf' if bold else 'segoeui.ttf'), int(size))

def background(w, h):
    g = Image.new('RGB', (1, h)); a, b = (16, 122, 128), (5, 38, 46)
    for y in range(h): g.putpixel((0, y), tuple(int(a[i] + (b[i] - a[i]) * y / (h - 1)) for i in range(3)))
    return g.resize((w, h)).convert('RGBA')

def block_list(w, h):
    """Our own drawing of a list of delivery blocks, with the invented blocks of the panel test."""
    c = Image.new('RGB', (w, h), (240, 242, 245)); d = ImageDraw.Draw(c); y = int(h * 0.27)
    d.text((60, y), '3 of 3 offers', font=font(True, 58), fill=(25, 30, 36)); y += 120
    for name, when, pay in BLOCKS:
        d.rounded_rectangle((44, y, w - 44, y + 270), 40, fill='white')
        d.text((90, y + 50), name, font=font(True, 48), fill=(25, 30, 36))
        d.text((90, y + 145), when, font=font(False, 44), fill=(105, 112, 122))
        d.text((w - 90 - d.textlength(pay, font=font(True, 58)), y + 95), pay, font=font(True, 58), fill=(25, 30, 36))
        y += 300
    return c

def on_card(raw):
    """The real panel over our own drawn offer card, which is where a driver sees it. The test shows it over the Home Screen."""
    shot = Image.open(raw).convert('RGB'); w, h = shot.size
    card = block_list(w, h) if raw.stem == 'blocks' else Image.open(RAW / 'ocr-golden' / 'ocr' / 'good.png').convert('RGB').resize((w, h), Image.LANCZOS)
    # The panel is pure black with round corners; its lower edge is the last black pixel in a column beside the buttons.
    px = shot.load(); x = int(w * 0.5); bottom = max(y for y in range(60, int(h * 0.25)) if max(px[x, y]) < 6)
    left = min(i for i in range(w) if max(px[i, (60 + bottom) // 2]) < 6); right = max(i for i in range(w) if max(px[i, (60 + bottom) // 2]) < 6 and i < w - 20); top = min(y for y in range(200) if max(px[x, y]) < 6)
    m = Image.new('L', (w, h), 0); ImageDraw.Draw(m).rounded_rectangle((left + 3, top + 3, right - 3, bottom - 3), min(150, (bottom - top) // 2), fill=255)
    card.paste(shot, (0, 0), m)
    return card

def compose(raw, name, out):
    shot = on_card(raw) if raw.parent.name == 'panel' else Image.open(raw).convert('RGB'); w, h = shot.size
    k = min(w, h) / 1206 * (1 if h > w else 0.72)
    c = background(w, h); d = ImageDraw.Draw(c); y = int((120 if h > w else 60) * k)
    for text, bold, size, fill in ((TEXT[name][0], True, 104, 'white'), (TEXT[name][1], False, 56, (190, 236, 232))):
        f = font(bold, size * k)
        while d.textlength(text, font=f) > w * 0.92: f = font(bold, f.size - 3)
        d.text(((w - d.textlength(text, font=f)) / 2, y), text, font=f, fill=fill); y += int(f.size * 1.35)
    top = y + int(45 * k); sw = int(w * (0.86 if h > w else 0.74)); sh = int(sw * h / w)
    # The screenshot runs off the lower edge, so its text stays large enough to read.
    s = shot.resize((sw, sh), Image.LANCZOS); r = int(min(sw, sh) * (0.03 if raw.parent.name == 'ipad' else 0.09)); b = int(12 * k); x = (w - sw) // 2
    shadow = Image.new('RGBA', c.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((x - b, top + 14, x + sw + b, top + sh + b), r + b, fill=(0, 0, 0, 150))
    c.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(int(30 * k))))
    ImageDraw.Draw(c).rounded_rectangle((x - b, top - b, x + sw + b, top + sh + b), r + b, fill=(14, 18, 22, 255))
    m = Image.new('L', (sw, sh), 0); ImageDraw.Draw(m).rounded_rectangle((0, 0, sw, sh), r, fill=255)
    c.paste(s, (x, top), m); c.convert('RGB').save(out, quality=93)

for dev, items in SETS.items():
    (OUT / dev).mkdir(parents=True, exist_ok=True)
    for i, (src, name) in enumerate(items, 1):
        raw = RAW / 'panel' / f'{name}.png' if name in ('panel', 'blocks') else RAW / f'st-{src}' / src / f'{name}.png'
        if not raw.exists(): print('missing', raw); continue
        compose(raw, name, OUT / dev / f'{i:02d}-{src}-{name}.jpg')
    print(dev, len(items))
