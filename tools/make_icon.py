"""Draws the app icon: four photo tiles stacked largest to smallest. Needs only Python 3.
Run: python3 tools/make_icon.py"""
import struct
import zlib
from pathlib import Path

SIZE, RADIUS, LEFT = 1024, 34, 180
TOP, BOTTOM = (58, 70, 168), (28, 32, 92)
TILES = [(664, 208, (255, 255, 255)), (498, 160, (196, 212, 255)),
         (332, 116, (150, 174, 250)), (186, 76, (112, 138, 232))]

rows = [bytearray(bytes(round(a + (b - a) * y / SIZE) for a, b in zip(TOP, BOTTOM)) * SIZE) for y in range(SIZE)]
top = 196
for width, height, color in TILES:
    for y in range(height):
        # Distance into the corner zone, measured at the pixel's center.
        dy = max(RADIUS - (y + 0.5), (y + 0.5) - (height - RADIUS), 0)
        for x in range(width):
            dx = max(RADIUS - (x + 0.5), (x + 0.5) - (width - RADIUS), 0)
            cover = min(1, max(0, RADIUS + 0.5 - (dx * dx + dy * dy) ** 0.5)) if dx and dy else 1
            at = (LEFT + x) * 3
            row = rows[top + y]
            for c in range(3):
                row[at + c] = round(row[at + c] * (1 - cover) + color[c] * cover)
    top += height + 24


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + bytes(r) for r in rows), 9)) + chunk(b"IEND", b""))
out = Path(__file__).resolve().parent.parent / "Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png"
out.write_bytes(png)
print(f"Wrote {out}")
