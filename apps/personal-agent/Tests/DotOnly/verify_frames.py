"""Measure the centered character only, excluding the clock, controls and label."""
from PIL import Image, ImageChops
from pathlib import Path
import sys

root = Path(sys.argv[1])


def crop(name):
    image = Image.open(root / name).convert("RGB")
    scale = image.width / 402  # iPhone 17
    box = tuple(round(v * scale) for v in (170, 71, 232, 131))
    region = image.crop(box)
    pixels = list(region.getdata())
    cream = sum(r > 229 and g > 210 and 165 < b < 235 and r-b > 20 for r,g,b in pixels)
    ink = sum(max(r,g,b) < 105 for r,g,b in pixels)
    print(name, "cream", cream, "ink", ink)
    assert cream > len(pixels)*0.12 and ink > 60, "missing rabbit or facial features"
    return region


def changed(a, b):
    return sum(sum(p) > 90 for p in ImageChops.difference(a, b).getdata())


if sys.argv[2:] == ["--probe"]:
    crop("probe.png")
    sys.exit(0)

frames = [crop(f"live{i}.png") for i in range(1, 6)]
motion = max(changed(frames[0], other) for other in frames[1:])
static = changed(crop("static1.png"), crop("static2.png"))
print("changed pixels: animated", motion, "static", static)
assert motion > 400 and static < 100
