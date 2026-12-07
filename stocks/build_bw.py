"""Builds a B&W film profile of Grain Bridge's own from a manufacturer datasheet.

Uses Negs' B&W preparation (vendor/negs/scripts/bw_expansion/prepare.py) unchanged: the same continuation,
normal-CDF fit, reference-gray normalisation and profile layout as Negs' Tri-X 400. What is ours: reading the
sheet (vector paths, axes fitted to the panel frame and checked against its ticks), several development times
in one profile, and the metadata.

  # once, with the datasheet PDF (not committed: the manufacturer's copyright):
  uv run --no-project --with pymupdf --with numpy --with scipy --with colour-science --with matplotlib \
      --with pillow python -I stocks/build_bw.py kodak_tmax_400 --pdf reference/datasheets/.pdf-cache/f4043_tmax_400.pdf
  # rebuild from the committed points:
  uv run ... python -I stocks/build_bw.py kodak_tmax_400
"""
import argparse
import csv
import hashlib
import importlib.util
import json
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
NEGS = ROOT / "vendor/negs"
AXIS_GATE = 0.002  # worst tick error as a share of the axis range, Negs' gate


def negs_prepare():
    spec = importlib.util.spec_from_file_location("negs_bw_prepare", NEGS / "scripts/bw_expansion/prepare.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# --- reading the sheet

def path_points(drawing, bezier_steps=8):
    points = []
    for item in drawing["items"]:
        if item[0] == "l":
            points += [item[1], item[2]]
        elif item[0] == "c":
            p0, c1, c2, p3 = item[1:5]
            for t in np.linspace(0, 1, bezier_steps + 1):
                s = 1 - t
                points.append(p0 * s**3 + c1 * 3 * s * s * t + c2 * 3 * s * t * t + p3 * t**3)
    xy = np.array([(p.x, p.y) for p in points])
    keep = np.r_[True, np.any(np.abs(np.diff(xy, axis=0)) > 1e-6, axis=1)]
    return xy[keep]


def axes(drawings, panel):
    """Maps PDF points to chart values through the panel frame; checks the result against the tick marks."""
    frame = drawings[panel["frame_drawing"]]["rect"]
    (x0, x1), (y0, y1) = panel["x_range"], panel["y_range"]
    to_x = lambda px: x0 + (px - frame.x0) / frame.width * (x1 - x0)
    to_y = lambda py: y0 + (frame.y1 - py) / frame.height * (y1 - y0)
    errors = [abs(to_x(drawings[int(i)]["rect"].x0) - v) / (x1 - x0) for i, v in panel["check_ticks"]["x"].items()]
    errors += [abs(to_y(drawings[int(i)]["rect"].y0) - v) / (y1 - y0) for i, v in panel["check_ticks"]["y"].items()]
    worst = max(errors)
    if worst > AXIS_GATE:
        raise ValueError(f"axis fit misses a tick by {worst:.4%} of the range (gate {AXIS_GATE:.1%})")
    return to_x, to_y, worst


def write_points(path, header, values, pdf_xy):
    with path.open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow([*header, "pdf_x_pt", "pdf_y_pt"])
        for (a, b), (px, py) in zip(values, pdf_xy):
            writer.writerow([f"{a:.9f}", f"{b:.9f}", f"{px:.9f}", f"{py:.9f}"])


def extract(recipe, pdf, folder):
    import pymupdf
    digest = hashlib.sha256(pdf.read_bytes()).hexdigest()
    if digest != recipe["source"]["sha256"]:
        raise ValueError(f"{pdf} is not the recipe's datasheet (SHA-256 {digest})")
    doc = pymupdf.open(pdf)
    report = {}

    panel = recipe["characteristic"]
    drawings = doc[panel["page"] - 1].get_drawings()
    to_x, to_y, report["characteristic_worst_tick_error"] = axes(drawings, panel)
    for minutes, index in panel["curves"].items():
        xy = path_points(drawings[index])
        xy = xy[np.argsort(xy[:, 0], kind="stable")]
        values = np.c_[to_x(xy[:, 0]), to_y(xy[:, 1])]
        if np.any(np.diff(values[:, 0]) <= 0):
            raise ValueError(f"{minutes} min curve doubles back in exposure")
        write_points(folder / f"d76-{minutes}min.csv", ["log10_exposure_lux_seconds", "total_diffuse_visual_density"], values, xy)

    panel = recipe["sensitivity"]
    drawings = doc[panel["page"] - 1].get_drawings()
    to_x, to_y, report["sensitivity_worst_tick_error"] = axes(drawings, panel)
    xy = path_points(drawings[panel["curve_drawing"]])
    xy = xy[np.argsort(xy[:, 0], kind="stable")]
    xy = xy[np.r_[True, np.diff(xy[:, 0]) > 1e-6]]  # a vertical drop keeps its first point
    write_points(folder / "sensitivity-d1.csv", ["wavelength_nm", "log10_sensitivity"], np.c_[to_x(xy[:, 0]), to_y(xy[:, 1])], xy)
    return report


# --- building the profile

def read_points(path):
    return np.loadtxt(path, delimiter=",", skiprows=1)


def build(recipe, folder, prepare):
    from scipy.interpolate import PchipInterpolator
    from scipy.optimize import brentq
    from scipy.special import ndtr

    film, source = recipe["film"], recipe["source"]
    base, ceiling = film["base_density"], film["assumed_total_density_ceiling"]
    times = sorted(int(t) for t in recipe["characteristic"]["curves"])
    curves = {t: read_points(folder / f"d76-{t}min.csv") for t in times}
    fits = {}
    for t, points in curves.items():
        prior = prepare.film_response(points[:, :2], base, ceiling)
        fits[t] = prepare.fit_response(points[:, :2], prior, base, ceiling, "film")
    default = film["default_development_time"]
    origin_curve = curves[default]
    origin = brentq(lambda x: fits[default][1](x) - base - film["midgray_net_density"], *origin_curve[[0, -1], 0])

    sample = recipe["sampling"]
    log_e = np.linspace(sample["log_exposure_min"], sample["log_exposure_max"], sample["count"])
    nets, models = [], []
    report = dict(exposure_origin=origin, curves={})
    for t in times:
        model, total = fits[t]
        model["centers"][0] = [c - origin for c in model["centers"][0]]
        net = total(log_e + origin) - base
        points = curves[t]
        error = np.interp(points[:, 0] - origin, log_e, net) + base - points[:, 1]
        worst = float(np.max(np.abs(error)))
        if worst > film["density_tolerance"] or not np.isfinite(net).all() or net.min() < -1e-9 or np.any(np.diff(net) < -1e-9):
            raise ValueError(f"{t} min curve failed the source and physical checks: max density error {worst}")
        report["curves"][f"{t}min"] = dict(max_source_density_error=worst, minimum_sampled_net_density=float(net.min()))
        nets.append(net)
        models.append(model)

    sens_points = read_points(folder / "sensitivity-d1.csv")
    wavelengths = np.arange(380, 781, 5)
    valid = (wavelengths >= sens_points[0, 0]) & (wavelengths <= sens_points[-1, 0])
    sensitivity = np.zeros(81)
    sensitivity[valid] = 10 ** PchipInterpolator(sens_points[:, 0], sens_points[:, 1])(wavelengths[valid])
    gray = prepare.reference_gray_spectrum(NEGS / "data")
    report["sensitivity_log_shift"] = float(-np.log10(gray @ sensitivity))
    report["sensitivity_range_nm"] = [int(wavelengths[valid][0]), int(wavelengths[valid][-1])]
    sensitivity /= gray @ sensitivity

    shim = dict(film=dict(id=film["id"], name=film["name"], development_time_minutes=default,
                          sensitivity_note=film["sensitivity_note"]),
                paper=dict(id=recipe["target_print"]),
                sources=dict(kodak=dict(document=source["document"], url=source["url"], sha256=source["sha256"])))
    profile = prepare.make_profile(shim, "film", log_e, nets[times.index(default)], base, sensitivity, models[times.index(default)])
    data = profile["data"]
    data["development_time"] = [float(t) for t in times]
    data["default_development_time"] = float(default)
    data["density_curves"] = np.round(np.array(nets).T, 10).tolist()
    data["density_curves_model"] = dict(model_type="norm_cdfs", **{k: [m[k][0] for m in models] for k in ("centers", "amplitudes", "sigmas")})
    layers = [ndtr((log_e[:, None] - np.array(m["centers"][0])) / np.array(m["sigmas"][0])) * np.array(m["amplitudes"][0]) for m in models]
    data["density_curves_layers"] = np.stack(layers, axis=-1).tolist()
    profile["metadata"] = dict(
        version="grainbridge-bw-1",
        created=recipe.get("created", "2026-12-02"),
        copyright="New preparation: Grain Bridge contributors, 2026. Manufacturer source rights retained.",
        license="Profile and preparation: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/ . Manufacturer graph data retains its original rights.",
        citation="Spektrafilm by Andrea Volpato and contributors, https://github.com/andreavolpato/spektrafilm ; B&W preparation method from Negs (scripts/bw_expansion). Not an upstream stock profile.",
        datasource=f"{source['document']}; {source['url']}; SHA256 {source['sha256']}. Reproduce with stocks/build_bw.py; points and assumptions in stocks/{film['id']}/recipe.json. {film['sensitivity_note']}")

    path = folder / f"{film['id']}.json"
    path.write_text(json.dumps(profile, indent=2, allow_nan=False) + "\n")
    report["profile_sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    report["source_points_sha256"] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(folder.glob("*.csv"))}
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("stock")
    parser.add_argument("--pdf", type=Path, help="re-read the points from the datasheet first")
    args = parser.parse_args()
    folder = ROOT / "stocks" / args.stock
    recipe = json.loads((folder / "recipe.json").read_text())
    report = extract(recipe, args.pdf, folder) if args.pdf else {}
    report |= build(recipe, folder, negs_prepare())
    (folder / "build_report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    sys.exit(main())
