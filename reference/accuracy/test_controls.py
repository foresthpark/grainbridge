"""Film character controls (IMPLEMENTATION Step 26): each one must match upstream at a non-default value, and must
change the helper's render (the helper silently ignores fields it does not know). A control that fails is left out
of the app (HANDOFF Decision log 2026-12-01)."""

import numpy as np
import pytest
from scipy.ndimage import gaussian_filter

from helpers import CASES, delta_e, helper_render, render_both

FILM, PAPER, FIXTURE = CASES[0]  # Kodak Portra 400 on Portra Endura
PORTRA_RMS = [4.5, 4.5, 4.5]  # the catalog's rms_granularity for Portra 400 at helper 8cff4c2

CONTROLS = {  # control: overrides sent to both engines (upstream's paths equal the helper's)
    "halation": {"film_render.halation.halation_amount": 2.0},
    "glow": {"film_render.halation.scatter_amount": 2.0},
    "colour_separation_off": {"film_render.dir_couplers.amount": 0.0},
    "colour_separation_double": {"film_render.dir_couplers.amount": 2.0},
    "diffusion": {"camera.diffusion_filter.active": True, "camera.diffusion_filter.strength": 1.0},
    # Upstream has no B&W stock at the pin; the filter is spectral, so a colour film tests it.
    "filter": {"camera.color_filter": "hoya_ya3"},
    "print_colour": {"enlarger.y_filter_shift": 10.0, "enlarger.m_filter_shift": -10.0},
}


@pytest.mark.parametrize("control", CONTROLS)
def test_control_matches_upstream(helper, image, control, refresh):
    python_rgb, helper_rgb = render_both(helper, image, FILM, PAPER, FIXTURE, "sRGB", grain=False, refresh=refresh,
                                         overrides=CONTROLS[control])
    de = delta_e(python_rgb, helper_rgb, "sRGB")
    print(f"{image[0].stem} {control}: mean {de.mean():.4f} max {de.max():.3f}")
    assert de.mean() <= 0.05
    assert (de > 0.5).mean() <= 1e-4


@pytest.mark.parametrize("control", CONTROLS)
def test_control_has_an_effect(helper, image, control):
    plain = helper_render(helper, image, FILM, PAPER, FIXTURE)
    changed = helper_render(helper, image, FILM, PAPER, FIXTURE, overrides=CONTROLS[control])
    de = delta_e(plain, changed, "sRGB")
    # Halation changes only the edges of bright areas, so the image-wide mean barely moves (0.03 at 2× on Canon);
    # the brightest 0.1% of differences shows whether the field reached the engine. Two renders of one look give
    # 0 here (test_identical_renders_show_no_effect), so anything clearly above it is the control.
    p999 = np.quantile(de, 0.999)
    print(f"{image[0].stem} {control} effect: mean {de.mean():.3f}, p99.9 {p999:.3f}, max {de.max():.2f}")
    assert p999 > 0.25


def test_identical_renders_show_no_effect(helper, image):
    """The effect check means something only if two renders of one look stay under its threshold (glare varies)."""
    de = delta_e(helper_render(helper, image, FILM, PAPER, FIXTURE), helper_render(helper, image, FILM, PAPER, FIXTURE), "sRGB")
    print(f"{image[0].stem} identical renders: p99.9 {np.quantile(de, 0.999):.3f}")
    assert np.quantile(de, 0.999) < 0.5


def test_grain_amount_matches_upstream(helper, image, refresh):
    doubled = {"film_render.grain.rms_granularity": [v * 2 for v in PORTRA_RMS]}
    python_rgb, helper_rgb = render_both(helper, image, FILM, PAPER, FIXTURE, "sRGB", grain=True, refresh=refresh,
                                         overrides=doubled)
    blur = lambda rgb: gaussian_filter(rgb, sigma=(8, 8, 0))
    blurred_de = delta_e(blur(python_rgb), blur(helper_rgb), "sRGB").mean()
    rms = lambda rgb: np.sqrt(((rgb - blur(rgb)) ** 2).mean(axis=(0, 1)))
    ratio = rms(helper_rgb) / rms(python_rgb)
    print(f"{image[0].stem} grain ×2: blurred mean ΔE {blurred_de:.3f}, RMS ratio {np.round(ratio, 3)}")
    assert blurred_de <= 0.5
    assert np.all(np.abs(ratio - 1) <= 0.15)
