"""BMKG Mark renderer from Figma geometry (Mark 48x48: gradient, glow 40@(20,-18) a=.28 blur14, ring r12 stroke5 arc -13..+261deg, dot 8@(27,10) #10b981)."""
from PIL import Image, ImageDraw, ImageFilter
import math
SS = 4
C0 = (0x16, 0x17, 0x29); C1 = (0x2C, 0x2B, 0x5E)

def gradient(px):
    # diagonal TL->BR
    g = Image.new('RGB', (px, px))
    d = g.load()
    for y in range(px):
        for x in range(px):
            t = (x + y) / (2 * (px - 1))
            d[x, y] = tuple(round(C0[i] + (C1[i] - C0[i]) * t) for i in range(3))
    return g

def ring_layer(px, u, ox, oy, color=(255, 255, 255, 255), dot=True):
    """ring+dot on transparent canvas px; unit u (px per mark unit); origin of mark at (ox,oy)."""
    L = Image.new('RGBA', (px, px), (0, 0, 0, 0))
    d = ImageDraw.Draw(L)
    cx, cy, r, w = ox + 24 * u, oy + 24 * u, 12 * u, 5 * u
    box = [cx - r, cy - r, cx + r, cy + r]
    # draw ring as polyline-free arc: outer minus inner via PIL arc with width
    d.arc([cx - r - w / 2, cy - r - w / 2, cx + r + w / 2, cy + r + w / 2], start=347, end=261, fill=color, width=round(w))
    for ang in (347, 261):
        a = math.radians(ang)
        x, y = cx + r * math.cos(a), cy + r * math.sin(a)
        d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=color)
    if dot:
        x, y = ox + 31 * u, oy + 14 * u
        d.ellipse([x - 4 * u, y - 4 * u, x + 4 * u, y + 4 * u], fill=(0x10, 0xB9, 0x81, 255))
    return L

def glow_layer(px, u, ox, oy):
    L = Image.new('RGBA', (px, px), (0, 0, 0, 0))
    d = ImageDraw.Draw(L)
    x0, y0 = ox + 20 * u, oy - 18 * u
    d.ellipse([x0, y0, x0 + 40 * u, y0 + 40 * u], fill=(0x6D, 0x6F, 0xF2, round(255 * .28)))
    return L.filter(ImageFilter.GaussianBlur(7 * u))

def rrect_mask(px, ox, oy, size, radius):
    m = Image.new('L', (px, px), 0)
    ImageDraw.Draw(m).rounded_rectangle([ox, oy, ox + size - 1, oy + size - 1], radius=radius, fill=255)
    return m

def mark(size, rounded=True, bg=True, fg=True, canvas=None, inner=None, mono=False):
    """Render. size=output px. canvas: output canvas px (default size). inner: mark side in px inside canvas (default full)."""
    canvas = canvas or size
    inner = inner or canvas
    px, mpx = canvas * SS, inner * SS
    off = (px - mpx) // 2
    u = mpx / 48
    out = Image.new('RGBA', (px, px), (0, 0, 0, 0))
    if bg:
        g = gradient(px).convert('RGBA') if inner == canvas else None
        if g is None:
            g = Image.new('RGBA', (px, px), (0, 0, 0, 0))
            gi = gradient(mpx).convert('RGBA')
            g.paste(gi, (off, off))
        g2 = Image.alpha_composite(g, glow_layer(px, u, off, off))
        mask = rrect_mask(px, off, off, mpx, 16 * u) if rounded else rrect_mask(px, off, off, mpx, 0)
        bgimg = Image.new('RGBA', (px, px), (0, 0, 0, 0))
        bgimg.paste(g2, (0, 0), mask)
        out = Image.alpha_composite(out, bgimg)
    if fg:
        col = (255, 255, 255, 255)
        out = Image.alpha_composite(out, ring_layer(px, u, off, off, col, dot=not mono) if not mono else mono_layer(px, u, off))
    return out.resize((canvas, canvas), Image.LANCZOS)

def mono_layer(px, u, off):
    L = ring_layer(px, u, off, off, (255, 255, 255, 255), dot=False)
    d = ImageDraw.Draw(L)
    x, y = off + 31 * u, off + 14 * u
    d.ellipse([x - 4 * u, y - 4 * u, x + 4 * u, y + 4 * u], fill=(255, 255, 255, 255))
    return L
