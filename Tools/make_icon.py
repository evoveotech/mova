#!/usr/bin/env python3
"""MOVA app icon — v6 mark (a heart with an M-shaped pulse cut through it).

Drawn from the vector geometry below; there is no raster master. Light is a
white heart on coral, dark a coral heart on charcoal, tinted a grey heart on
black for iOS to colour.

Usage: make_icon.py -> writes every shipped icon slot (iOS, macOS, watchOS
iconsets + Android adaptive drawables), the in-app mark and the README logo.
Needs pillow + numpy.
"""
import json
import os
import numpy as np
from PIL import Image, ImageDraw

OUT = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(OUT)

# Geometry on a 1024 canvas. Heart: start point, then cubic segments.
HEART = [(512, 806),
         ((462, 770), (214, 612), (214, 424)), ((214, 320), (292, 246), (386, 246)),
         ((440, 246), (486, 272), (512, 314)), ((538, 272), (584, 246), (638, 246)),
         ((732, 246), (810, 320), (810, 424)), ((810, 612), (562, 770), (512, 806))]
HEART_CENTRE = (512, 526)
HEART_SCALE = 1.08
HEART_ROUNDING = 14
PULSE = [(100, 530), (336, 530), (420, 384), (512, 650), (604, 384), (688, 530), (924, 530)]
PULSE_WIDTH = 54
PULSE_WIDTH_SMALL = 70   # at 64px and below the M closes up without this

# (tile top, tile bottom, heart top, heart bottom)
LIGHT = ('#FF7A5C', '#F0244F', '#FFFFFF', '#FFECEC')
DARK = ('#2A2A2E', '#0C0C0E', '#FF7A5C', '#F0244F')
TINTED = ('#000000', '#000000', '#FFFFFF', '#B4B4B8')


def hx(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def gradient(S, top, bottom, y0=0.0, y1=1.0):
    """Vertical gradient; y0/y1 are the fractions where it starts and ends."""
    t = np.clip(((np.arange(S) + 0.5) / S - y0) / (y1 - y0), 0, 1)[:, None]
    rows = np.array(hx(top)) * (1 - t) + np.array(hx(bottom)) * t
    return Image.fromarray(np.repeat(rows.round().astype(np.uint8)[:, None, :], S, axis=1)).convert('RGBA')


def heart_mask(S, scale=1.0, small=False):
    W = S * 4
    k = W / 1024 * HEART_SCALE * scale
    at = lambda p: (W / 2 + (p[0] - HEART_CENTRE[0]) * k, W / 2 + (p[1] - HEART_CENTRE[1]) * k)
    outline, p0 = [], HEART[0]
    for p1, p2, p3 in HEART[1:]:
        for t in np.linspace(0, 1, 300):
            u = 1 - t
            outline.append(at([u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d
                               for a, b, c, d in zip(p0, p1, p2, p3)]))
        p0 = p3
    mask = Image.new('L', (W, W), 0)
    d = ImageDraw.Draw(mask)
    dot = lambda p, r, fill: d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=fill)
    d.polygon(outline, fill=255)
    for p in outline:
        dot(p, HEART_ROUNDING * k, 255)
    width = (PULSE_WIDTH_SMALL if small else PULSE_WIDTH) * k
    pulse = [at(p) for p in PULSE]
    d.line(pulse, fill=0, width=round(width))
    for p in pulse:
        dot(p, width / 2, 0)
    return mask.resize((S, S), Image.LANCZOS)


def heart(S, style=LIGHT, scale=1.0, small=False):
    """The heart alone on a transparent canvas."""
    img = gradient(S, style[2], style[3], 0.5 - 0.31 * scale, 0.5 + 0.31 * scale)
    img.putalpha(heart_mask(S, scale, small))
    return img


def render(S, ring_scale=1.0, style=LIGHT):
    """Full-bleed square icon. `ring_scale` shrinks the heart inside the tile."""
    return Image.alpha_composite(gradient(S, style[0], style[1]), heart(S, style, ring_scale, S <= 64))


def clipped(img, box, radius):
    """Cut `img` to a rounded rect given in fractions of its size."""
    S = img.width
    mask = Image.new('L', (S * 4, S * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle([box[0] * S * 4, box[1] * S * 4, box[2] * S * 4 - 1, box[3] * S * 4 - 1],
                                           radius * S * 4, fill=255)
    img.putalpha(mask.resize((S, S), Image.LANCZOS))
    return img


def mark_image(S):
    """The circular in-app mark: the light icon cut to a disc."""
    return clipped(render(S, 0.94), (0, 0, 1, 1), 0.5)


def render_macos(S):
    """macOS does not mask icons before 26, so the tile carries Apple's own
    margin and corner radius (824 of 1024, radius 185)."""
    inner = round(S * 824 / 1024)
    tile = clipped(render(inner), (0, 0, 1, 1), 185 / 824)
    img = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    img.paste(tile, ((S - inner) // 2, (S - inner) // 2))
    return img


MACOS_SIZES = [   # (filename, pixel size) — Contents.json pairs 1x/2x slots
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

ANDROID = os.path.join(REPO, 'android/app/src/main/res/drawable')
IOS = os.path.join(REPO, 'StrandiOS/Resources/Assets.xcassets')
# Launchers show the middle 72dp of the 108dp adaptive canvas.
ADAPTIVE = 72 / 108

if __name__ == '__main__':
    # Opaque RGB: iOS icons must not carry alpha (#708).
    light, dark, tinted = (render(1024, style=s).convert('RGB') for s in (LIGHT, DARK, TINTED))
    light.save(os.path.join(OUT, 'mova_icon_1024.png'))
    mark_image(432).save(os.path.join(OUT, 'mova_icon_432.png'))

    slot = {'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}
    look = lambda v: {'appearances': [{'appearance': 'luminosity', 'value': v}]}
    images = [('icon_1024.png', light, {}), ('icon_1024_dark.png', dark, look('dark')),
              ('icon_1024_tinted.png', tinted, look('tinted'))]
    for name, img, _ in images:
        img.save(os.path.join(IOS, 'AppIcon.appiconset', name))
    with open(os.path.join(IOS, 'AppIcon.appiconset/Contents.json'), 'w') as f:
        json.dump({'images': [{**extra, 'filename': name, **slot} for name, _, extra in images],
                   'info': {'author': 'xcode', 'version': 1}}, f, indent=2)
        f.write('\n')
    # The alternate icon (Settings > App icon) is the dark look in every mode.
    dark.save(os.path.join(IOS, 'AppIcon-Navy.appiconset/icon_1024.png'))
    light.save(os.path.join(REPO, 'MOVAWatch/Assets.xcassets/AppIcon.appiconset/AppIcon1024.png'))
    for name, px in MACOS_SIZES:
        render_macos(px).save(os.path.join(REPO, 'Strand/Resources/Assets.xcassets/AppIcon.appiconset', name))

    mark_image(432).save(os.path.join(
        REPO, 'Packages/StrandDesign/Sources/StrandDesign/Resources/Media.xcassets/BrandMark.imageset/brandmark.png'))
    mark_image(432).save(os.path.join(ANDROID, 'ic_brand_mark.png'))

    heart(432, LIGHT, ADAPTIVE).save(os.path.join(ANDROID, 'ic_launcher_foreground.png'))
    heart(432, DARK, ADAPTIVE).save(os.path.join(ANDROID, 'ic_launcher_foreground_navy.png'))
    heart(432, ('', '', '#000000', '#000000'), ADAPTIVE).save(os.path.join(ANDROID, 'ic_launcher_monochrome.png'))
    gradient(432, *LIGHT[:2]).convert('RGB').save(os.path.join(ANDROID, 'ic_launcher_metal.png'))
    gradient(432, *DARK[:2]).convert('RGB').save(os.path.join(ANDROID, 'ic_launcher_metal_navy.png'))

    clipped(render(512), (0, 0, 1, 1), 0.225).save(os.path.join(REPO, 'docs/assets/logo-v3.png'))
    print('icons written')
