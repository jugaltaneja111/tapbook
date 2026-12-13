#!/usr/bin/env python3
"""Render Tapbook's 1024px app icon. Opaque, no placeholder art."""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SIZE = 1024
OUT = Path(__file__).resolve().parents[1] / "Tapbook" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"


def lerp(a, b, t):
    return int(a + (b - a) * t)


def gradient() -> Image.Image:
    image = Image.new("RGB", (SIZE, SIZE))
    pixels = image.load()
    for y in range(SIZE):
        for x in range(SIZE):
            dx = (x - SIZE * 0.5) / SIZE
            dy = (y - SIZE * 0.42) / SIZE
            glow = max(0.0, 1.0 - (dx * dx + dy * dy) * 3.4)
            edge = (x + y) / (SIZE * 2)
            r = lerp(8, 28, edge) + int(70 * glow)
            g = lerp(8, 16, edge) + int(28 * glow)
            b = lerp(10, 14, edge) + int(18 * glow)
            pixels[x, y] = (min(r, 255), min(g, 255), min(b, 255))
    return image


def main() -> None:
    image = gradient()
    overlay = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)

    cream = (244, 239, 230, 255)
    coral = (255, 90, 54, 255)
    ring = (244, 239, 230, 90)

    draw.ellipse((176, 150, 848, 822), outline=ring, width=10)
    draw.ellipse((214, 188, 810, 784), outline=(255, 255, 255, 28), width=2)

    font = ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSerif-Bold.ttf", 520)
    letter = "T"
    box = draw.textbbox((0, 0), letter, font=font)
    width = box[2] - box[0]
    height = box[3] - box[1]
    x = (SIZE - width) / 2 - box[0]
    y = 250 - box[1]
    draw.text((x, y), letter, font=font, fill=cream)

    # Ledger line under the monogram.
    draw.rounded_rectangle((300, 690, 724, 708), radius=9, fill=(244, 239, 230, 230))

    # The tap: a coral coin sitting on the ring.
    draw.ellipse((688, 612, 860, 784), fill=coral)
    draw.ellipse((712, 636, 836, 760), outline=(255, 255, 255, 180), width=8)
    dot_font = ImageFont.truetype("/usr/share/fonts/truetype/noto/NotoSerif-Bold.ttf", 92)
    mark = "₹"
    mark_box = draw.textbbox((0, 0), mark, font=dot_font)
    mx = 774 - (mark_box[2] - mark_box[0]) / 2 - mark_box[0]
    my = 698 - (mark_box[3] - mark_box[1]) / 2 - mark_box[1]
    draw.text((mx, my), mark, font=dot_font, fill=(20, 12, 10, 255))

    glow = overlay.filter(ImageFilter.GaussianBlur(18))
    image = image.convert("RGBA")
    image = Image.alpha_composite(image, glow)
    image = Image.alpha_composite(image, overlay)
    image = image.convert("RGB")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    image.save(OUT, "PNG", optimize=True)
    print(f"Wrote {OUT}")


if __name__ == "__main__":
    main()
