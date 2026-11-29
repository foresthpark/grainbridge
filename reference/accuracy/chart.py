"""A synthetic test chart in the app's input encoding (ProPhoto RGB, gamma 1.8, 16-bit), made once with numpy.

It reaches what two photos may not: the whole neutral scale, saturated colours at the edge of ProPhoto, smooth hue
sweeps, flat patches large enough to measure grain away from any edge, and a bright edge on black for halation.
"""

import colour
import numpy as np
import tifffile

from helpers import INPUTS

CHART_VERSION = 1  # bump when the layout changes, so the cached file and upstream renders are rebuilt
WIDTH, HEIGHT = 2400, 1600
BAND = HEIGHT // 8
PROPHOTO = colour.RGB_COLOURSPACES["ProPhoto RGB"]
FLAT_LINEAR = {"grey_18": (0.18, 0.18, 0.18), "skin": (0.30, 0.22, 0.17), "sky": (0.12, 0.16, 0.26)}
FLAT_SIDE = 320
EDGE_MARGIN_PX = 40  # halation and blur reach in from a patch edge; grain is measured inside this margin


def _colorchecker_linear():
    checker = colour.CCS_COLOURCHECKERS["ColorChecker24 - After November 2014"]
    xyy = np.array(list(checker.data.values()))
    xyz = colour.xyY_to_XYZ(xyy)
    return colour.XYZ_to_RGB(xyz, PROPHOTO, illuminant=checker.illuminant, chromatic_adaptation_transform="Bradford")


def _layout():
    """Linear ProPhoto pixels and the named regions as (top, bottom, left, right)."""
    linear = np.zeros((HEIGHT, WIDTH, 3))
    regions = {}
    # Band 0: neutral ramp, 24 steps from black to white, equal in log exposure.
    steps = np.concatenate([[0.0], np.logspace(-3.5, 0, 23)])
    for index, value in enumerate(steps):
        left, right = index * WIDTH // 24, (index + 1) * WIDTH // 24
        linear[0:BAND, left:right] = value
    regions["neutral_ramp"] = (0, BAND, 0, WIDTH)
    # Band 1: ColorChecker 24.
    for index, rgb in enumerate(_colorchecker_linear()):
        left, right = index * WIDTH // 24, (index + 1) * WIDTH // 24
        linear[BAND:2 * BAND, left:right] = np.clip(rgb, 0, 1)
    regions["colorchecker"] = (BAND, 2 * BAND, 0, WIDTH)
    # Bands 2 and 3: smooth hue sweeps, full and half saturation, at the edge of ProPhoto.
    hue = np.linspace(0, 1, WIDTH, endpoint=False)
    for band, saturation in ((2, 1.0), (3, 0.5)):
        hsv = np.stack([hue, np.full(WIDTH, saturation), np.full(WIDTH, 0.6)], axis=-1)
        linear[band * BAND:(band + 1) * BAND] = colour.HSV_to_RGB(hsv)[None] ** 2.2
    regions["hue_sweeps"] = (2 * BAND, 4 * BAND, 0, WIDTH)
    # Band 4: primaries and secondaries at full ProPhoto saturation, at two levels.
    corners = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (0, 1, 1), (1, 0, 1), (1, 1, 0)]
    for index, (corner, level) in enumerate([(c, l) for l in (0.25, 0.8) for c in corners]):
        left, right = index * WIDTH // 12, (index + 1) * WIDTH // 12
        linear[4 * BAND:5 * BAND, left:right] = np.array(corner) * level
    regions["primaries"] = (4 * BAND, 5 * BAND, 0, WIDTH)
    # Bands 5 to 7: flat patches for grain, then a white square on black for halation.
    top = 5 * BAND + (3 * BAND - FLAT_SIDE) // 2
    for index, (name, rgb) in enumerate(FLAT_LINEAR.items()):
        left = 80 + index * (FLAT_SIDE + 120)
        linear[5 * BAND:, left - 60:left + FLAT_SIDE + 60] = rgb
        regions[f"flat_{name}"] = (top, top + FLAT_SIDE, left, left + FLAT_SIDE)
    edge_left = 80 + 3 * (FLAT_SIDE + 120)
    linear[top:top + FLAT_SIDE, edge_left:edge_left + FLAT_SIDE] = 1.0
    regions["bright_edge"] = (top - 80, top + FLAT_SIDE + 80, edge_left - 80, edge_left + FLAT_SIDE + 80)
    return linear, regions


def make_chart():
    """The chart's TIFF path and its regions."""
    linear, regions = _layout()
    path = INPUTS / f"chart-v{CHART_VERSION}.tif"
    if not path.exists():
        encoded = PROPHOTO.cctf_encoding(np.clip(linear, 0, 1))
        path.parent.mkdir(exist_ok=True)
        tifffile.imwrite(path, np.round(encoded * 65535).astype(np.uint16))
    return path, regions


def interior(region, margin=EDGE_MARGIN_PX):
    top, bottom, left, right = region
    return slice(top + margin, bottom - margin), slice(left + margin, right - margin)


def ramp_contrast(srgb, regions):
    """Mid-tone contrast of a render in L* per stop: the neutral ramp's steps nearest 0.045 and 0.36 linear (three
    stops). For B&W development, where a longer time must never lower it."""
    top, bottom, left, right = regions["neutral_ramp"]
    steps = np.concatenate([[0.0], np.logspace(-3.5, 0, 23)])
    width = (right - left) // 24

    def lightness(index):
        patch = srgb[top + 20:bottom - 20, left + index * width + 20:left + (index + 1) * width - 20]
        return colour.XYZ_to_Lab(colour.sRGB_to_XYZ(patch))[..., 0].mean()

    low, high = int(np.argmin(abs(steps - 0.045))), int(np.argmin(abs(steps - 0.36)))
    return (lightness(high) - lightness(low)) / np.log2(steps[high] / steps[low])

