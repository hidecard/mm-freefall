#!/usr/bin/env python3
"""Generate the Mm Freefall app icon set (v0.7.0) with PIL.

Motif: a simple geometric parachute carrying a round agent head,
white / light-green on a teal-green gradient — "freefall, but
guided". Drawn at 1024 with supersampling, then resized into every
platform slot:

- assets/icon/app_icon.png          (1024, also the Linux icon)
- android mipmap-*/ic_launcher.png  (48/72/96/144/192)
- macos AppIcon.appiconset          (16..1024, rounded, alpha)
- ios AppIcon.appiconset            (20..1024, opaque, full-bleed)
- windows/runner/resources/app_icon.ico (16/24/32/48/64/128/256)
- linux/runner/app_icon.png         (256, for packaging/window use)

Run from the repo root:  python3 assets/icon/generate_icon.py
Requires Pillow (pip install pillow). No other assets are read.
"""

import math
import os

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
SS = 4  # supersample factor for smooth edges
SIZE = 1024

TEAL_TOP = (14, 124, 102)      # #0E7C66, the app seed colour
TEAL_BOTTOM = (4, 61, 46)      # deep green-teal
WHITE = (255, 255, 255, 255)
MINT = (167, 243, 208, 255)    # canopy alternate panels
ACCENT = (52, 211, 153, 255)   # agent body / details
DARK = (4, 47, 36, 255)        # eyes / visor


def gradient(size):
    img = Image.new("RGB", (size, size))
    draw = ImageDraw.Draw(img)
    for y in range(size):
        t = y / max(size - 1, 1)
        draw.line(
            [(0, y), (size, y)],
            fill=tuple(
                round(TEAL_TOP[i] + (TEAL_BOTTOM[i] - TEAL_TOP[i]) * t)
                for i in range(3)
            ),
        )
    return img.convert("RGBA")


def draw_motif(draw, s):
    """Parachute + agent, in a SIZE box scaled by s."""
    cx = SIZE / 2 * s
    # Canopy: half-disc with alternating panels.
    canopy_r = 330 * s
    canopy_cy = 430 * s
    panels = 6
    for i in range(panels):
        start = 180 + i * (180 / panels)
        end = 180 + (i + 1) * (180 / panels)
        draw.pieslice(
            [cx - canopy_r, canopy_cy - canopy_r,
             cx + canopy_r, canopy_cy + canopy_r],
            start=start, end=end,
            fill=WHITE if i % 2 == 0 else MINT,
        )
    # Scalloped canopy hem: small circles along the bottom edge.
    for i in range(panels + 1):
        x = cx - canopy_r + i * (2 * canopy_r / panels)
        r = 34 * s
        draw.ellipse([x - r, canopy_cy - r * 0.55, x + r, canopy_cy + r * 0.55],
                     fill=WHITE if i % 2 == 0 else MINT)
    # Rigging lines from canopy edge to the agent.
    harness_y = 660 * s
    for frac in (-1.0, -0.55, 0.0, 0.55, 1.0):
        x = cx + frac * canopy_r * 0.92
        y = canopy_cy - math.sqrt(max(0.0, 1 - (frac * 0.92) ** 2)) * canopy_r * 0.12
        draw.line([(x, y), (cx + frac * 46 * s, harness_y)],
                  fill=WHITE, width=max(2, round(13 * s)))
    # Agent: round head with a visor band and two eyes.
    head_r = 118 * s
    head_cy = 712 * s
    draw.ellipse([cx - head_r, head_cy - head_r, cx + head_r, head_cy + head_r],
                 fill=WHITE)
    draw.rounded_rectangle(
        [cx - head_r * 0.72, head_cy - head_r * 0.42,
         cx + head_r * 0.72, head_cy + head_r * 0.30],
        radius=head_r * 0.36, fill=DARK)
    for dx in (-0.34, 0.34):
        r = 17 * s
        ex, ey = cx + dx * head_r, head_cy - head_r * 0.06
        draw.ellipse([ex - r, ey - r, ex + r, ey + r], fill=MINT)
    # Body: a small capsule under the head.
    draw.rounded_rectangle(
        [cx - 74 * s, head_cy + head_r * 0.78,
         cx + 74 * s, head_cy + head_r * 0.78 + 118 * s],
        radius=58 * s, fill=ACCENT)
    # Motion dots either side (falling, guided).
    for dx, dy, r in ((-398, 560, 20), (-398, 660, 14), (398, 560, 20),
                      (398, 660, 14), (-398, 470, 12), (398, 470, 12)):
        x, y = cx + dx * s, dy * s
        draw.ellipse([x - r * s, y - r * s, x + r * s, y + r * s],
                     fill=(255, 255, 255, 150))


def render(rounded):
    """1024 icon. rounded=True keeps transparent corners (macOS /
    Android / Windows / Linux); False is full-bleed opaque (iOS)."""
    big = SIZE * SS
    img = gradient(big)
    draw = ImageDraw.Draw(img, "RGBA")
    draw_motif(draw, SS)
    if rounded:
        mask = Image.new("L", (big, big), 0)
        ImageDraw.Draw(mask).rounded_rectangle(
            [0, 0, big - 1, big - 1], radius=big * 0.225, fill=255)
        out = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        out.paste(img, (0, 0), mask)
        img = out
    return img.resize((SIZE, SIZE), Image.LANCZOS)


def save(img, rel_path, size, opaque=False):
    path = os.path.normpath(os.path.join(ROOT, rel_path))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    out = img.resize((size, size), Image.LANCZOS)
    if opaque:
        out = out.convert("RGB")
    out.save(path)
    print(f"{rel_path}: {size}x{size} {out.mode}")


def main():
    rounded = render(rounded=True)
    opaque = render(rounded=False)

    save(rounded, "assets/icon/app_icon.png", 1024)
    save(rounded, "linux/runner/app_icon.png", 256)

    for density, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)]:
        save(rounded, f"android/app/src/main/res/mipmap-{density}/"
                      "ic_launcher.png", size)

    for size in (16, 32, 64, 128, 256, 512, 1024):
        save(rounded, "macos/Runner/Assets.xcassets/AppIcon.appiconset/"
                      f"app_icon_{size}.png", size)

    ios = [(20, "20x20@1x"), (40, "20x20@2x"), (60, "20x20@3x"),
           (29, "29x29@1x"), (58, "29x29@2x"), (87, "29x29@3x"),
           (40, "40x40@1x"), (80, "40x40@2x"), (120, "40x40@3x"),
           (120, "60x60@2x"), (180, "60x60@3x"),
           (76, "76x76@1x"), (152, "76x76@2x"), (167, "83.5x83.5@2x"),
           (1024, "1024x1024@1x")]
    for size, name in ios:
        save(opaque, "ios/Runner/Assets.xcassets/AppIcon.appiconset/"
                     f"Icon-App-{name}.png", size, opaque=True)

    ico_path = os.path.normpath(os.path.join(
        ROOT, "windows/runner/resources/app_icon.ico"))
    rounded.save(ico_path, format="ICO",
                 sizes=[(16, 16), (24, 24), (32, 32), (48, 48),
                        (64, 64), (128, 128), (256, 256)])
    print("windows/runner/resources/app_icon.ico: 16/24/32/48/64/128/256")


if __name__ == "__main__":
    main()
