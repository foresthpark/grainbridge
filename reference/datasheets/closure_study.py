"""Why Status M misses Kodak's own Portra 400 base (diagnosis only; the frozen rules in portra_400/README.md stay).

Kodak's 'Minimum Density' spectrum (E-4050 p. 4) read through Negs' traced Status M gives 0.026, 0.023, 0.069 D (R, G, B)
less than the base on Kodak's characteristic curves. Each experiment below changes one thing and reports how far the
closure moves. Nothing here picks a winner or changes a verdict.

Run: uv run --project reference python reference/datasheets/closure_study.py
Writes docs/measurements/<date>-portra400-closure-study.json and .md.
"""

import datetime
import json

import numpy as np

from test_datasheets import CHANNELS, HERE, MAX_METER_CLOSURE_D, OUT, STATUS_M, STOCKS
from test_datasheets import kodak_curves as stock_curves

STOCK = "portra_400"
KODAK_SPECTRAL = HERE / STOCK / "spectral_density.csv"
LOG_H_REF = STOCKS[STOCK]["log_h_ref"]


def kodak_curves():
    return stock_curves(STOCK)

EXTRACTION = KODAK_SPECTRAL.parent / "extraction.json"
KODAK_RANGE_NM = (400.0, 700.0)  # the spectral chart's frame
STROKE_PT = 0.96  # Kodak's line width; the same pen as the characteristic chart (extract_e4050.CURVE_WIDTH)


def responsivity(channel, shift_nm=0.0):
    rows = np.loadtxt(STATUS_M / f"responsivity_{channel}.csv", delimiter=",")
    rows = rows[np.argsort(rows[:, 0])]
    return rows[:, 0] + shift_nm, np.clip(rows[:, 1], 0, None)


def weights(grid, shift_nm=0.0):
    """Responsivity on the grid, zero outside the trace, each channel summing to 1."""
    out = []
    for channel in "rgb":
        nm, value = responsivity(channel, shift_nm)
        weight = np.interp(grid, nm, value, left=0, right=0)
        out.append(weight / weight.sum())
    return np.array(out)


def read(grid, density, w):
    return -np.log10((10 ** -density) @ w.T)


def kodak_spectra():
    rows = np.loadtxt(KODAK_SPECTRAL, delimiter=",", skiprows=1)
    return rows[:, 0], rows[:, 1], rows[:, 2]  # nm, minimum, midscale neutral


def curves_at(log_h):
    """Kodak's characteristic curves (Status M, R G B) at one log H, interpolated; must be inside the plotted range."""
    h, d = kodak_curves()
    assert h[0] <= log_h <= h[-1], log_h
    return np.array([np.interp(log_h, h, d[:, c]) for c in range(3)])


def closure(density_fn, grid_step=5.0, shift_nm=0.0, spectral_shift_nm=0.0, density_offset=0.0, which="minimum"):
    nm, minimum, midscale = kodak_spectra()
    spectrum = minimum if which == "minimum" else midscale
    grid = np.arange(KODAK_RANGE_NM[0], KODAK_RANGE_NM[1] + 1e-9, grid_step)
    density = np.interp(grid, nm + spectral_shift_nm, spectrum) + density_offset
    target = density_fn()
    return read(grid, density, weights(grid, shift_nm)) - target


def base_target():
    return kodak_curves()[1][0]  # the curves' first point, on the flat toe


def midscale_target():
    return curves_at(LOG_H_REF)


def rounded(values):
    return [round(float(v), 4) for v in values]


def coverage():
    """Share of each channel's responsivity inside Kodak's 400 to 700 nm frame (1 nm grid)."""
    grid = np.arange(350, 801, 1.0)
    w = weights(grid)
    inside = (grid >= KODAK_RANGE_NM[0]) & (grid <= KODAK_RANGE_NM[1])
    return rounded(w[:, inside].sum(axis=1))


def toe_floor():
    """How much the curves are still rising at their first point: the base may sit a little lower."""
    h, d = kodak_curves()
    slope = (d[1] - d[0]) / (h[1] - h[0])  # D per log H at the left end
    return rounded(slope * 0.04)  # to the plotted range's start, -3.44, 0.04 left of the first sample


def main():
    extraction = json.loads(EXTRACTION.read_text())
    half_d = STROKE_PT / 2 * abs(extraction["spectral_axes"]["density"]["per_pt"])
    half_nm = STROKE_PT / 2 * abs(extraction["spectral_axes"]["nm"]["per_pt"])

    baseline = closure(base_target)
    experiments = {
        "baseline": rounded(baseline),
        "midscale_neutral_closure": {
            "what": "Kodak's Midscale Neutral spectrum through Status M, minus Kodak's curves at Log H Ref",
            "difference": rounded(closure(midscale_target, which="midscale")),
        },
        "responsivity_share_inside_400_700nm": coverage(),
        "grid_1nm": rounded(closure(base_target, grid_step=1.0)),
        "spectral_reading_line_width": {
            "half_width_d": round(half_d, 4),
            "half_width_nm": round(half_nm, 3),
            "density_minus": rounded(closure(base_target, density_offset=-half_d)),
            "density_plus": rounded(closure(base_target, density_offset=half_d)),
            "nm_minus": rounded(closure(base_target, spectral_shift_nm=-half_nm)),
            "nm_plus": rounded(closure(base_target, spectral_shift_nm=half_nm)),
        },
        "toe_still_rising_at_first_point_d": toe_floor(),
        "status_m_band_shift": {
            f"{shift:+.0f}nm": rounded(closure(base_target, shift_nm=shift)) for shift in (-10, -5, 5, 10)
        },
    }
    channels_failing = [name for name, value in zip(CHANNELS, baseline) if abs(value) > MAX_METER_CLOSURE_D]
    report = {
        "date": datetime.date.today().isoformat(),
        "question": "Why does Status M read Kodak's D-min spectrum below Kodak's curves' base?",
        "limit_d": MAX_METER_CLOSURE_D,
        "channels": CHANNELS,
        "failing": channels_failing,
        "source_text": "E-4050 p. 4: the spectral chart is 'Typical densities for a midscale neutral subject and D-min', "
        "Exposure: Daylight, Process: C-41; the characteristic chart is Status M, C-41. Both minimums are processed "
        "film (base plus fog), both diffuse density.",
        "experiments": experiments,
    }
    OUT.mkdir(parents=True, exist_ok=True)
    stem = OUT / f"{report['date']}-portra400-closure-study"
    stem.with_suffix(".json").write_text(json.dumps(report, indent=1) + "\n")
    print(json.dumps(report, indent=1))


if __name__ == "__main__":
    main()
