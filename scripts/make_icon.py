"""Draws the app icon: a joystick with zoom and direction marks.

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
    c = SIZE // 2
    pen.ellipse([c - 300, c - 300, c + 300, c + 300], fill=(12, 14, 18, 255), outline=(96, 104, 118, 255), width=10)
    for dx, dy in ((0, -1), (1, 0), (0, 1), (-1, 0)):
        tip = (c + dx * 262, c + dy * 262)
        base = (c + dx * 212, c + dy * 212)
        pen.polygon([tip, (base[0] + dy * 48, base[1] + dx * 48), (base[0] - dy * 48, base[1] - dx * 48)],
                    fill=(114, 224, 242, 255))
    pen.ellipse([c - 168, c - 156, c + 168, c + 180], fill=(0, 0, 0, 120))
    pen.ellipse([c - 160, c - 160, c + 160, c + 160], fill=(196, 202, 212, 255))
    pen.ellipse([c - 124, c - 130, c + 124, c + 118], fill=(228, 232, 238, 255))
    pen.ellipse([c - 28, c - 34, c + 28, c + 22], fill=(41, 158, 84, 255))
    return image


if __name__ == "__main__":
    folder = pathlib.Path(__file__).resolve().parent.parent / "AppIcon.iconset"
    folder.mkdir(exist_ok=True)
    icon = draw()
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            icon.resize((size * scale, size * scale), Image.LANCZOS).save(folder / name)
