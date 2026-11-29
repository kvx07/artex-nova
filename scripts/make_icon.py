#!/usr/bin/env python3
"""Generate the app icon (1024²) and a macOS .iconset."""
from PIL import Image, ImageDraw
import os, sys

S = 1024
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

# Vertical gradient: system blue → indigo
grad = Image.new("RGB", (S, S))
gd = ImageDraw.Draw(grad)
for y in range(S):
    t = y / (S - 1)
    r = int(10 + (94 - 10) * t)
    g = int(132 + (92 - 132) * t)
    b = int(255 + (230 - 255) * t)
    gd.line([(0, y), (S, y)], fill=(r, g, b))

# Squircle mask
mask = Image.new("L", (S, S), 0)
md = ImageDraw.Draw(mask)
md.rounded_rectangle([0, 0, S - 1, S - 1], radius=232, fill=255)
img.paste(grad, (0, 0), mask)

d = ImageDraw.Draw(img)
cx = cy = S // 2

# Outer ring
d.ellipse([cx - 300, cy - 300, cx + 300, cy + 300], outline=(255, 255, 255, 235), width=44)
# Inner ring
d.ellipse([cx - 150, cy - 150, cx + 150, cy + 150], outline=(255, 255, 255, 200), width=22)
# Reticle ticks
for dx, dy in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
    x0, y0 = cx + dx * 330, cy + dy * 330
    x1, y1 = cx + dx * 396, cy + dy * 396
    d.line([x0, y0, x1, y1], fill=(255, 255, 255, 235), width=38)
# Center dot
d.ellipse([cx - 34, cy - 34, cx + 34, cy + 34], fill=(255, 255, 255, 255))

out_dir = sys.argv[1] if len(sys.argv) > 1 else "Resources"
os.makedirs(out_dir, exist_ok=True)
master = os.path.join(out_dir, "AppIcon-1024.png")
img.save(master)

iconset = os.path.join(out_dir, "AppIcon.iconset")
os.makedirs(iconset, exist_ok=True)
pairs = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]
for px, name in pairs:
    img.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))
print("wrote", master, "and", iconset)
