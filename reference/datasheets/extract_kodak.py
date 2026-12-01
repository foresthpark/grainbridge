"""Reads a Kodak Professional film's characteristic and spectral density curves from Kodak's own datasheet.

One config per stock (STOCKS below); Portra 400 (E-4050, revised 1-25) and Portra 160 (E-4051) share the page 4 layout.

Two independent readings of the same printed chart:
- vector: the curves are stroked paths in the PDF. The axes are fitted through the frame edges and tick marks
  (least squares), and every path vertex is mapped to log exposure and density.
- raster: the page is rendered at 1200 dpi, the frame and ticks are found again in the pixels, and at chosen
  exposures the three ink runs in the pixel column give the densities.
Their differences, with the printed line width, give the reading uncertainty (README.md).

Run once per stock, outputs are committed (the PDFs are not: Kodak's copyright; keep them in .pdf-cache/):
  uv run --no-project --with pymupdf --with numpy --with matplotlib python -I reference/datasheets/extract_kodak.py \
      portra_400 reference/datasheets/.pdf-cache/e4050.pdf
PDFs: https://kodakprofessional.com/sites/default/files/2025-07/e4050.pdf (Portra 400), .../e4051.pdf (Portra 160)
"""

import csv
import hashlib
import json
import sys
from pathlib import Path

import numpy as np
import pymupdf

HERE = Path(__file__).parent
CHANNELS = ["B", "G", "R"]  # Kodak's labels, top to bottom on the chart
CURVE_WIDTH = 0.96  # pt, the curves' usual stroke width in Kodak's PDFs
CURVE_WIDTH_TOLERANCE = 0.05  # E-4051 strokes one curve at 1.0 pt
RASTER_DPI = 1200
LOG_E = [-4.0, -3.0, -2.0, -1.0, 0.0, 1.0]  # frame left, four ticks, frame right
DENSITY = [0.0, 1.0, 2.0, 3.0, 4.0]  # frame bottom, three ticks, frame top
STOCKS = {
    "portra_400": {
        "pdf_sha256": "70b15171673c5d01505f58ace448995ad72acbe5e401d1966563a61ac0712838",
        "page": 3,  # zero-based: printed page 4, "CURVES"
        "panel": (70, 98, 280, 300),  # the "Characteristic Curves" plot, PDF points (below its title rule)
        "spectral_panel": (320, 98, 580, 310),  # "Spectral-Dye-Density Curves", PDF points
        # Wavelength and density axis points, left to right and bottom to top. "frame" uses the plot frame's edge.
        "spectral_nm": [450, 500, 550, 600, 650],
        "spectral_nm_frame": None,
        "spectral_d": [0.5, 1.0, 1.5, 2.0],
        "raster_check_log_e": [-3.1, -2.8, -2.5, -1.5, -0.5, 0.3],  # toe (clear of the labels), straight part, highest
    },
    "portra_160": {
        "pdf_sha256": "1f3430cd8e1b4ad370d8bbf8c648f6f5871a9911dfd5794613e9bbf3bbf9cb82",
        "page": 3,
        "panel": (70, 98, 280, 300),
        "spectral_panel": (320, 98, 580, 310),
        # Only two wavelength ticks are printed (500, 600 nm), so the frame's 400 and 700 nm edges join the fit.
        "spectral_nm": [500, 600],
        "spectral_nm_frame": (400, 700),
        "spectral_d": [0.5, 1.0, 1.5, 2.0],
        # The curves start at -3.03 here, so the B/G/R labels fill the -3.1 column; check inside the plotted range.
        "raster_check_log_e": [-2.8, -2.6, -2.4, -1.5, -0.5, 0.3],
    },
}

def axis_fit(positions, values):
    """values = a + b * position, least squares; returns (a, b, worst residual in data units)."""
    b, a = np.polyfit(positions, values, 1)
    return a, b, float(np.max(np.abs(a + b * np.asarray(positions) - values)))


def frame_edges(drawings, lines):
    """The plot frame's x and y edges: four long lines (E-4050) or one rectangle (E-4051)."""
    frame_x = sorted({round(d["rect"].x0, 2) for d in lines if d["rect"].height > 150})
    frame_y = sorted({round(d["rect"].y0, 2) for d in lines if d["rect"].width > 150})
    if not frame_x and not frame_y:
        boxes = [d["rect"] for d in drawings if len(d["items"]) == 1 and d["items"][0][0] == "re"
                 and d["rect"].width > 150 and d["rect"].height > 150]
        assert len(boxes) == 1, boxes
        frame_x, frame_y = [round(boxes[0].x0, 2), round(boxes[0].x1, 2)], [round(boxes[0].y0, 2), round(boxes[0].y1, 2)]
    return frame_x, frame_y


def is_curve(drawing, min_items):
    return len(drawing["items"]) > min_items and abs(drawing["width"] - CURVE_WIDTH) < CURVE_WIDTH_TOLERANCE


def vector_reading(page, panel):
    drawings = [d for d in page.get_drawings() if panel.contains(d["rect"]) and d.get("width")]
    lines = [d for d in drawings if len(d["items"]) == 1 and d["items"][0][0] == "l"]
    frame_x, frame_y = frame_edges(drawings, lines)
    x_ticks = sorted(d["rect"].x0 for d in lines if d["rect"].width < 0.1 and 2 < d["rect"].height < 12)
    y_ticks = sorted((d["rect"].y0 for d in lines if d["rect"].height < 0.1 and 2 < d["rect"].width < 12), reverse=True)
    assert len(frame_x) == 2 and len(frame_y) == 2, (frame_x, frame_y)
    assert len(x_ticks) == 4 and len(y_ticks) == 3, (x_ticks, y_ticks)
    x_fit = axis_fit([frame_x[0], *x_ticks, frame_x[1]], LOG_E)
    y_fit = axis_fit([frame_y[1], *y_ticks, frame_y[0]], DENSITY)
    curves = sorted((d for d in drawings if is_curve(d, 10)), key=lambda d: d["rect"].y0)
    assert len(curves) == 3, len(curves)
    readings = {}
    for channel, curve in zip(CHANNELS, curves):
        points = [curve["items"][0][1]] + [item[2] for item in curve["items"]]
        log_e = [x_fit[0] + x_fit[1] * p.x for p in points]
        density = [y_fit[0] + y_fit[1] * p.y for p in points]
        readings[channel] = sorted(zip(log_e, density))
    return readings, {"log_e": x_fit, "density": y_fit}


def raster_reading(page, panel, check_log_e):
    scale = RASTER_DPI / 72
    pixmap = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), clip=panel, colorspace=pymupdf.csGRAY)
    ink = np.frombuffer(pixmap.samples, np.uint8).reshape(pixmap.height, pixmap.width) < 128
    rows, cols = np.where(ink)
    # The frame: the longest dark row and column runs at the edges of the inked area.
    row_counts, col_counts = ink.sum(axis=1), ink.sum(axis=0)
    long_rows = np.where(row_counts > 0.8 * row_counts.max())[0]
    long_cols = np.where(col_counts > 0.8 * col_counts.max())[0]
    top, bottom = long_rows[long_rows < pixmap.height / 2].mean(), long_rows[long_rows > pixmap.height / 2].mean()
    left, right = long_cols[long_cols < pixmap.width / 2].mean(), long_cols[long_cols > pixmap.width / 2].mean()
    x_fit = axis_fit([left, right], [LOG_E[0], LOG_E[-1]])
    y_fit = axis_fit([bottom, top], [DENSITY[0], DENSITY[-1]])
    stroke = CURVE_WIDTH * scale
    checks = []
    for log_e in check_log_e:
        column = int(round((log_e - x_fit[0]) / x_fit[1]))
        dark = np.where(ink[int(top + 3 * stroke):int(bottom - 3 * stroke), column])[0] + int(top + 3 * stroke)
        runs = np.split(dark, np.where(np.diff(dark) > 1)[0] + 1)
        # Left of about -1.2 logE the chart's text box sits above the curves: the curves are the three lowest runs.
        centres = sorted(run.mean() for run in runs if stroke * 0.5 <= len(run) <= stroke * 3)[-3:]
        if len(centres) != 3:
            print(f"  raster: {log_e} logE skipped, ink runs {[len(run) for run in runs]}")
            continue  # a label or overlap in this column: leave the point out rather than guess
        for channel, centre in zip(CHANNELS, sorted(centres)):
            checks.append((channel, log_e, float(y_fit[0] + y_fit[1] * centre)))
    return checks, {"frame_px": [left, top, right, bottom], "px_per_log_e": 1 / x_fit[1],
                    "px_per_density": -1 / y_fit[1]}


def spectral_reading(page, stock):
    """Kodak's 'Minimum Density' and 'Midscale Neutral' spectral densities, axes fitted through the panel's ticks
    (and the frame's edges where the stock's config says so)."""
    panel = pymupdf.Rect(stock["spectral_panel"])
    drawings = [d for d in page.get_drawings() if panel.contains(d["rect"]) and d.get("width")]
    lines = [d for d in drawings if len(d["items"]) == 1 and d["items"][0][0] == "l"]
    x_ticks = sorted(d["rect"].x0 for d in lines if d["rect"].width < 0.1 and 2 < d["rect"].height < 12)
    y_ticks = sorted((d["rect"].y0 for d in lines if d["rect"].height < 0.1 and 2 < d["rect"].width < 12), reverse=True)
    assert len(x_ticks) == len(stock["spectral_nm"]) and len(y_ticks) == len(stock["spectral_d"]), (x_ticks, y_ticks)
    x_positions, x_values = x_ticks, stock["spectral_nm"]
    if stock["spectral_nm_frame"]:
        frame_x, _ = frame_edges(drawings, lines)
        x_positions = [frame_x[0], *x_ticks, frame_x[1]]
        x_values = [stock["spectral_nm_frame"][0], *stock["spectral_nm"], stock["spectral_nm_frame"][1]]
    x_fit, y_fit = axis_fit(x_positions, x_values), axis_fit(y_ticks, stock["spectral_d"])
    curves = sorted((d for d in drawings if is_curve(d, 10)), key=lambda d: d["rect"].y0)
    assert len(curves) == 2, len(curves)
    readings = {}
    for name, curve in zip(["midscale_neutral", "minimum_density"], curves):  # top, bottom on the chart
        points = [curve["items"][0][1]] + [item[2] for item in curve["items"]]
        readings[name] = sorted((x_fit[0] + x_fit[1] * q.x, y_fit[0] + y_fit[1] * q.y) for q in points)
    return readings, {"nm": x_fit, "density": y_fit}


def write_overlay(page, panel, out, axes, vector, raster):
    """The printed chart with the vector reading (lines) and the raster check (crosses) drawn on top."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    scale = 600 / 72
    pixmap = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), clip=panel)
    image = np.frombuffer(pixmap.samples, np.uint8).reshape(pixmap.height, pixmap.width, pixmap.n)
    to_px = lambda log_e, density: (((np.asarray(log_e) - axes["log_e"][0]) / axes["log_e"][1] - panel.x0) * scale,
                                    ((np.asarray(density) - axes["density"][0]) / axes["density"][1] - panel.y0) * scale)
    figure, ax = plt.subplots(figsize=(8, 8), dpi=150)
    ax.imshow(image, alpha=0.6)
    for channel, colour in zip(CHANNELS, ("tab:blue", "tab:green", "tab:red")):
        ax.plot(*to_px(*zip(*vector[channel])), color=colour, lw=0.8, label=f"{channel} vector")
        points = [(log_e, density) for c, log_e, density in raster if c == channel]
        ax.plot(*to_px(*zip(*points)), "x", color=colour, ms=8, label=f"{channel} raster")
    ax.legend(loc="lower right", fontsize=7)
    ax.set_axis_off()
    figure.savefig(out / "overlay.png", bbox_inches="tight")


def main():
    name, pdf = sys.argv[1], Path(sys.argv[2])
    stock = STOCKS[name]
    digest = hashlib.sha256(pdf.read_bytes()).hexdigest()
    assert digest == stock["pdf_sha256"], f"another revision of {name}'s datasheet ({digest})"
    page = pymupdf.open(pdf)[stock["page"]]
    panel = pymupdf.Rect(stock["panel"])
    vector, axes = vector_reading(page, panel)
    raster, raster_axes = raster_reading(page, panel, stock["raster_check_log_e"])
    spectral, spectral_axes = spectral_reading(page, stock)
    out = HERE / name
    out.mkdir(exist_ok=True)
    start, end = max(vector[c][0][0] for c in CHANNELS), min(vector[c][-1][0] for c in CHANNELS)
    grid = np.round(np.arange(np.ceil(start * 20) / 20, end, 0.05), 3)  # inside every curve's plotted range
    with open(out / "characteristic.csv", "w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["log_exposure_lux_s", "density_status_m_r", "density_status_m_g", "density_status_m_b"])
        for log_e in grid:
            writer.writerow([log_e, *(round(float(np.interp(log_e, *zip(*vector[c]))), 4) for c in "RGB")])
    differences = []
    for channel, log_e, density in raster:
        vector_density = float(np.interp(log_e, *zip(*vector[channel])))
        differences.append({"channel": channel, "log_exposure": log_e, "vector": round(vector_density, 4),
                            "raster": round(density, 4), "difference": round(density - vector_density, 4)})
    report = {
        "pdf_sha256": digest, "page": stock["page"] + 1,
        "axes": {name: {"intercept": fit[0], "per_pt": fit[1], "worst_tick_residual": fit[2]} for name, fit in axes.items()},
        "plotted_range": {c: [round(vector[c][0][0], 3), round(vector[c][-1][0], 3)] for c in CHANNELS},
        "vertices": {c: len(vector[c]) for c in CHANNELS},
        "raster": raster_axes, "raster_vs_vector": differences,
        "spectral_axes": {name: {"intercept": fit[0], "per_pt": fit[1], "worst_tick_residual": fit[2]}
                          for name, fit in spectral_axes.items()},
        "line_half_width": {"density": CURVE_WIDTH / 2 * abs(axes["density"][1]),
                            "log_exposure": CURVE_WIDTH / 2 * abs(axes["log_e"][1])},
    }
    write_overlay(page, panel, out, axes, vector, raster)
    wavelengths = np.arange(400, 701, 5)
    with open(out / "spectral_density.csv", "w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["wavelength_nm", "minimum_density", "midscale_neutral_density"])
        for nm in wavelengths:
            writer.writerow([int(nm), *(round(float(np.interp(nm, *zip(*spectral[name]))), 4)
                                        for name in ("minimum_density", "midscale_neutral"))])
    (out / "extraction.json").write_text(json.dumps(report, indent=1) + "\n")
    worst = max(abs(d["difference"]) for d in differences)
    print(f"vector: {report['vertices']} vertices, tick residuals {axes['log_e'][2]:.4f} logE, "
          f"{axes['density'][2]:.4f} D; raster check: {len(differences)} points, worst difference {worst:.4f} D")


if __name__ == "__main__":
    main()
