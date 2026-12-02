"""Strength keeps grain by multiplying in grain-on over grain-off (IMPLEMENTATION Step 27). That ratio is only clean
if two renders of the same look differ by nothing but grain. Glare is random per render, so two grain-free renders
must agree closely; otherwise strength falls back to a plain blend (HANDOFF Decision log 2026-12-01)."""

import colour
import numpy as np

from helpers import CASES, helper_render

FILM, PAPER, FIXTURE = CASES[0]  # Kodak Portra 400 on Portra Endura
SPACE = "ProPhoto RGB"
# The parity fixture turns glare off; the app renders with the helper's default, glare on.
GLARE_ON = {"film_render.glare.active": True, "print_render.glare.active": True}


def test_grain_ratio_is_clean(helper, image):
    decode = lambda rgb: colour.RGB_COLOURSPACES[SPACE].cctf_decoding(rgb)
    first = decode(helper_render(helper, image, FILM, PAPER, FIXTURE, space=SPACE, overrides=GLARE_ON))
    second = decode(helper_render(helper, image, FILM, PAPER, FIXTURE, space=SPACE, overrides=GLARE_ON))
    without_glare = decode(helper_render(helper, image, FILM, PAPER, FIXTURE, space=SPACE))
    assert np.abs(first - without_glare).max() > 1e-3, "glare must be on, or this test proves nothing"
    lit = second > 0.01
    deviation = np.abs(first[lit] / np.maximum(second[lit], 1e-4) - 1)
    mean, p999 = deviation.mean(), np.quantile(deviation, 0.999)
    print(f"{image[0].stem} glare between two renders: mean {mean:.5f}, p99.9 {p999:.5f}")
    assert mean <= 0.002
    assert p999 <= 0.01
