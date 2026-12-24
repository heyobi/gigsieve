# Draws the Gigsieve icon (1024x1024, no alpha) and writes the asset catalog (AppIcon, AccentColor).
# A sieve seen from the front: coins wait above the mesh, one good coin with a check mark has come through.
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
WHITE, GOLD, RIM, GREEN = (245, 250, 249), (250, 196, 72), (214, 152, 38), (31, 158, 92)


def coin(x, y, r, fill=GOLD, rim=RIM):
    d.ellipse([p(x - r), p(y - r), p(x + r), p(y + r)], fill=rim)
    q = r * 0.84
    d.ellipse([p(x - q), p(y - q), p(x + q), p(y + q)], fill=fill)


# Coins still in the sieve.
coin(0.36, 0.265, 0.075); coin(0.53, 0.205, 0.075); coin(0.66, 0.285, 0.075)
# Bowl: a half disc with a mesh of holes.
d.pieslice([p(0.20), p(0.05), p(0.80), p(0.65)], 0, 180, fill=WHITE)
for row, (y, n) in enumerate([(0.425, 6), (0.495, 5), (0.560, 4)]):
    for i in range(n):
        x = 0.5 + (i - (n - 1) / 2) * 0.083
        d.ellipse([p(x - 0.021), p(y - 0.021), p(x + 0.021), p(y + 0.021)], fill=(17, 102, 108))
d.rounded_rectangle([p(0.13), p(0.325), p(0.87), p(0.385)], radius=p(0.03), fill=WHITE)
# The offer worth taking.
coin(0.5, 0.795, 0.12, fill=WHITE, rim=GREEN)
pts = [(0.447, 0.797), (0.487, 0.836), (0.556, 0.757)]
d.line([(p(x), p(y)) for x, y in pts], fill=GREEN, width=p(0.030), joint='curve')
for x, y in pts:
    d.ellipse([p(x - 0.015), p(y - 0.015), p(x + 0.015), p(y + 0.015)], fill=GREEN)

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
