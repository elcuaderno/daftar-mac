"""Daftar.icns from art/icon.png, and the menu bar's image from art/mark.svg.

The art is full bleed. macOS draws an app icon as an 824-pixel rounded square
in a 1024 canvas with transparent space around it, so the art is masked to
that shape and centred. The mark is one colour, which the menu bar tints.
Run with `just icon`; needs Pillow, rsvg-convert and `iconutil`.
"""

import io
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw

source, target, mark, menu_bar = map(Path, sys.argv[1:5])
size, body = 1024, 824
logo = Image.open(source).convert("RGBA").resize((body, body), Image.LANCZOS)
mask = Image.new("L", (body * 4, body * 4), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, body * 4 - 1, body * 4 - 1), radius=round(body * 4 * 0.225), fill=255)
logo.putalpha(mask.resize((body, body), Image.LANCZOS))
canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
canvas.paste(logo, ((size - body) // 2, (size - body) // 2), logo)

with tempfile.TemporaryDirectory() as work:
    iconset = Path(work) / "Daftar.iconset"
    iconset.mkdir()
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
            canvas.resize((points * scale,) * 2, Image.LANCZOS).save(iconset / name)
    subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(target)], check=True)
    canvas.save(target.with_suffix(".png"))

# The mark without the room a launcher needs around it, in an 18-point square.
drawn = subprocess.run(["rsvg-convert", "-w", "1728", str(mark)], check=True, capture_output=True).stdout
drawn = Image.open(io.BytesIO(drawn)).convert("RGBA")
drawn = drawn.crop(drawn.getchannel("A").getbbox())
square = Image.new("RGBA", (max(drawn.size),) * 2, (0, 0, 0, 0))
square.paste(drawn, ((square.width - drawn.width) // 2, (square.height - drawn.height) // 2))
for name, pixels in (("MenuBar.png", 18), ("MenuBar@2x.png", 36)):
    square.resize((pixels, pixels), Image.LANCZOS).save(menu_bar / name)
