#!/usr/bin/env python3
"""MOVA app icon — v4.0 "blue ring on ink".

A near-black ink tile + a THICK flat-blue open ring (round caps, ~324° sweep,
gap at upper-left ~10–11 o'clock) + a solid white core dot. Reproduces the
approved v4 mark (measured off the design capture: tile #14171D, ring #367DE1,
core #FFFFFF).

Usage: make_icon.py -> renders 1024 + 432 masters AND writes every shipped
icon slot (iOS, macOS, watchOS iconsets + Android adaptive drawables).
"""
import os, math, sys
import numpy as np
from PIL import Image, ImageDraw

OUT = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(OUT)

def hx(h):
    h = h.lstrip('#'); return tuple(int(h[i:i+2], 16) for i in (0, 2, 4))

INK_TOP  = hx('#171B24')   # ink canvas, slightly lifted at top
INK_BOT  = hx('#10131A')   # deeper ink at the bottom
GLOW     = hx('#1D2635')   # subtle cool glow
BLUE     = hx('#367DE1')   # flat brand blue ring (v4)
WHITE    = hx('#FFFFFF')   # solid core

# Compatibility names for make_brand_pack.py, which imports the old palette:
# it renders marketing assets from THE shipping mark, so it follows the new
# design automatically (ink tile, blue ring).
NAVY_TOP, NAVY_BOT = INK_TOP, INK_BOT
GOLD_LIGHT = GOLD = GOLD_DEEP = BLUE

def lerp(a, b, t): return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))
def grade(t):
    """The v4 ring is a flat blue — kept for make_brand_pack's graded dabs."""
    return BLUE

def draw_mark(md, W, ring_scale=1.0, ring_col=BLUE, core_col=WHITE):
    """The v4 mark on a transparent layer: open ring + core dot.

    Geometry measured from the design capture (disc radius = W/2):
      ring centreline 0.48·R, stroke 0.256·R, core 0.18·R.
    """
    cx = cy = W / 2.0
    R = W / 2.0 * ring_scale
    center_r = 0.48 * R
    ring_w   = 0.256 * R
    core_r   = 0.18 * R
    seg_r    = ring_w / 2.0

    # Open ring: the ~36° gap sits at upper-left (~10–11 o'clock). PIL angles
    # run clockwise (y down), so the gap spans 216°→252°; the arc sweeps from
    # 252° clockwise the long way round back to 216°, drawn as round dabs —
    # that also yields the round caps for free.
    start_deg, span = 252.0, 324.0
    n = 1700
    for i in range(n + 1):
        t = i / n
        a = math.radians(start_deg + span * t)
        x, y = cx + center_r * math.cos(a), cy + center_r * math.sin(a)
        md.ellipse([x - seg_r, y - seg_r, x + seg_r, y + seg_r], fill=ring_col + (255,))

    # Core dot: solid white (opaque — paste/overdraw replaces pixels).
    md.ellipse([cx - core_r, cy - core_r, cx + core_r, cy + core_r], fill=core_col + (255,))


def render_tile(W):
    """Plain ink tile (vertical gradient + soft upper glow), no mark — also the
    adaptive-icon BACKGROUND layer (the foreground drawable adds the mark; a
    marked tile would double-draw). A smooth gradient needs no supersampling,
    so W is the final pixel size."""
    grad = np.empty((W, W, 3), float)
    ys = np.linspace(0, 1, W)[:, None]
    for c in range(3):
        grad[:, :, c] = INK_TOP[c] + (INK_BOT[c] - INK_TOP[c]) * ys
    yy, xx = np.mgrid[0:W, 0:W]
    d = np.sqrt((xx - W * 0.5) ** 2 + (yy - W * 0.40) ** 2)
    glow = np.clip(1 - d / (W * 0.72), 0, 1) ** 2.0
    for c in range(3):
        grad[:, :, c] = np.clip(grad[:, :, c] + glow * GLOW[c] * 0.6, 0, 255)
    return Image.fromarray(grad.astype(np.uint8), 'RGB').convert('RGBA')


def render(S, ring_scale=1.0):
    SS = 4                      # supersample for clean anti-aliasing
    W = S * SS
    img = render_tile(W)        # tile is already supersampled; mark overlays it
    mark = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    draw_mark(ImageDraw.Draw(mark), W, ring_scale)
    img = Image.alpha_composite(img, mark)
    return img.resize((S, S), Image.LANCZOS)


def render_foreground(S, ring_scale=1.0):
    """Transparent canvas + the mark — the Android adaptive-icon foreground
    and (in black) the monochrome layer."""
    SS = 4
    W = S * SS
    mark = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    draw_mark(ImageDraw.Draw(mark), W, ring_scale)
    return mark.resize((S, S), Image.LANCZOS)


def render_monochrome(S, ring_scale=1.0):
    SS = 4
    W = S * SS
    mark = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    draw_mark(ImageDraw.Draw(mark), W, ring_scale, ring_col=(0, 0, 0), core_col=(0, 0, 0))
    return mark.resize((S, S), Image.LANCZOS)


MACOS_SIZES = [   # (filename, pixel size) — Contents.json pairs 1x/2x slots
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

ANDROID_RES = os.path.join(REPO, "android/app/src/main/res")

if __name__ == '__main__':
    icon = render(1024, ring_scale=1.00).convert('RGB')   # opaque — iOS icons must not carry alpha (#708)
    icon.save(os.path.join(OUT, 'mova_icon_1024.png'))
    render(432, ring_scale=0.80).save(os.path.join(OUT, 'mova_icon_432.png'))

    # --- Apple iconsets: same new icon in every slot, light & dark alike ---
    icon.save(os.path.join(REPO, 'StrandiOS/Resources/Assets.xcassets/AppIcon.appiconset/icon_1024.png'))
    icon.save(os.path.join(REPO, 'StrandiOS/Resources/Assets.xcassets/AppIcon-Navy.appiconset/icon_1024.png'))
    icon.save(os.path.join(REPO, 'MOVAWatch/Assets.xcassets/AppIcon.appiconset/AppIcon1024.png'))
    mac_dir = os.path.join(REPO, 'Strand/Resources/Assets.xcassets/AppIcon.appiconset')
    for name, px in MACOS_SIZES:
        icon.resize((px, px), Image.LANCZOS).save(os.path.join(mac_dir, name))

    # --- Android adaptive layers (all aliases share the foreground mark) ---
    # 0.85 keeps the mark inside the 66dp adaptive safe zone on every launcher mask.
    render_foreground(432, ring_scale=0.85).save(os.path.join(ANDROID_RES, 'drawable/ic_launcher_foreground.png'))
    render_monochrome(432, ring_scale=0.85).save(os.path.join(ANDROID_RES, 'drawable/ic_launcher_monochrome.png'))
    render_tile(432).convert('RGB').save(os.path.join(ANDROID_RES, 'drawable/ic_launcher_metal.png'))
    render_tile(432).convert('RGB').save(os.path.join(ANDROID_RES, 'drawable/ic_launcher_metal_navy.png'))
    print('wrote icon_1024 to StrandiOS/AppIcon + AppIcon-Navy + MOVAWatch + Strand(macOS x10),')
    print('and drawable layers: ic_launcher_foreground / monochrome / metal / metal_navy')
