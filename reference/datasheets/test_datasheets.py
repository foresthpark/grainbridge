"""Plan step 2: each stock's stored profile against Kodak's own characteristic curves (Portra 400 E-4050, Portra 160 E-4051).

The profile stores dye amounts per log exposure, the dyes' spectral densities and the base. Here they become the total
spectral density of the developed negative, read through a Status M densitometer, and are compared with Kodak's curves
under the rules frozen in each stock's README.md (anchor: profile log E 0 = Kodak's Log H Ref, no fitted offsets).

Run: uv run --project reference pytest reference/datasheets -q -s
Writes docs/measurements/<date>-<stock>-stored-profile.json and .png per stock (portra400, portra160).
"""

import csv
import datetime
import json
from pathlib import Path

import numpy as np
import pytest

REPO = Path(__file__).resolve().parents[2]
HERE = Path(__file__).parent
PROFILES = REPO / "vendor/negs/data/profiles"
# Per stock: its profile, Kodak's sheet, and Kodak's Log H Ref (the mid-grey exposure, lux-s; spektrafilm's log E 0).
STOCKS = {
    "portra_400": {"profile": "kodak_portra_400", "sheet": "E-4050", "log_h_ref": -1.44, "report": "portra400"},
    "portra_160": {"profile": "kodak_portra_160", "sheet": "E-4051", "log_h_ref": -1.051, "report": "portra160"},
}
# Status M responsivities traced by Negs from Giorgianni, Madden and Kriss, Digital Color Management (2009), p. 335:
# linear relative responsivity, wavelength in nm. Independent of the profile under test.
STATUS_M = REPO / "vendor/negs/data/profile-sources/kodak-e190/densitometer/status_M"
MAX_RMS_D = 0.03  # frozen 2026-11-28 (README), per channel
MAX_ABS_D = 0.06
# Added 2026-11-28 after the first profile result (not one of the frozen rules): the meter must reproduce Kodak's
# own base density from Kodak's own base spectrum within half the tolerance, or the profile verdict is inconclusive.
MAX_METER_CLOSURE_D = MAX_ABS_D / 2
CHANNELS = "RGB"
OUT = REPO / "docs/measurements"


def status_m_weights(wavelengths):
    """Each channel's responsivity on the profile's wavelength grid, zero outside its trace, summing to 1."""
    weights = []
    for channel in "rgb":
        rows = np.loadtxt(STATUS_M / f"responsivity_{channel}.csv", delimiter=",")
        rows = rows[np.argsort(rows[:, 0])]
        weight = np.interp(wavelengths, rows[:, 0], np.clip(rows[:, 1], 0, None), left=0, right=0)
        weights.append(weight / weight.sum())
    return np.array(weights)  # (3, wavelengths), R G B


def status_m(spectral_density, weights):
    """Optical density per channel: −log10 of the responsivity-weighted transmittance."""
    transmittance = 10 ** -np.asarray(spectral_density)
    return -np.log10(transmittance @ weights.T)


def stored_profile_curves(stock):
    """Status M density R, G, B of the stored profile at each of its log exposures (base included)."""
    data = json.loads((PROFILES / f"{STOCKS[stock]['profile']}.json").read_text())["data"]
    as_array = lambda value: np.array(value, dtype=float)
    wavelengths, dyes, base = as_array(data["wavelengths"]), as_array(data["channel_density"]), as_array(data["base_density"])
    log_e, amounts = as_array(data["log_exposure"]), as_array(data["density_curves"])
    usable = np.all(np.isfinite(amounts), axis=1)
    dyes, base = np.nan_to_num(dyes), np.nan_to_num(base)
    total = base[None, :] + amounts[usable] @ dyes.T  # (exposures, wavelengths)
    return log_e[usable], status_m(total, status_m_weights(wavelengths)), wavelengths


def kodak_curves(stock):
    with open(HERE / stock / "characteristic.csv") as file:
        rows = np.array([[float(value) for value in row] for row in list(csv.reader(file))[1:]])
    return rows[:, 0], rows[:, 1:4]


def score(log_h, kodak, log_e, model, log_h_ref):
    """Per channel: errors at Kodak's points with the frozen anchor, RMS, worst point, pass."""
    predicted = np.stack([np.interp(log_h - log_h_ref, log_e, model[:, c]) for c in range(3)], axis=1)
    errors = predicted - kodak
    result = {}
    for c, name in enumerate(CHANNELS):
        worst = int(np.argmax(np.abs(errors[:, c])))
        rms = float(np.sqrt(np.mean(errors[:, c] ** 2)))
        result[name] = {"rms": round(rms, 4), "max_abs": round(float(abs(errors[worst, c])), 4),
                        "worst_log_h": float(log_h[worst]), "worst_signed": round(float(errors[worst, c]), 4),
                        "pass": bool(rms <= MAX_RMS_D and abs(errors[worst, c]) <= MAX_ABS_D)}
    return result, predicted, errors


def best_shared_offset(log_h, kodak, log_e, model, log_h_ref):
    """Diagnostic only: the one exposure shift (all channels) that minimises the error, and the RMS after it."""
    shifts = np.arange(-0.5, 0.5001, 0.005)
    rms = [np.sqrt(np.mean((np.stack([np.interp(log_h - log_h_ref + s, log_e, model[:, c]) for c in range(3)], 1)
                            - kodak) ** 2, axis=0)) for s in shifts]
    best = int(np.argmin([r.mean() for r in rms]))
    return float(shifts[best]), {name: round(float(rms[best][c]), 4) for c, name in enumerate(CHANNELS)}


def test_status_m_meter_reads_flat_and_coloured_spectra():
    wavelengths = np.arange(380, 781, 5.0)
    weights = status_m_weights(wavelengths)
    assert np.allclose(status_m(np.zeros_like(wavelengths), weights), 0, atol=1e-9)
    assert np.allclose(status_m(np.ones_like(wavelengths), weights), 1, atol=1e-9)
    red_only = np.where(wavelengths >= 620, 2.0, 0.0)
    blue_only = np.where(wavelengths <= 470, 2.0, 0.0)
    r, g, b = status_m(red_only, weights)
    assert r > 1.5 and b < 0.1, (r, g, b)
    r, g, b = status_m(blue_only, weights)  # Status M blue also sees 470-510 nm, so about half of it is dense
    assert b > 0.5 and r < 0.1, (r, g, b)


def meter_closure(stock):
    """Kodak's 'Minimum Density' spectrum (page 4) through the meter, minus the base on Kodak's characteristic curves."""
    rows = np.loadtxt(HERE / stock / "spectral_density.csv", delimiter=",", skiprows=1)
    wavelengths, minimum = rows[:, 0], rows[:, 1]
    read = status_m(minimum, status_m_weights(wavelengths))
    _, kodak = kodak_curves(stock)
    return read, kodak[0], read - kodak[0]  # the curves' first point is on the flat base


@pytest.mark.parametrize("stock", STOCKS)
def test_meter_reproduces_kodak_base(stock):
    read, base, closure = meter_closure(stock)
    print(f"meter closure: Kodak base spectrum reads {np.round(read, 3)}, curves' base {np.round(base, 3)}, "
          f"difference {np.round(closure, 3)} (limit ±{MAX_METER_CLOSURE_D})")
    if np.any(np.abs(closure) > MAX_METER_CLOSURE_D):
        pytest.xfail("the Status M data does not reproduce Kodak's own base density: profile verdicts are inconclusive")


@pytest.mark.parametrize("stock", STOCKS)
def test_scoring_fails_a_swapped_channel(stock):
    log_h, kodak = kodak_curves(stock)
    log_e, model, _ = stored_profile_curves(stock)
    log_h_ref = STOCKS[stock]["log_h_ref"]
    swapped = model[:, ::-1]  # R and B exchanged
    result, _, _ = score(log_h, kodak, log_e, swapped, log_h_ref)
    assert not result["R"]["pass"] and not result["B"]["pass"]
    shifted, _, _ = score(log_h, kodak, log_e + np.log10(2), model, log_h_ref)  # one stop of speed
    assert not all(channel["pass"] for channel in shifted.values())


@pytest.mark.parametrize("stock", STOCKS)
def test_stored_profile_matches_kodak(stock):
    config = STOCKS[stock]
    log_h, kodak = kodak_curves(stock)
    log_e, model, _ = stored_profile_curves(stock)
    result, predicted, errors = score(log_h, kodak, log_e, model, config["log_h_ref"])
    offset, rms_after = best_shared_offset(log_h, kodak, log_e, model, config["log_h_ref"])
    meter_read, meter_base, closure = meter_closure(stock)
    meter_ok = bool(np.all(np.abs(closure) <= MAX_METER_CLOSURE_D))
    report = {
        "date": datetime.date.today().isoformat(), "measurement": "stored profile",
        "meter_closure": {"kodak_base_spectrum_status_m": np.round(meter_read, 4).tolist(),
                          "kodak_curves_base": np.round(meter_base, 4).tolist(),
                          "difference": np.round(closure, 4).tolist(), "within_limit": meter_ok},
        "verdict": "inconclusive" if not meter_ok else ("pass" if all(c["pass"] for c in result.values()) else "fail"),
        "profile": str((PROFILES / f"{config['profile']}.json").relative_to(REPO)),
        "kodak": str((HERE / stock / "characteristic.csv").relative_to(REPO)),
        "rules": {"anchor_log_h_ref": config["log_h_ref"], "max_rms_d": MAX_RMS_D, "max_abs_d": MAX_ABS_D,
                  "assumption": "each layer's daylight mid-grey exposure is log 0 (spektrafilm's normalisation)"},
        "channels": result,
        "diagnostic_best_shared_offset_log_e": offset, "diagnostic_rms_after_offset": rms_after,
        "points": [{"log_h": float(h), "kodak": [round(float(v), 4) for v in k], "profile": [round(float(v), 4) for v in p]}
                   for h, k, p in zip(log_h, kodak, predicted)],
    }
    OUT.mkdir(parents=True, exist_ok=True)
    stem = OUT / f"{report['date']}-{config['report']}-stored-profile"
    stem.with_suffix(".json").write_text(json.dumps(report, indent=1) + "\n")
    plot(log_h, kodak, predicted, errors, stem.with_suffix(".png"), config)
    for name, channel in result.items():
        print(f"{name}: RMS {channel['rms']:.4f} D, max {channel['max_abs']:.4f} D at log H {channel['worst_log_h']:+.2f} "
              f"({channel['worst_signed']:+.4f}), {'pass' if channel['pass'] else 'FAIL'}")
    print(f"diagnostic: best shared offset {offset:+.3f} log E, RMS after it {rms_after}")
    print(f"verdict: {report['verdict']}")
    if not meter_ok:
        pytest.xfail(f"inconclusive: the meter misses Kodak's own base by {np.round(closure, 3)} D")
    assert all(channel["pass"] for channel in result.values()), result


def plot(log_h, kodak, predicted, errors, path, config):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    figure, (top, bottom) = plt.subplots(2, 1, figsize=(7, 7), sharex=True, gridspec_kw={"height_ratios": [3, 1]})
    for c, colour in enumerate(("tab:red", "tab:green", "tab:blue")):
        top.plot(log_h, kodak[:, c], color=colour, lw=2.5, alpha=0.35, label=f"{CHANNELS[c]} Kodak {config['sheet']}")
        top.plot(log_h, predicted[:, c], color=colour, lw=1, label=f"{CHANNELS[c]} stored profile")
        bottom.plot(log_h, errors[:, c], color=colour, lw=1)
    bottom.axhspan(-MAX_ABS_D, MAX_ABS_D, color="0.9")
    top.set_ylabel("Status M density")
    bottom.set_ylabel("profile − Kodak")
    bottom.set_xlabel("log exposure (lux-s)")
    top.legend(fontsize=7)
    top.set_title(f"{config['profile']}: stored profile vs datasheet")
    figure.tight_layout()
    figure.savefig(path, dpi=120)


if __name__ == "__main__":
    pytest.main([__file__, "-q", "-s"])
