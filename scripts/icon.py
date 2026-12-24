# Draws the Gigsieve icon (1024x1024, no alpha) and writes the asset catalog (AppIcon, AccentColor).
# A sieve full of offers: some are a yes (green check), some are a no (red cross).
# Original artwork, drawn here. Usage: python scripts/icon.py
from PIL import Image, ImageDraw
import json, os

S, SS = 1024, 3
W = S * SS
img = Image.new('RGB', (W, W))
d = ImageDraw.Draw(img)
for y in range(W):
    t = y / W
    d.line([(0, y), (W, y)], fill=(int(24 - 14 * t), int(128 - 56 * t), int(134 - 54 * t)))
p = lambda v: int(v * W)
WHITE, GREEN, RED, HOLE = (245, 250, 249), (34, 176, 98), (232, 72, 66), (14, 92, 98)


def dot(x, y, r, fill):
    d.ellipse([p(x - r), p(y - r), p(x + r), p(y + r)], fill=fill)


def stroke(pts, w):
    d.line([(p(x), p(y)) for x, y in pts], fill=WHITE, width=p(w), joint='curve')
    for x, y in pts:
        dot(x, y, w / 2, WHITE)


def ball(x, y, r, yes):
    dot(x, y, r + 0.014, WHITE)
    dot(x, y, r, GREEN if yes else RED)
    k = r / 0.13
    if yes:
        stroke([(x - 0.056 * k, y + 0.004 * k), (x - 0.014 * k, y + 0.046 * k), (x + 0.060 * k, y - 0.042 * k)], 0.030 * k)
    else:
        stroke([(x - 0.044 * k, y - 0.044 * k), (x + 0.044 * k, y + 0.044 * k)], 0.030 * k)
        stroke([(x + 0.044 * k, y - 0.044 * k), (x - 0.044 * k, y + 0.044 * k)], 0.030 * k)


# The one in the middle sits behind, a little higher.
ball(0.500, 0.262, 0.128, False)
ball(0.302, 0.382, 0.128, True)
ball(0.698, 0.382, 0.128, True)
# Bowl: a half disc with a mesh of holes.
d.pieslice([p(0.17), p(0.19), p(0.83), p(0.85)], 0, 180, fill=WHITE)
for y, n in [(0.605, 6), (0.683, 5), (0.756, 3)]:
    for i in range(n):
        dot(0.5 + (i - (n - 1) / 2) * 0.092, y, 0.023, HOLE)
d.rounded_rectangle([p(0.10), p(0.490), p(0.90), p(0.558)], radius=p(0.034), fill=WHITE)

cat = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Gigsieve', 'Assets.xcassets')
info = {"info": {"author": "xcode", "version": 1}}
def write(rel, obj):
    f = os.path.join(cat, rel, 'Contents.json')
    os.makedirs(os.path.dirname(f), exist_ok=True)
    json.dump(obj, open(f, 'w', encoding='utf-8', newline='\n'), indent=2)
write('', info)
write('AppIcon.appiconset', {"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], **info})
write('AccentColor.colorset', {"colors": [{"idiom": "universal", "color": {"color-space": "srgb", "components": {"red": "0.070", "green": "0.420", "blue": "0.450", "alpha": "1.000"}}}], **info})
img.resize((S, S), Image.LANCZOS).save(os.path.join(cat, 'AppIcon.appiconset', 'icon.png'))
