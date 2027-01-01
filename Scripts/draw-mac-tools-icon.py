from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
CANVAS = (SIZE, SIZE)
TILE = (88, 84, 936, 932)
RADIUS = 198


def rounded_mask(box, radius, blur=0):
    mask = Image.new('L', CANVAS)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius, fill=255)
    return mask.filter(ImageFilter.GaussianBlur(blur)) if blur else mask


def overlay(image, color, mask, opacity=1):
    layer = Image.new('RGBA', CANVAS, color)
    if opacity < 1:
        mask = mask.point(lambda value: round(value * opacity))
    layer.putalpha(mask)
    image.alpha_composite(layer)


def gradient(mask, top, bottom, *, center=None, light=None):
    y, x = np.ogrid[0:SIZE, 0:SIZE]
    t = np.clip((y - TILE[1]) / (TILE[3] - TILE[1]), 0, 1) + x * 0
    colors = np.array(top) + t[..., None] * (np.array(bottom) - np.array(top))
    if center and light:
        shine = np.exp(-((x - center[0]) ** 2 + (y - center[1]) ** 2) / (2 * center[2] ** 2))
        colors += shine[..., None] * np.array(light)
    layer = Image.fromarray(np.uint8(np.clip(colors, 0, 255))).convert('RGBA')
    layer.putalpha(mask)
    return layer


def make_icon():
    image = Image.new('RGBA', CANVAS)
    overlay(image, '#101827', rounded_mask((95, 112, 930, 961), RADIUS, blur=27), 0.46)
    image.alpha_composite(gradient(rounded_mask(TILE, RADIUS), (27, 72, 111), (11, 31, 58),
                                   center=(358, 157, 459), light=(13, 40, 53)))
    edge = Image.new('L', CANVAS)
    ImageDraw.Draw(edge).rounded_rectangle((91, 87, 933, 929), RADIUS - 2, outline=255, width=3)
    overlay(image, '#c3edff', edge, 0.36)

    # The glyph uses the same header and two compartments as the menu bar artwork.
    overlay(image, '#061627', rounded_mask((247, 324, 777, 747), 110, blur=19), 0.72)
    glyph = rounded_mask((248, 300, 776, 721), 106)
    image.alpha_composite(gradient(glyph, (240, 252, 255), (139, 191, 220)))
    inset = rounded_mask((283, 337, 741, 685), 76)
    image.alpha_composite(gradient(inset, (36, 91, 132), (16, 48, 87)))
    overlay(image, '#a9e3ff', rounded_mask((338, 389, 686, 433), 22), 0.92)
    overlay(image, '#effaff', rounded_mask((338, 476, 497, 621), 35), 0.97)
    overlay(image, '#9ad8f7', rounded_mask((527, 476, 686, 621), 35), 0.99)
    return image


if __name__ == '__main__':
    directory = Path(sys.argv[1])
    directory.mkdir(parents=True, exist_ok=True)
    icon = make_icon()
    icon.save(directory / 'MacTools.png', optimize=True)
    icon.save(directory / 'MacTools.icns')
