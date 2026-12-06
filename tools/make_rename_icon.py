# Generates Media/Rename.tga (gold) and Media/Rename-Disabled.tga (grey).
# Usage: python3 tools/make_rename_icon.py Media
#
# Draws a pencil icon in the style of Blizzard's CommonIcons gold/grey glyphs
# (solid shape, diagonal gold gradient, light top-left rim, dark bottom-right bevel,
# soft drop shadow). Rendered at 512px and downsampled.
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import math, sys

S = 512

def silhouette():
    # Pencil drawn horizontally pointing left in a local frame, then rotated so the tip
    # points to the bottom-left. Pieces are separated by small gaps (like the trash slots).
    W, H = 900, 900
    m = Image.new('L', (W, H), 0)
    d = ImageDraw.Draw(m)
    cy = H // 2
    t = 190          # pencil thickness
    x0 = 120         # tip point
    lead_end = x0 + 70
    cone_end = x0 + 190
    gap = 22
    body_end = 600
    ferrule_end = body_end + gap + 60
    eraser_end = ferrule_end + gap + 78
    top, bot = cy - t // 2, cy + t // 2
    # lead (tip point)
    lead_half = (t / 2) * (lead_end - x0) / (cone_end - x0)
    d.polygon([(x0, cy), (lead_end, cy - lead_half), (lead_end, cy + lead_half)], fill=255)
    # wood cone (separated from the lead by a gap)
    a = lead_end + gap * 0.9
    ah = (t / 2) * (a - x0) / (cone_end - x0)
    d.polygon([(a, cy - ah), (cone_end, top), (cone_end, bot), (a, cy + ah)], fill=255)
    # body
    b0 = cone_end + gap
    d.rectangle([b0, top, body_end, bot], fill=255)
    # ferrule
    f0 = body_end + gap
    d.rectangle([f0, top - 8, ferrule_end, bot + 8], fill=255)
    # eraser, rounded end
    e0 = ferrule_end + gap
    d.rounded_rectangle([e0, top, eraser_end, bot], radius=48, fill=255)
    # rotate: tip (left) to bottom-left
    m = m.rotate(45, resample=Image.BICUBIC, center=(W / 2, H / 2))
    bb = m.getbbox()
    m = m.crop(bb)
    # fit into the icon box with margin for the shadow
    box = int(S * 0.84)
    scale = box / max(m.size)
    m = m.resize((max(1, int(m.size[0] * scale)), max(1, int(m.size[1] * scale))), Image.LANCZOS)
    out = Image.new('L', (S, S), 0)
    ox = (S - m.size[0]) // 2 - int(S * 0.02)
    oy = (S - m.size[1]) // 2 - int(S * 0.02)
    out.paste(m, (ox, oy))
    return out

def shift(img, dx, dy):
    return ImageChops.offset(img, dx, dy)

def render(mask, top, bottom, rim, bevel):
    # Diagonal gradient (light top-left -> darker bottom-right)
    grad = Image.new('RGBA', (S, S))
    px = grad.load()
    for y in range(S):
        for x in range(S):
            t = min(1, max(0, (x * 0.35 + y * 0.65) / S))
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
    fill = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    fill.paste(grad, (0, 0), mask)

    # Rim light on top-left edges, bevel shadow on bottom-right edges (inside the shape)
    k = 7
    rim_mask = ImageChops.subtract(mask, shift(mask, k, k)).filter(ImageFilter.GaussianBlur(2))
    bev_mask = ImageChops.subtract(mask, shift(mask, -k, -k)).filter(ImageFilter.GaussianBlur(2))
    rim_mask = ImageChops.multiply(rim_mask, mask)
    bev_mask = ImageChops.multiply(bev_mask, mask)
    fill.paste(Image.new('RGBA', (S, S), rim + (255,)), (0, 0), rim_mask.point(lambda v: int(v * 0.85)))
    fill.paste(Image.new('RGBA', (S, S), bevel + (255,)), (0, 0), bev_mask)

    # Soft drop shadow down-right, plus a faint dark halo
    shadow_mask = shift(mask, 10, 14).filter(ImageFilter.GaussianBlur(12)).point(lambda v: int(v * 0.85))
    halo = mask.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.GaussianBlur(6)).point(lambda v: int(v * 0.5))
    shadow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    shadow.paste(Image.new('RGBA', (S, S), (0, 0, 0, 255)), (0, 0), ImageChops.lighter(shadow_mask, halo))
    out = Image.alpha_composite(shadow, fill)
    return out

if __name__ == '__main__':
    outdir = sys.argv[1]
    mask = silhouette()
    gold = render(mask, (255, 228, 70), (214, 160, 12), (255, 240, 150), (160, 100, 2))
    grey = render(mask, (128, 128, 128), (82, 82, 82), (150, 150, 150), (48, 48, 48))
    for name, img in (('Rename', gold), ('Rename-Disabled', grey)):
        small = img.resize((64, 64), Image.LANCZOS)
        small.save(f'{outdir}/{name}.tga')
    print('ok')
