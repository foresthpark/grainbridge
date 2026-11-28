"""The helper's renders against upstream Python spektrafilm at the pinned SHA, at a shared locked EV."""

import numpy as np
import pytest
from scipy.ndimage import gaussian_filter

from helpers import CASES, SPACES, delta_e, render_both

# The two engines draw different grain patterns with the same statistics, so the blurred difference is grain
# noise that halves each time the blur doubles (Vision3 500T: 0.66 at 4 px, 0.33 at 8, 0.16 at 16; no mean shift).
GRAIN_BLUR_SIGMA_PX = 8
MAX_MEAN_SHIFT = 0.002  # per channel, encoded RGB


@pytest.mark.parametrize("space", SPACES)
@pytest.mark.parametrize("film,paper,fixture", CASES)
def test_pixels_match_without_grain(helper, image, film, paper, fixture, space, refresh, record):
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, space, grain=False, refresh=refresh)
    de = delta_e(python_rgb, helper_rgb, space)
    print(f"{image[0].stem} {film} {space}: mean {de.mean():.4f} max {de.max():.3f}")
    record(mean_de=de.mean(), max_de=de.max())
    assert de.mean() <= 0.05
    assert (de > 0.5).mean() <= 1e-4


@pytest.mark.parametrize("film,paper,fixture", CASES)
def test_grain_matches(helper, image, film, paper, fixture, refresh, record):
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, "sRGB", grain=True, refresh=refresh)
    blur = lambda rgb: gaussian_filter(rgb, sigma=(GRAIN_BLUR_SIGMA_PX, GRAIN_BLUR_SIGMA_PX, 0))
    blurred_de = delta_e(blur(python_rgb), blur(helper_rgb), "sRGB").mean()
    rms = lambda rgb: np.sqrt(((rgb - blur(rgb)) ** 2).mean(axis=(0, 1)))
    ratio = rms(helper_rgb) / rms(python_rgb)
    print(f"{image[0].stem} {film} grain: blurred mean ΔE {blurred_de:.3f}, RMS ratio {np.round(ratio, 3)}")
    record(blurred_de=blurred_de, rms_ratio=ratio, mean_shift255=(helper_rgb - python_rgb).mean(axis=(0, 1)) * 255)
    assert blurred_de <= 0.5
    assert np.all(np.abs((helper_rgb - python_rgb).mean(axis=(0, 1))) <= MAX_MEAN_SHIFT)
    assert np.all(np.abs(ratio - 1) <= 0.15)
