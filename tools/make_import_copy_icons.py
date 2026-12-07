# Generates Media/Import(.tga, -Disabled.tga) (a down arrow into a tray) and
# Media/Clipboard(.tga, -Disabled.tga), in the same style as the rename pencil
# (Blizzard's CommonIcons gold/grey glyphs). Usage: python3 tools/make_import_copy_icons.py Media
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from PIL import Image, ImageDraw
from make_rename_icon import render, S

def fit(m):
    bb = m.getbbox()
    m = m.crop(bb)
    box = int(S * 0.80)
    scale = box / max(m.size)
    m = m.resize((max(1, int(m.size[0] * scale)), max(1, int(m.size[1] * scale))), Image.LANCZOS)
    out = Image.new('L', (S, S), 0)
    out.paste(m, ((S - m.size[0]) // 2 - int(S * 0.02), (S - m.size[1]) // 2 - int(S * 0.02)))
    return out

def import_silhouette():
    W = 900
    m = Image.new('L', (W, W), 0)
    d = ImageDraw.Draw(m)
    # Arrow pointing down.
    shaft = 150
    d.rectangle([W / 2 - shaft / 2, 60, W / 2 + shaft / 2, 420], fill=255)
    d.polygon([(W / 2 - 250, 380), (W / 2 + 250, 380), (W / 2, 640)], fill=255)
    # Tray: a U shape under the arrow, separated by a gap.
    t = 110
    left, right, top, bottom = 90, W - 90, 520, 840
    d.rounded_rectangle([left, bottom - t, right, bottom], radius=40, fill=255)
    d.rounded_rectangle([left, top, left + t, bottom], radius=40, fill=255)
    d.rounded_rectangle([right - t, top, right, bottom], radius=40, fill=255)
    # Gap between the arrow head and the tray.
    gap = Image.new('L', (W, W), 0)
    gd = ImageDraw.Draw(gap)
    gd.polygon([(W / 2 - 300, 350), (W / 2 + 300, 350), (W / 2, 700)], fill=255)
    arrow = Image.new('L', (W, W), 0)
    ad = ImageDraw.Draw(arrow)
    ad.rectangle([W / 2 - shaft / 2, 60, W / 2 + shaft / 2, 420], fill=255)
    ad.polygon([(W / 2 - 250, 380), (W / 2 + 250, 380), (W / 2, 640)], fill=255)
    from PIL import ImageChops
    tray = ImageChops.subtract(m, gap)
    return fit(ImageChops.lighter(tray, arrow))

def clipboard_silhouette():
    W = 900
    m = Image.new('L', (W, W), 0)
    d = ImageDraw.Draw(m)
    # Board.
    d.rounded_rectangle([170, 120, 730, 860], radius=60, fill=255)
    # Cut out the paper area, leaving a frame, then put the paper back as lines.
    d.rounded_rectangle([250, 230, 650, 780], radius=24, fill=0)
    for y in (330, 450, 570):
        d.rounded_rectangle([310, y, 590, y + 60], radius=20, fill=255)
    d.rounded_rectangle([310, 690, 480, 750], radius=20, fill=255)
    # Clip on top, separated from the board by a gap.
    d.rounded_rectangle([300, 60, 600, 230], radius=50, fill=0)
    d.rounded_rectangle([320, 80, 580, 210], radius=40, fill=255)
    d.ellipse([400, 20, 500, 120], fill=255)
    d.ellipse([430, 50, 470, 90], fill=0)
    return fit(m)

if __name__ == '__main__':
    outdir = sys.argv[1]
    for name, mask in (('Import', import_silhouette()), ('Clipboard', clipboard_silhouette())):
        gold = render(mask, (255, 228, 70), (214, 160, 12), (255, 240, 150), (160, 100, 2))
        grey = render(mask, (128, 128, 128), (82, 82, 82), (150, 150, 150), (48, 48, 48))
        gold.resize((64, 64), Image.LANCZOS).save(f'{outdir}/{name}.tga')
        grey.resize((64, 64), Image.LANCZOS).save(f'{outdir}/{name}-Disabled.tga')
    print('ok')
