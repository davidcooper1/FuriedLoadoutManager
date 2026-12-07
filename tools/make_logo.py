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
    """A longsword pointing up and to the right, drawn upright then rotated: long narrow
    blade with a fuller and bevelled edges, curved crossguard, wrapped grip, pommel."""
    W = S
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = W / 2
    outline = (25, 18, 14, 255)
    gold, gold_light, gold_dark = (214, 160, 40, 255), (250, 215, 110, 255), (150, 100, 20, 255)
    ruby = (150, 30, 20, 255)
    tip, taper, guard_y, grip_end, pommel_y = 20, 120, 690, 850, 892
    half = 32          # blade half width
    ricasso = 26       # narrower blade just above the guard

    # Blade outline, then its two bevelled faces (lit left, shaded right).
    blade = [(cx, tip), (cx + half, tip + taper), (cx + half, guard_y - 40),
             (cx + ricasso, guard_y - 20), (cx + ricasso, guard_y),
             (cx - ricasso, guard_y), (cx - ricasso, guard_y - 20), (cx - half, guard_y - 40),
             (cx - half, tip + taper)]
    d.polygon([(x + (7 if x > cx else -7 if x < cx else 0), y - (8 if y == tip else 0)) for x, y in blade],
              fill=outline)
    left = [(cx, tip), (cx - half, tip + taper), (cx - half, guard_y - 40), (cx - ricasso, guard_y - 20),
            (cx - ricasso, guard_y), (cx, guard_y)]
    right = [(x if x == cx else 2 * cx - x, y) for x, y in left]
    d.polygon(left, fill=(232, 236, 244, 255))
    d.polygon(right, fill=(150, 158, 176, 255))
    # Edge bevels: a thin bright line along the left edge, dark along the right.
    d.line([(cx - half + 5, tip + taper), (cx - half + 5, guard_y - 42)], fill=(255, 255, 255, 255), width=5)
    d.line([(cx - 3, tip + 12), (cx - half + 5, tip + taper)], fill=(255, 255, 255, 255), width=5)
    d.line([(cx + half - 5, tip + taper), (cx + half - 5, guard_y - 42)], fill=(110, 116, 132, 255), width=5)
    # Fuller: a groove down the middle from the guard to two thirds up the blade.
    fuller_top = tip + taper + 150
    d.rounded_rectangle([cx - 9, fuller_top, cx + 9, guard_y - 30], radius=9, fill=(96, 104, 122, 255))
    d.rounded_rectangle([cx - 9, fuller_top, cx - 2, guard_y - 30], radius=4, fill=(70, 76, 92, 255))
    d.line([(cx + 5, fuller_top + 10), (cx + 5, guard_y - 40)], fill=(205, 212, 226, 255), width=3)

    # Crossguard: quillons that sweep slightly toward the blade, with a central block.
    gy = guard_y
    for side in (-1, 1):
        q = [(cx + side * 20, gy - 4), (cx + side * 150, gy - 22), (cx + side * 178, gy - 46),
             (cx + side * 196, gy - 30), (cx + side * 172, gy + 6), (cx + side * 150, gy + 26),
             (cx + side * 20, gy + 34)]
        d.polygon([(x + side * 6, y + (6 if y > gy else -6)) for x, y in q], fill=outline)
        d.polygon(q, fill=gold)
        d.line([(cx + side * 24, gy + 2), (cx + side * 150, gy - 14), (cx + side * 176, gy - 36)],
               fill=gold_light, width=8)
        d.ellipse([cx + side * 186 - 18, gy - 56, cx + side * 186 + 18, gy - 20], fill=outline)
        d.ellipse([cx + side * 186 - 13, gy - 51, cx + side * 186 + 13, gy - 25], fill=gold_light)
    d.rounded_rectangle([cx - 44, gy - 22, cx + 44, gy + 46], radius=14, fill=outline)
    d.rounded_rectangle([cx - 38, gy - 16, cx + 38, gy + 40], radius=11, fill=gold)
    d.rounded_rectangle([cx - 38, gy - 16, cx + 38, gy - 2], radius=6, fill=gold_light)
    d.ellipse([cx - 17, gy - 5, cx + 17, gy + 29], fill=outline)
    d.ellipse([cx - 13, gy - 1, cx + 13, gy + 25], fill=ruby)
    d.ellipse([cx - 7, gy + 2, cx + 1, gy + 10], fill=(255, 140, 120, 255))

    # Grip: leather with a spiral wire wrap, and gold ferrules at each end.
    g0, g1 = gy + 40, grip_end
    d.rectangle([cx - 27, g0, cx + 27, g1], fill=outline)
    d.rectangle([cx - 21, g0, cx + 21, g1], fill=(112, 56, 30, 255))
    d.rectangle([cx - 21, g0, cx - 10, g1], fill=(140, 74, 40, 255))
    for y in range(int(g0 + 14), int(g1 - 6), 18):
        d.line([(cx - 21, y), (cx + 21, y + 10)], fill=(66, 30, 16, 255), width=6)
        d.line([(cx - 21, y - 2), (cx + 21, y + 8)], fill=(196, 150, 70, 255), width=2)
    for fy in (g0, g1 - 10):
        d.rounded_rectangle([cx - 31, fy - 4, cx + 31, fy + 14], radius=6, fill=outline)
        d.rounded_rectangle([cx - 26, fy, cx + 26, fy + 10], radius=4, fill=gold)

    # Pommel: a faceted gold disc with a ruby.
    d.ellipse([cx - 50, pommel_y - 48, cx + 50, pommel_y + 50], fill=outline)
    d.ellipse([cx - 43, pommel_y - 41, cx + 43, pommel_y + 43], fill=gold)
    d.pieslice([cx - 43, pommel_y - 41, cx + 43, pommel_y + 43], 180, 315, fill=gold_light)
    d.ellipse([cx - 30, pommel_y - 28, cx + 30, pommel_y + 30], fill=gold_dark)
    d.ellipse([cx - 22, pommel_y - 20, cx + 22, pommel_y + 22], fill=ruby)
    d.ellipse([cx - 12, pommel_y - 14, cx + 0, pommel_y - 2], fill=(255, 140, 120, 255))

    img = img.rotate(-40, resample=Image.BICUBIC, center=(cx, 470))
    img = img.resize((int(W * 0.94), int(W * 0.94)), Image.LANCZOS)
    canvas = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    canvas.paste(img, ((W - img.width) // 2 + 6, (W - img.height) // 2 + 14))
    img = canvas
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
