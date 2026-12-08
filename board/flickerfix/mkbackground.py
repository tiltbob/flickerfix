#!/usr/bin/env python3
"""Make the full-screen picture the test shows on the framebuffer console.

    mkbackground.py <output.bgrx> [photo.jpg]

The output is raw 32-bit BGRX, 2880x1800, the layout of the panel's
framebuffer: it is copied straight to /dev/fb0.

With a photo (and the Pillow module) the photo is scaled and cropped to fill
the screen. Without one, a test picture is generated: hue gradients, solid
colour bars, grey ramps and flat mid greys, which is where a flickering link
is easiest to see. That needs nothing but Python.
"""
import colorsys
import sys

W, H = 2880, 1800


def photo(path):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    scale = max(W / im.width, H / im.height)
    im = im.resize((round(im.width * scale), round(im.height * scale)), Image.LANCZOS)
    left, top = (im.width - W) // 2, (im.height - H) // 2
    im = im.crop((left, top, left + W, top + H))
    return im.tobytes("raw", "BGRX")


def px(r, g, b):
    return bytes((round(b * 255), round(g * 255), round(r * 255), 0))


def pattern():
    rows = []

    # 1. Hue across, brightness falling down the band: every colour at every
    #    level.
    band = 700
    hues = [x / W for x in range(W)]
    for y in range(band):
        v = 1.0 - 0.85 * y / band
        rows.append(b"".join(px(*colorsys.hsv_to_rgb(h, 1.0, v)) for h in hues))

    # 2. Solid bars: white, yellow, cyan, green, magenta, red, blue, black.
    bars = [(1, 1, 1), (1, 1, 0), (0, 1, 1), (0, 1, 0),
            (1, 0, 1), (1, 0, 0), (0, 0, 1), (0, 0, 0)]
    row = b"".join(px(*bars[x * len(bars) // W]) for x in range(W))
    rows += [row] * 300

    # 3. Grey ramp, then the same in red, green and blue.
    for chan in ((1, 1, 1), (1, 0, 0), (0, 1, 0), (0, 0, 1)):
        row = b"".join(px(*(c * x / (W - 1) for c in chan)) for x in range(W))
        rows += [row] * 100

    # 4. Flat fields: 25 %, 50 % and 75 % grey and three pastel tones.
    flats = [(.25, .25, .25), (.5, .5, .5), (.75, .75, .75),
             (.9, .6, .5), (.5, .8, .6), (.5, .6, .9)]
    row = b"".join(px(*flats[x * len(flats) // W]) for x in range(W))
    rows += [row] * (H - len(rows))

    return b"".join(rows[:H])


def main():
    out = sys.argv[1]
    data = None
    if len(sys.argv) > 2:
        try:
            data = photo(sys.argv[2])
            print("background: photo", sys.argv[2])
        except Exception as err:  # no Pillow, unreadable file
            print("background: cannot use the photo (%s); generating a test picture" % err)
    if data is None:
        data = pattern()
        print("background: generated test picture")
    assert len(data) == W * H * 4, len(data)
    with open(out, "wb") as f:
        f.write(data)


if __name__ == "__main__":
    main()
