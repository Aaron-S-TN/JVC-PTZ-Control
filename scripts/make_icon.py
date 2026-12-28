"""Draws the app icon: a joystick with direction marks, above a switcher's four keys with one live.

    python3 scripts/make_icon.py        # rewrites AppIcon.iconset (needs Pillow)
"""
import pathlib
from PIL import Image, ImageDraw

SIZE = 1024
TILE = 824  # the tile's size on Apple's icon grid
OFFSET = (SIZE - TILE) // 2


def draw():
    image = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    tile = Image.new("RGBA", (TILE, TILE))
    shade = ImageDraw.Draw(tile)
    top, bottom = (58, 64, 74), (24, 27, 33)
    for y in range(TILE):
        part = y / (TILE - 1)
        shade.line([(0, y), (TILE, y)], fill=tuple(round(a + (b - a) * part) for a, b in zip(top, bottom)) + (255,))
    mask = Image.new("L", (TILE, TILE), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, TILE - 1, TILE - 1], radius=185, fill=255)
    image.paste(tile, (OFFSET, OFFSET), mask)

    pen = ImageDraw.Draw(image)
    x, y = SIZE // 2, 418
    pen.ellipse([x - 250, y - 250, x + 250, y + 250], fill=(12, 14, 18, 255), outline=(96, 104, 118, 255), width=10)
    for dx, dy in ((0, -1), (1, 0), (0, 1), (-1, 0)):
        tip = (x + dx * 218, y + dy * 218)
        base = (x + dx * 174, y + dy * 174)
        pen.polygon([tip, (base[0] + dy * 42, base[1] + dx * 42), (base[0] - dy * 42, base[1] - dx * 42)],
                    fill=(114, 224, 242, 255))
    pen.ellipse([x - 138, y - 128, x + 138, y + 148], fill=(0, 0, 0, 120))
    pen.ellipse([x - 130, y - 130, x + 130, y + 130], fill=(196, 202, 212, 255))
    pen.ellipse([x - 100, y - 106, x + 100, y + 94], fill=(228, 232, 238, 255))

    width, gap = 132, 28
    left = SIZE // 2 - 2 * width - 3 * gap // 2
    for key in range(4):
        start = left + key * (width + gap)
        live = key == 1
        pen.rounded_rectangle([start, 722, start + width, 722 + width], radius=30,
                              fill=(222, 52, 48, 255) if live else (86, 94, 107, 255),
                              outline=(255, 128, 120, 255) if live else (120, 129, 144, 255), width=8)
    return image


if __name__ == "__main__":
    folder = pathlib.Path(__file__).resolve().parent.parent / "AppIcon.iconset"
    folder.mkdir(exist_ok=True)
    icon = draw()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            icon.resize((size * scale, size * scale), Image.LANCZOS).save(folder / name)
