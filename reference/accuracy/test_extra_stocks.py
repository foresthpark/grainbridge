"""Stocks Grain Bridge shows that upstream does not ship (Negs-built, Fotufilm, Negs' B&W expansion).

There is no upstream render to compare with, so these are held to the helper itself: each renders on its default
paper on both raws and the chart, the output is sane (not black, not white, B&W stays neutral), and its mean level per
channel is recorded so the gated run catches any change against the baseline.
"""

import numpy as np
import pytest

from chart import make_chart
from conftest import missing
from helpers import RAWS, REPO, UPSTREAM_PROFILES, catalog_profiles, default_paper, fixture_for, helper_render, \
    load_input, make_input

EXTRA = [stock for stock in catalog_profiles() if stock["id"] not in UPSTREAM_PROFILES]
FILMS = sorted(stock["id"] for stock in EXTRA if not stock["paper"])
PAPERS = sorted(stock["id"] for stock in EXTRA if stock["paper"])
PAPER_TEST_FILMS = {False: "kodak_portra_400", True: "ilford_hp5_plus"}  # by the paper's B&W flag
MEAN_LEVEL_RANGE = (5, 250)  # per channel, of 255: a render that is nearly black or white is broken
MAX_BW_CHANNEL_SPREAD = 0.01  # of full scale: B&W output is neutral


@pytest.fixture(scope="session")
def catalog(helper):
    return {stock["id"]: stock for stock in helper({"command": "catalog"})[1]["profiles"]}


@pytest.fixture(scope="session", params=[*RAWS, "chart"], ids=[*(raw.split(".")[0] for raw in RAWS), "chart"])
def any_input(request):
    """Both raws and the chart."""
    if request.param == "chart":
        return load_input(make_chart()[0])
    if not (REPO / "test_raws" / request.param).exists():
        missing(request.config, f"{request.param} not in test_raws/")
    return make_input(request.param)


def check(rgb, is_bw, label, record):
    levels = rgb.mean(axis=(0, 1)) * 255
    spread = np.abs(rgb - rgb.mean(axis=2, keepdims=True)).max()
    print(f"{label}: mean level {np.round(levels, 1)}, channel spread {spread:.4f}")
    record(mean_level255=levels)
    assert np.all(np.isfinite(rgb))
    assert np.all((levels > MEAN_LEVEL_RANGE[0]) & (levels < MEAN_LEVEL_RANGE[1]))
    if is_bw:
        assert spread <= MAX_BW_CHANNEL_SPREAD


@pytest.mark.parametrize("film", FILMS)
def test_extra_film_renders(helper, catalog, any_input, film, record):
    stock = catalog[film]
    paper = default_paper(catalog, stock)
    rgb = helper_render(helper, any_input, film, paper, fixture_for(stock))
    check(rgb, stock["bw"], f"{any_input[0].stem} {film}/{paper}", record)


@pytest.mark.parametrize("paper", PAPERS)
def test_extra_paper_renders(helper, catalog, image, paper, record):
    film = PAPER_TEST_FILMS[catalog[paper]["bw"]]
    rgb = helper_render(helper, image, film, paper, "negative")
    check(rgb, catalog[paper]["bw"], f"{image[0].stem} {film}/{paper}", record)
