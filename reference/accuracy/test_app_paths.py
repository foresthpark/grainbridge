"""The app's own render paths against the helper's full render: preview sizes, preview, thumbnails, loupe, saved file.

Helper against helper, so no upstream renders. Uses a 4000 px input, larger than the app's 2400 px settled preview,
and the synthetic chart for the loupe. Glare is off (the parity fixtures' setting) so frames compare by pixels.
"""

import json

import numpy as np
import pytest
import tifffile
from scipy.ndimage import gaussian_filter
from skimage.transform import resize

from chart import interior, make_chart
from helpers import delta_e, fixture_params, load_input, make_input

# The app's sizes: BridgeModel.settledLongEdge, dragLongEdge, thumbnailLongSide, Loupe.side.
SETTLED_LONG_EDGE = 2400
DRAG_LONG_EDGE = 1000
THUMBNAIL_LONG_SIDE = 120
LOUPE_SIDE = 640
LARGE_INPUT_LONG_EDGE = 4000
LOUPE_BORDER_PX = 40  # halation reaches past the crop's edge; the loupe sees fewer neighbours there
FILM, PAPER = "kodak_portra_400", "kodak_portra_endura"
# A smaller frame renders a downscaled input, so fine detail and the film curve's averaging differ from a downscaled
# full render. Compared after a 2 px blur (structure, not pixel detail) and by mean shift. Limits are about twice the
# first measured run (docs/measurements/2026-11-27-accuracy-step4.md): blurred mean ΔE00, mean shift per channel /255.
STRUCTURE_BLUR_PX = 2
SMALL_FRAME_LIMITS = {SETTLED_LONG_EDGE: (0.2, 0.3), DRAG_LONG_EDGE: (0.5, 1.4), THUMBNAIL_LONG_SIDE: (0.8, 2.1)}
LOUPE_INTERIOR_MAX_MEAN_DE = 0.05
MAX_GRAIN_RMS_DEVIATION = 0.15


@pytest.fixture(scope="session")
def large_image():
    return make_input("Canon-eos-r-raw-00004.cr3", long_edge=LARGE_INPUT_LONG_EDGE)


@pytest.fixture(scope="session")
def chart():
    path, regions = make_chart()
    return load_input(path), regions


def params(helper, locked_ev, grain=False, format_mm=36.0, space="sRGB"):
    """The app's Apply params for Portra 400 (Look.overrides), from the Swift fixture."""
    app = fixture_params(helper, "negative")
    app["camera"].update({"exposure_compensation_ev": locked_ev, "film_format_mm": format_mm})
    app["io"]["output_color_space"] = space
    app["film_render"]["grain"]["active"] = grain
    return app


def frame(helper, command):
    """Renders and returns (reply, the 8-bit sRGB display frame as 0..1 RGB)."""
    path = helper.dir / f"frame-{command['command']}.rgba"
    _, reply = helper({**command, "preview_path": str(path)})
    rgba = np.fromfile(path, np.uint8).reshape(reply["height"], reply["width"], 4)
    return reply, rgba[..., :3].astype(np.float64) / 255


def render(helper, input_path, app_params, **options):
    return frame(helper, {"command": "render", "input": str(input_path), "film": FILM, "paper": PAPER,
                          "params": app_params, "limit_preview": False, **options})


def downsampled(rgb, shape):
    """A frame scaled down like a display would show it, then quantised to 8 bits like the app's frames."""
    return np.round(resize(rgb, shape[:2], anti_aliasing=True) * 255) / 255


def check_small_frame(small, full, size, label, record):
    reference = downsampled(full, small.shape)
    blur = lambda rgb: gaussian_filter(rgb, sigma=(STRUCTURE_BLUR_PX, STRUCTURE_BLUR_PX, 0))
    pixel_de = delta_e(reference, small, "sRGB")
    structure_de = delta_e(blur(reference), blur(small), "sRGB")
    shift = (small - reference).mean(axis=(0, 1)) * 255
    print(f"{label}: per pixel mean ΔE {pixel_de.mean():.3f} p99 {np.percentile(pixel_de, 99):.2f}; "
          f"blurred mean {structure_de.mean():.3f} p99 {np.percentile(structure_de, 99):.2f}; "
          f"mean shift {np.round(shift, 2)}/255")
    record(pixel_de=pixel_de.mean(), structure_de=structure_de.mean(), mean_shift255=shift)
    max_structure_de, max_shift = SMALL_FRAME_LIMITS[size]
    assert structure_de.mean() <= max_structure_de
    assert np.all(np.abs(shift) <= max_shift)


def preview_long_edge(helper, path, locked_ev):
    """What BridgeModel.open reads from the capped `original` frame."""
    reply, _ = frame(helper, {"command": "original", "input": str(path), "params": params(helper, locked_ev),
                              "limit_preview": True})
    return max(reply["width"], reply["height"])


def test_frame_sizes(helper, large_image):
    path, _, locked_ev = large_image
    edge = preview_long_edge(helper, path, locked_ev)
    assert edge == LARGE_INPUT_LONG_EDGE
    for target in (SETTLED_LONG_EDGE, DRAG_LONG_EDGE):
        reply, _ = render(helper, path, params(helper, locked_ev), limit_preview=True, interactive_scale=target / edge)
        assert max(reply["width"], reply["height"]) == target
    reply, _ = frame(helper, {"command": "thumbnail", "input": str(path), "film": FILM, "paper": PAPER,
                              "params": params(helper, locked_ev), "long_side": THUMBNAIL_LONG_SIDE})
    assert max(reply["width"], reply["height"]) == THUMBNAIL_LONG_SIDE


@pytest.mark.parametrize("target", [SETTLED_LONG_EDGE, DRAG_LONG_EDGE])
def test_preview_matches_full_render(helper, large_image, target, record):
    path, _, locked_ev = large_image
    edge = preview_long_edge(helper, path, locked_ev)
    _, preview = render(helper, path, params(helper, locked_ev), limit_preview=True, interactive_scale=target / edge)
    _, full = render(helper, path, params(helper, locked_ev))
    check_small_frame(preview, full, target, f"preview {target} px vs full {edge} px", record)


def test_thumbnail_matches_full_render(helper, large_image, record):
    path, _, locked_ev = large_image
    _, thumbnail = frame(helper, {"command": "thumbnail", "input": str(path), "film": FILM, "paper": PAPER,
                                  "params": params(helper, locked_ev), "long_side": THUMBNAIL_LONG_SIDE})
    _, full = render(helper, path, params(helper, locked_ev))
    check_small_frame(thumbnail, full, THUMBNAIL_LONG_SIDE, "thumbnail vs full", record)


def loupe(helper, scratch, pixels, top, left, app_params, long_edge):
    """The app's loupe: a LOUPE_SIDE crop of the export as a 16-bit TIFF, film format scaled by its share."""
    crop_path = scratch / f"loupe-{top}-{left}.tif"
    tifffile.imwrite(crop_path, np.round(pixels[top:top + LOUPE_SIDE, left:left + LOUPE_SIDE] * 65535).astype(np.uint16))
    scaled = json.loads(json.dumps(app_params))
    scaled["camera"]["film_format_mm"] *= LOUPE_SIDE / long_edge
    return render(helper, crop_path, scaled)[1]


LOUPE_CASES = [  # (input, crop top, crop left): a photo detail, the chart's bright edge, the chart's flat grey
    ("photo", 1200, 1800),
    ("bright_edge", 960, 1240),
    ("flat_grey", 960, 0),
]


@pytest.mark.parametrize("format_mm", [36.0, 70.0])
@pytest.mark.parametrize("case,top,left", LOUPE_CASES)
def test_loupe_matches_full_frame(helper, large_image, chart, case, top, left, format_mm, record):
    (path, pixels, locked_ev) = large_image if case == "photo" else chart[0]
    long_edge = max(pixels.shape[:2])
    app = params(helper, locked_ev, format_mm=format_mm)
    crop = loupe(helper, helper.dir, pixels, top, left, app, long_edge)
    _, full = render(helper, path, app)
    region = full[top:top + LOUPE_SIDE, left:left + LOUPE_SIDE]
    de = delta_e(region, crop, "sRGB").reshape(crop.shape[:2])
    inside = interior((0, LOUPE_SIDE, 0, LOUPE_SIDE), LOUPE_BORDER_PX)
    border = np.ones(de.shape, bool)
    border[inside] = False
    print(f"loupe {case} {format_mm:.0f} mm: interior mean ΔE {de[inside].mean():.4f} max {de[inside].max():.3f}, "
          f"border mean {de[border].mean():.4f} max {de[border].max():.3f}")
    record(interior_de=de[inside].mean(), border_de=de[border].mean())
    assert de[inside].mean() <= LOUPE_INTERIOR_MAX_MEAN_DE


@pytest.mark.parametrize("format_mm", [36.0, 70.0])
def test_loupe_grain_matches_full_frame(helper, chart, format_mm, record):
    """Grain alone (on minus off) inside the flat grey patch: the loupe keeps the full frame's grain size."""
    (path, pixels, locked_ev), regions = chart
    top, left = 960, 0
    long_edge = max(pixels.shape[:2])
    rows, cols = interior(regions["flat_grey_18"])
    in_crop = (slice(rows.start - top, rows.stop - top), slice(cols.start - left, cols.stop - left))
    rms = {}
    for name in ("loupe", "full"):
        grain = {}
        for active in (False, True):
            app = params(helper, locked_ev, grain=active, format_mm=format_mm)
            if name == "loupe":
                grain[active] = loupe(helper, helper.dir, pixels, top, left, app, long_edge)[in_crop]
            else:
                grain[active] = render(helper, path, app)[1][rows, cols]
        rms[name] = np.sqrt(((grain[True] - grain[False]) ** 2).mean(axis=(0, 1)))
    ratio = rms["loupe"] / rms["full"]
    print(f"loupe grain {format_mm:.0f} mm: RMS ratio {np.round(ratio, 3)}")
    record(rms_ratio=ratio)
    assert np.all(np.abs(ratio - 1) <= MAX_GRAIN_RMS_DEVIATION)


def test_saved_tiff_is_tagged_prophoto_16_bit(helper, large_image):
    """Apply's file (Apply.swift: 16-bit ProPhoto): Capture One reads its colour space from the embedded profile."""
    path, _, locked_ev = large_image
    render_id, _ = helper({"command": "render", "input": str(path), "film": FILM, "paper": PAPER,
                           "params": params(helper, locked_ev, space="ProPhoto RGB"), "limit_preview": False,
                           "preview_path": str(helper.dir / "apply.rgba")})
    saved = helper.dir / "apply.tif"
    helper({"command": "save", "render_id": render_id, "output": str(saved),
            "save_options": {"bit_depth": 16, "color_space": "ProPhoto RGB", "copy_metadata": False, "jpeg_quality": 95}})
    with tifffile.TiffFile(saved) as tiff:
        page = tiff.pages[0]
        icc = page.tags.get("InterColorProfile")
        print(f"saved: {page.shape} {page.dtype}, compression {page.compression.name}, "
              f"ICC {len(icc.value) if icc else 0} bytes")
        assert page.dtype == np.uint16
        assert page.shape[:2] == tifffile.imread(path).shape[:2]
        assert icc is not None, "no embedded ICC profile"
        description = bytes(icc.value)
        assert b"ProPhoto" in description or b"ROMM" in description, "the embedded profile is not ProPhoto"
