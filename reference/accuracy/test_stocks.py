"""Every upstream stock Grain Bridge shows (colour and B&W), the chart, flat-patch grain, exposure and the noise floor.

Films and papers are the helper's catalog entries that upstream also ships at the pin (the others are in
test_extra_stocks.py). Each film's paper follows Catalog.swift's defaultPaper.
"""

import json

import numpy as np
import pytest

from chart import FLAT_LINEAR, interior, make_chart
from helpers import FIXTURES, UPSTREAM_PROFILES, catalog_profiles, default_paper, delta_e, fixture_for, load_input, \
    render_both

STOCKS = json.loads((FIXTURES / "upstream-28bf883-colour-stocks.json").read_text())
UPSTREAM = [stock for stock in catalog_profiles() if stock["id"] in UPSTREAM_PROFILES]
FILMS = sorted(stock["id"] for stock in UPSTREAM if not stock["paper"])
PAPERS = sorted(stock["id"] for stock in UPSTREAM if stock["paper"])
PAPER_TEST_FILMS = {False: "kodak_portra_400", True: "kodak_doublex"}  # by the paper's B&W flag
# B&W development (Look.filmDevelopmentMinutes / printDevelopmentMinutes): every time other than the default
# (upstream's middle entry) of each upstream stock measured at several. The helper's field and upstream's differ.
DEVELOPMENT = [(stock["id"], minutes) for stock in UPSTREAM if len(stock["development_times"]) > 1
               for index, minutes in enumerate(stock["development_times"])
               if index != (len(stock["development_times"]) - 1) // 2]
GRAIN_FILMS = ["kodak_portra_400", "kodak_ektar_100", "kodak_kodachrome_64", "kodak_vision3_500t"]
FORMATS_MM = [36.0, 56.0, 70.0]  # 135, 645 and 6x6, 6x7
EV_OFFSETS = [-2.0, 2.0]
MAX_GRAIN_RMS_DEVIATION = 0.15
MAX_MEAN_SHIFT = 0.002  # per channel, encoded RGB


@pytest.fixture(scope="session")
def catalog(helper):
    profiles = {stock["id"]: stock for stock in helper({"command": "catalog"})[1]["profiles"]}
    missing = set(STOCKS) - set(profiles)
    assert not missing, f"the helper's catalog lacks {sorted(missing)}"
    return profiles


@pytest.fixture(scope="session")
def chart():
    path, regions = make_chart()
    return load_input(path), regions


def target(catalog, film):
    """(paper, fixture) as the app would render this film (Catalog.defaultPaper)."""
    stock = catalog[film]
    return default_paper(catalog, stock), fixture_for(stock)


def check_no_grain(python_rgb, helper_rgb, space, label, record):
    de = delta_e(python_rgb, helper_rgb, space)
    codes = np.abs(python_rgb - helper_rgb) * 255
    print(f"{label}: mean ΔE {de.mean():.4f} p99 {np.percentile(de, 99):.3f} max {de.max():.3f}, "
          f"mean {codes.mean():.3f}/255 max {codes.max():.3f}/255")
    record(mean_de=de.mean(), max_de=de.max())
    assert de.mean() <= 0.05
    assert (de > 0.5).mean() <= 1e-4
    return de


@pytest.mark.parametrize("space", ["sRGB", "ProPhoto RGB"])
@pytest.mark.parametrize("film", FILMS)
def test_film_with_target_print(helper, catalog, image, film, space, refresh, record):
    paper, fixture = target(catalog, film)
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, space, grain=False, refresh=refresh)
    check_no_grain(python_rgb, helper_rgb, space, f"{image[0].stem} {film}/{paper} {space}", record)


@pytest.mark.parametrize("paper", PAPERS)
def test_paper(helper, catalog, image, paper, refresh, record):
    film = PAPER_TEST_FILMS[catalog[paper]["bw"]]
    python_rgb, helper_rgb = render_both(helper, image, film, paper, "negative", "sRGB", grain=False, refresh=refresh)
    check_no_grain(python_rgb, helper_rgb, "sRGB", f"{image[0].stem} {film}/{paper}", record)


@pytest.mark.parametrize("film", FILMS)
def test_chart(helper, catalog, chart, film, refresh, record):
    (image, regions) = chart
    paper, fixture = target(catalog, film)
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, "sRGB", grain=False, refresh=refresh)
    de = check_no_grain(python_rgb, helper_rgb, "sRGB", f"chart {film}/{paper}", record).reshape(python_rgb.shape[:2])
    worst = max(regions, key=lambda name: de[interior(regions[name], 0)].mean())
    print(f"  worst region {worst}: mean ΔE {de[interior(regions[worst], 0)].mean():.4f}")

def development(catalog, stock, minutes):
    """(film, paper, helper fields, upstream fields) for developing `stock` (a film or a paper) for `minutes`."""
    if catalog[stock]["paper"]:
        film, paper, stage = PAPER_TEST_FILMS[catalog[stock]["bw"]], stock, "print_render"
    else:
        film, paper, stage = stock, default_paper(catalog, catalog[stock]), "film_render"
    return film, paper, {f"{stage}.development_time": minutes}, {f"{stage}.chemistry.development_time": minutes}


@pytest.mark.parametrize(("stock", "minutes"), DEVELOPMENT, ids=[f"{s}-{m:g}min" for s, m in DEVELOPMENT])
def test_development_time(helper, catalog, image, stock, minutes, refresh, record):
    film, paper, helper_fields, python_fields = development(catalog, stock, minutes)
    python_rgb, helper_rgb = render_both(helper, image, film, paper, "negative", "sRGB", grain=False, refresh=refresh,
                                         helper_only=helper_fields, python_only=python_fields)
    check_no_grain(python_rgb, helper_rgb, "sRGB", f"{image[0].stem} {film}/{paper} {stock} {minutes:g} min", record)


@pytest.mark.parametrize(("stock", "minutes"), DEVELOPMENT, ids=[f"{s}-{m:g}min" for s, m in DEVELOPMENT])
def test_development_time_chart(helper, catalog, chart, stock, minutes, refresh, record):
    (image, _) = chart
    film, paper, helper_fields, python_fields = development(catalog, stock, minutes)
    python_rgb, helper_rgb = render_both(helper, image, film, paper, "negative", "sRGB", grain=False, refresh=refresh,
                                         helper_only=helper_fields, python_only=python_fields)
    check_no_grain(python_rgb, helper_rgb, "sRGB", f"chart {film}/{paper} {stock} {minutes:g} min", record)


@pytest.mark.parametrize("ev_offset", EV_OFFSETS)
def test_exposure_offset(helper, image, ev_offset, refresh, record):
    python_rgb, helper_rgb = render_both(helper, image, "kodak_portra_400", "kodak_portra_endura", "negative", "sRGB",
                                         grain=False, refresh=refresh, ev_offset=ev_offset)
    check_no_grain(python_rgb, helper_rgb, "sRGB", f"{image[0].stem} kodak_portra_400 {ev_offset:+.0f} EV", record)


@pytest.mark.parametrize("format_mm", FORMATS_MM)
@pytest.mark.parametrize("film", GRAIN_FILMS)
def test_flat_patch_grain(helper, catalog, chart, film, format_mm, refresh, record):
    """Grain alone: grain on minus grain off, inside flat patches, so scene texture does not count."""
    (image, regions) = chart
    paper, fixture = target(catalog, film)
    renders = {grain: render_both(helper, image, film, paper, fixture, "sRGB", grain=grain, refresh=refresh,
                                  film_format_mm=format_mm) for grain in (False, True)}
    metrics = {}
    for name in FLAT_LINEAR:
        inside = interior(regions[f"flat_{name}"])
        python_grain = renders[True][0][inside] - renders[False][0][inside]
        helper_grain = renders[True][1][inside] - renders[False][1][inside]
        ratio = np.sqrt((helper_grain ** 2).mean(axis=(0, 1))) / np.sqrt((python_grain ** 2).mean(axis=(0, 1)))
        shift = (renders[True][1][inside] - renders[True][0][inside]).mean(axis=(0, 1))
        print(f"{film} {format_mm:.0f} mm {name}: RMS ratio {np.round(ratio, 3)}, mean shift {np.round(shift, 4)}")
        metrics |= {f"{name}_rms_ratio": ratio, f"{name}_mean_shift255": shift * 255}
    record(**metrics)
    for name in FLAT_LINEAR:
        assert np.all(np.abs(np.array(metrics[f"{name}_rms_ratio"]) - 1) <= MAX_GRAIN_RMS_DEVIATION)
        assert np.all(np.abs(metrics[f"{name}_mean_shift255"]) / 255 <= MAX_MEAN_SHIFT)


def test_noise_floor(helper, image, record):
    """The difference each engine has with itself on a repeat render, which bounds what a regression gate can see."""
    path, pixels, _ = image
    first_python, first_helper = render_both(helper, image, "kodak_portra_400", "kodak_portra_endura", "negative",
                                             "sRGB", grain=False)
    again_python, again_helper = render_both(helper, image, "kodak_portra_400", "kodak_portra_endura", "negative",
                                             "sRGB", grain=False, refresh=True)
    metrics = {}
    for engine, first, again in (("upstream", first_python, again_python), ("helper", first_helper, again_helper)):
        de = delta_e(first, again, "sRGB")
        print(f"{path.stem} {engine} repeat: mean ΔE {de.mean():.6f} max {de.max():.4f}")
        metrics[f"{engine}_repeat_de"] = de.mean()
        assert de.mean() <= 0.05
    record(**metrics)
