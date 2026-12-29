"""Draws the app icon: four photo tiles stacked largest to smallest. Run: python3 tools/make_icon.py"""
from pathlib import Path
from PIL import Image, ImageDraw

S, K = 1024, 3
img = Image.new("RGB", (S * K, S * K))
d = ImageDraw.Draw(img)
top, bottom = (58, 70, 168), (28, 32, 92)
for y in range(S * K):
    t = y / (S * K)
    d.line([(0, y), (S * K, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
y = 196
for width, height, color in [(664, 208, (255, 255, 255)), (498, 160, (196, 212, 255)),
                             (332, 116, (150, 174, 250)), (186, 76, (112, 138, 232))]:
    x = 180
    d.rounded_rectangle([x * K, y * K, (x + width) * K, (y + height) * K], radius=34 * K, fill=color)
    y += height + 24
img.resize((S, S), Image.LANCZOS).save(
    Path(__file__).parent.parent / "Heft/Resources/Assets.xcassets/AppIcon.appiconset/icon.png")
