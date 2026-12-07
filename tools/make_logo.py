# Draws the addon's logo: a sword over an original fiery burst emblem.
# Usage: python3 tools/make_logo.py <out-dir>
#   Media/Icon.tga (64x64, the addon list icon) and Logo.png (512x512, for listings).
import math, sys, random
from PIL import Image, ImageDraw, ImageFilter, ImageChops

S = 1024
C = S / 2

def radial(size, stops):
    """Radial gradient: stops = [(t, (r,g,b,a)), ...], t from center (0) to edge (1)."""
    img = Image.new('RGBA', (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = min(1.0, math.hypot(x - size / 2, y - size / 2) / (size / 2))
            for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
                if t0 <= t <= t1:
                    f = (t - t0) / (t1 - t0) if t1 > t0 else 0
                    px[x, y] = tuple(int(a + (b - a) * f) for a, b in zip(c0, c1))
                    break
    return img

def background():
    small = radial(256, [(0, (120, 22, 10, 255)), (0.55, (58, 8, 6, 255)), (1, (14, 3, 3, 255))])
    return small.resize((S, S), Image.BICUBIC)

def burst(seed=7):
    """Flame burst: layered spiky stars with soft glow, hot center to dark edges."""
    rnd = random.Random(seed)
    layers = [
        (0.47, 0.20, 26, (190, 30, 10)),
        (0.40, 0.17, 22, (235, 80, 15)),
        (0.31, 0.13, 18, (255, 150, 30)),
        (0.20, 0.09, 14, (255, 220, 110)),
    ]
    out = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    for outer, inner, points, color in layers:
        mask = Image.new('L', (S, S), 0)
        d = ImageDraw.Draw(mask)
        pts = []
        offset = rnd.random() * math.pi
        for i in range(points * 2):
            ang = offset + i * math.pi / points
            if i % 2 == 0:
                r = outer * S * (0.80 + 0.30 * rnd.random())
                ang += (rnd.random() - 0.5) * 0.12
            else:
                r = inner * S * (0.9 + 0.2 * rnd.random())
            # Flame-like swirl: lean the points.
            ang += 0.10 * (r / (outer * S))
            pts.append((C + r * math.cos(ang), C + r * math.sin(ang)))
        d.polygon(pts, fill=255)
        mask = mask.filter(ImageFilter.GaussianBlur(3))
        glow = mask.filter(ImageFilter.GaussianBlur(28))
        layer = Image.new('RGBA', (S, S), color + (0,))
        layer.putalpha(ImageChops.lighter(mask, glow.point(lambda v: int(v * 0.6))))
        out = Image.alpha_composite(out, layer)
    core = Image.new('L', (S, S), 0)
    ImageDraw.Draw(core).ellipse([C - 70, C - 70, C + 70, C + 70], fill=255)
    core = core.filter(ImageFilter.GaussianBlur(40))
    white = Image.new('RGBA', (S, S), (255, 245, 210, 0))
    white.putalpha(core)
    return Image.alpha_composite(out, white)

def sword():
    """A sword pointing up and to the right, drawn upright then rotated."""
    W = S
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = W / 2
    tip, guard_y, grip_end, pommel_y = 70, 640, 800, 840
    half = 46
    # Blade: two halves for a lit/shadowed bevel, with a dark outline.
    outline = (25, 18, 14, 255)
    blade = [(cx, tip), (cx + half, tip + 120), (cx + half, guard_y), (cx - half, guard_y), (cx - half, tip + 120)]
    d.polygon([(x + (6 if x > cx else -6 if x < cx else 0), y + (6 if y == tip else 0)) for x, y in blade], fill=outline)
    d.polygon([(cx, tip), (cx - half, tip + 120), (cx - half, guard_y), (cx, guard_y)], fill=(235, 238, 245, 255))
    d.polygon([(cx, tip), (cx + half, tip + 120), (cx + half, guard_y), (cx, guard_y)], fill=(160, 168, 185, 255))
    d.line([(cx, tip + 40), (cx, guard_y - 10)], fill=(255, 255, 255, 200), width=6)  # fuller highlight
    # Crossguard (gold) with curled ends.
    gy = guard_y
    d.rounded_rectangle([cx - 190, gy - 6, cx + 190, gy + 46], radius=22, fill=outline)
    d.rounded_rectangle([cx - 182, gy, cx + 182, gy + 40], radius=18, fill=(214, 160, 40, 255))
    d.rounded_rectangle([cx - 182, gy, cx + 182, gy + 16], radius=8, fill=(250, 215, 110, 255))
    for side in (-1, 1):
        ex = cx + side * 182
        d.ellipse([ex - 34, gy - 24, ex + 34, gy + 44], fill=outline)
        d.ellipse([ex - 28, gy - 18, ex + 28, gy + 38], fill=(214, 160, 40, 255))
        d.ellipse([ex - 14, gy - 4, ex + 14, gy + 24], fill=(150, 30, 20, 255))  # ruby
    # Grip (wrapped leather).
    d.rectangle([cx - 30, gy + 40, cx + 30, grip_end], fill=outline)
    d.rectangle([cx - 24, gy + 40, cx + 24, grip_end], fill=(110, 55, 30, 255))
    for y in range(int(gy + 52), int(grip_end), 26):
        d.line([(cx - 24, y), (cx + 24, y + 12)], fill=(70, 32, 18, 255), width=7)
    # Pommel.
    d.ellipse([cx - 52, pommel_y - 58, cx + 52, pommel_y + 46], fill=outline)
    d.ellipse([cx - 45, pommel_y - 51, cx + 45, pommel_y + 39], fill=(214, 160, 40, 255))
    d.ellipse([cx - 22, pommel_y - 28, cx + 22, pommel_y + 16], fill=(150, 30, 20, 255))
    d.ellipse([cx - 12, pommel_y - 22, cx + 2, pommel_y - 8], fill=(255, 140, 120, 255))
    img = img.rotate(-40, resample=Image.BICUBIC, center=(cx, 470))
    shadow = img.split()[3].filter(ImageFilter.GaussianBlur(14))
    sh = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    sh.putalpha(shadow.point(lambda v: int(v * 0.7)))
    sh = ImageChops.offset(sh, 14, 18)
    return Image.alpha_composite(sh, img)

def frame(img):
    """Gold bevelled border like an ability icon, with rounded corners."""
    d = ImageDraw.Draw(img)
    for i, color in enumerate([(40, 26, 8), (120, 84, 24), (232, 186, 80), (150, 104, 30), (60, 38, 10)]):
        inset = 6 + i * 7
        d.rounded_rectangle([inset, inset, S - 1 - inset, S - 1 - inset], radius=70 - i * 6,
                            outline=color + (255,), width=8)
    mask = Image.new('L', (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([4, 4, S - 5, S - 5], radius=72, fill=255)
    img.putalpha(ImageChops.multiply(img.split()[3], mask))
    return img

def logo():
    img = background()
    img = Image.alpha_composite(img, burst())
    img = Image.alpha_composite(img, sword())
    # Soft vignette.
    vignette = radial(256, [(0, (0, 0, 0, 0)), (0.7, (0, 0, 0, 0)), (1, (0, 0, 0, 150))]).resize((S, S), Image.BICUBIC)
    img = Image.alpha_composite(img, vignette)
    return frame(img)

if __name__ == '__main__':
    out = sys.argv[1] if len(sys.argv) > 1 else '.'
    img = logo()
    img.resize((512, 512), Image.LANCZOS).save(f'{out}/Logo.png')
    img.resize((64, 64), Image.LANCZOS).save(f'{out}/Icon.tga')
    img.resize((256, 256), Image.LANCZOS).save(f'{out}/Logo-256.png')
    print('ok')
