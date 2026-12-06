"""Regenerasi ikon launcher Android/iOS dan splash dari geometri Mark Figma. Jalankan: python tool/app_icons/gen.py (butuh Pillow)."""
import sys, os, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mark as M
from mark import SS, gradient, glow_layer
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__))
R = os.path.normpath(os.path.join(HERE, '..', '..')) + os.sep
RES = R + 'android/app/src/main/res/'
dens = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

def save(img, path, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)

def adaptive_bg(canvas):
    """108dp-style canvas: gradient across the whole canvas, glow placed as if the mark were the centered 72/108 box."""
    px = canvas * SS
    box = px * 72 // 108
    off = (px - box) // 2
    u = box / 48
    g = gradient(px).convert('RGBA')
    out = Image.alpha_composite(g, glow_layer(px, u, off, off))
    return out.resize((canvas, canvas), Image.LANCZOS)

for d, k in dens.items():
    # legacy launcher (rounded mark on transparent)
    save(M.mark(round(48 * k), rounded=True), f'{RES}mipmap-{d}/ic_launcher.png')
    c = round(108 * k)
    save(M.mark(c, rounded=False, bg=False, fg=True, canvas=c, inner=round(72 * k)), f'{RES}mipmap-{d}/ic_launcher_foreground.png')
    save(adaptive_bg(c).convert('RGB'), f'{RES}mipmap-{d}/ic_launcher_background.png')
    save(M.mark(c, rounded=False, bg=False, fg=True, canvas=c, inner=round(72 * k), mono=True), f'{RES}mipmap-{d}/ic_launcher_monochrome.png')
# splash icon: 288dp canvas, mark 160dp (fits circle of 192dp for Android 12 mask)
for d, k in {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3}.items():
    c = round(288 * k)
    save(M.mark(c, rounded=True, canvas=c, inner=round(160 * k)), f'{RES}drawable-{d}/splash_icon.png')

# iOS app icon: opaque, full-bleed (iOS applies its own mask)
ic = R + 'ios/Runner/Assets.xcassets/AppIcon.appiconset/'
cj = json.load(open(ic + 'Contents.json'))
for im in cj['images']:
    s = float(im['size'].split('x')[0]) * int(im['scale'][0])
    img = M.mark(round(s), rounded=False).convert('RGB')
    save(img, ic + im['filename'])
# iOS launch image: rounded mark 168pt on transparent
li = R + 'ios/Runner/Assets.xcassets/LaunchImage.imageset/'
for sc, name in ((1, 'LaunchImage.png'), (2, 'LaunchImage@2x.png'), (3, 'LaunchImage@3x.png')):
    save(M.mark(168 * sc, rounded=True), li + name)
print('ok')
