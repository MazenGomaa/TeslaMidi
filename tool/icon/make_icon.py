"""Draws the Tesla MIDI launcher icon (own drawing) in a 108-unit adaptive
icon space; content stays inside the 66-unit safe circle.

Regenerate: python3 tool/icon/make_icon.py android/app/src/main/res
(needs Pillow). Writes the legacy icon, the adaptive foreground and the
monochrome layer for every density."""
import sys
from PIL import Image, ImageDraw

BG = (0x1B, 0x20, 0x25, 255)
TOROID = (0xE4, 0xE7, 0xEA, 255)
TOROID_SHADE = (0xB4, 0xBB, 0xC2, 255)
COIL = (0xB8, 0x86, 0x4B, 255)       # copper winding
COIL_LINE = (0x7A, 0x55, 0x2C, 255)
BASE = (0x5A, 0x63, 0x6B, 255)
SPARK = (0xF7, 0x67, 0x07, 255)
SPARK_CORE = (0xF2, 0xD4, 0x3D, 255)

BOLT_R = [(69, 37.5), (73.5, 34.5), (71.5, 31.5), (76.5, 29)]
BOLT_L = [(39, 37.5), (34.5, 34.5), (36.5, 31.5), (31.5, 29)]
BOLT_T = [(54, 34), (57, 29.5), (52.5, 27), (55.5, 21.5)]


def draw(px, layer, mono=False):
    """layer: 'fg' (transparent), 'legacy' (rounded square with bg)."""
    ss = 8
    S = px * ss
    k = S / 108.0
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def c(col):
        return (255, 255, 255, 255) if mono else col

    def box(x0, y0, x1, y1):
        return [x0 * k, y0 * k, x1 * k, y1 * k]

    def pts(p):
        return [(x * k, y * k) for x, y in p]

    # base
    d.rounded_rectangle(box(41, 74, 67, 79.5), radius=1.6 * k, fill=c(BASE))
    # secondary coil with windings
    d.rectangle(box(48.5, 45, 59.5, 74.5), fill=c(COIL))
    if not mono:
        y = 47.0
        while y < 73.5:
            d.line([(48.5 * k, y * k), (59.5 * k, y * k)], fill=COIL_LINE,
                   width=max(1, int(0.55 * k)))
            y += 2.2
    # toroid
    d.ellipse(box(37, 34, 71, 47), fill=c(TOROID))
    if not mono:
        d.ellipse(box(44, 39, 64, 44.5), fill=TOROID_SHADE)
        d.ellipse(box(40, 35.2, 68, 39.5), fill=(0xFF, 0xFF, 0xFF, 255))
    else:
        d.ellipse(box(44, 39, 64, 44.5), fill=(0, 0, 0, 0))
    # sparks
    for bolt in (BOLT_R, BOLT_L, BOLT_T):
        d.line(pts(bolt), fill=c(SPARK), width=int(3.0 * k), joint='curve')
        if not mono:
            d.line(pts(bolt), fill=SPARK_CORE, width=int(1.1 * k),
                   joint='curve')
    if layer == 'legacy':
        # crop the 108 canvas to the 66 safe zone + margin so it fills 48 dp
        m = 15 * k
        img = img.crop((int(m), int(m), int(S - m), int(S - m)))
        bg = Image.new('RGBA', img.size, (0, 0, 0, 0))
        dd = ImageDraw.Draw(bg)
        dd.rounded_rectangle([0, 0, img.size[0] - 1, img.size[1] - 1],
                             radius=int(img.size[0] * 0.2), fill=BG)
        bg.alpha_composite(img)
        img = bg
    return img.resize((px, px), Image.LANCZOS)


if __name__ == '__main__':
    res = sys.argv[1]
    dens = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
    for name, f in dens.items():
        draw(int(48 * f), 'legacy').save(f'{res}/mipmap-{name}/ic_launcher.png')
        draw(int(108 * f), 'fg').save(
            f'{res}/mipmap-{name}/ic_launcher_foreground.png')
        draw(int(108 * f), 'fg', mono=True).save(
            f'{res}/mipmap-{name}/ic_launcher_monochrome.png')
