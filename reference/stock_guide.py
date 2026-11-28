"""Writes docs/stocks/stock-guide.html: every stock the pinned engine ships, what defines it, and how it looks.

Run: just stock-guide   (needs the helper built and test_raws/ for the sample image)
Read-only: it reads the helper's catalog, the profile JSON files and renders through the helper. Nothing is edited.
"""

import base64
import html
import io
import json
import sys
import tempfile
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).parent / "accuracy"))
from helpers import DATA, FIXTURES, REPO, SLIDE_HELPER_PAPER, UPSTREAM_PROFILES, default_paper, make_input, \
    start_helper  # noqa: E402

OUT = REPO / "docs/stocks/stock-guide.html"
SAMPLE_RAW = "Canon-eos-r-raw-00004.cr3"
SAMPLE_LONG_EDGE = 600
SAMPLE_FILMS_FOR_PAPERS = {False: "kodak_portra_400", True: "ilford_hp5_plus"}  # by the paper's B&W flag
LAYER_COLOURS = ["#c0392b", "#27ae60", "#2e6fd1"]  # red-, green-, blue-sensitive layers

GLOSSARY = [
    ("log_sensitivity", "Exposure", "How strongly each layer responds to each wavelength of light (log10). Sets how "
     "scene colours are separated: a film's colour rendering starts here."),
    ("density_curves (vs log_exposure)", "Development", "The characteristic curve of each layer: exposure in, dye "
     "density out. Its slope is contrast, its toe and shoulder set shadow and highlight roll-off and latitude."),
    ("density_curves_layers, density_curves_model", "Development", "The same curves split into the fast, medium and "
     "slow sublayers of each colour layer, and the fitted model behind them."),
    ("channel_density", "Dyes", "The spectral density of each dye (cyan, magenta, yellow, or one silver channel for "
     "B&W). Sets which colours the developed film can make when it is printed or scanned."),
    ("base_density", "Dyes", "The density of the film base itself, such as a colour negative's orange mask."),
    ("midscale_neutral_density", "Dyes", "The spectral density of a mid-grey patch, used to balance the layers."),
    ("dir_couplers", "Development", "How much a developing layer holds back itself and its neighbours. Higher "
     "values mean more saturation and edge contrast."),
    ("grain", "Grain", "rms_granularity per layer (bigger is grainier), particle_scale_sublayers and uniformity."),
    ("halation", "Exposure", "Light bouncing back through the film around highlights: strength per layer and the "
     "spread in micrometres. Usually strongest in red."),
    ("target_print", "Printing", "The paper the film is printed on by default. Slides have none: they are scanned."),
    ("info.reference_illuminant, info.densitometer", "Measurement", "The light and densitometer the manufacturer "
     "data was measured with."),
]


def source(stock):
    """Who made the profile. Negs' B&W expansion carries neither helper flag, so it is told apart by upstream's list."""
    if stock["id"] in UPSTREAM_PROFILES:
        return "Upstream"
    if stock["negs_built"]:
        return "Negs-built"
    if stock["fotufilm"]:
        return "Fotufilm"
    return "spektrafilm-rs (B&W expansion)"


def kind(stock, info):
    if stock["paper"]:
        return "Paper"
    if stock["positive"]:
        return "Slide"
    return "Cine negative" if info.get("use") == "cine" else "Negative"


def array(values):
    return np.atleast_2d(np.array(values, dtype=float).T).T if values is not None else None


def numbers(stock, data):
    exposure, curves = np.array(data["log_exposure"], dtype=float), array(data["density_curves"])
    middle = curves[:, curves.shape[1] // 2]
    slope = np.gradient(middle, exposure)
    sensitivity = array(data["log_sensitivity"])
    peaks = [int(np.array(data["wavelengths"])[np.nanargmax(column)]) for column in sensitivity.T]
    return {
        "Peak contrast": f"{np.nanmax(slope):.2f}",
        "Max density": f"{np.nanmax(middle):.2f}",
        "Grain RMS": " / ".join(f"{v:g}" for v in stock["grain"].get("rms_granularity", [])) or "-",
        "Halation": " / ".join(f"{v:g}" for v in stock["halation"].get("halation_strength", [])) or "-",
        "Sensitivity peaks (nm)": " / ".join(map(str, peaks)),
    }


def plots(data):
    figure, axes = plt.subplots(1, 3, figsize=(10, 2.6), dpi=80)
    wavelengths = np.array(data["wavelengths"], dtype=float)
    for ax, (title, x, y, xlabel) in zip(axes, [
        ("Spectral sensitivity", wavelengths, array(data["log_sensitivity"]), "wavelength (nm)"),
        ("Density curves", np.array(data["log_exposure"], dtype=float), array(data["density_curves"]), "log exposure"),
        ("Dye spectra", wavelengths, array(data["channel_density"]), "wavelength (nm)"),
    ]):
        colours = LAYER_COLOURS if y.shape[1] == 3 else ["#444"]
        for column, colour in zip(y.T, colours):
            ax.plot(x, column, color=colour, linewidth=1.4)
        ax.set_title(title, fontsize=10)
        ax.set_xlabel(xlabel, fontsize=8)
        ax.tick_params(labelsize=7)
        ax.grid(alpha=0.25)
    figure.tight_layout()
    return png_data_uri(figure)


def png_data_uri(figure_or_image):
    buffer = io.BytesIO()
    if isinstance(figure_or_image, Image.Image):
        # Grain compresses badly as PNG (about 400 KB per sample), so samples are JPEG.
        figure_or_image.save(buffer, format="JPEG", quality=85)
        return "data:image/jpeg;base64," + base64.b64encode(buffer.getvalue()).decode()
    figure_or_image.savefig(buffer, format="png")
    plt.close(figure_or_image)
    return "data:image/png;base64," + base64.b64encode(buffer.getvalue()).decode()


def sample(call, input_path, stock, stocks):
    """The sample image through this stock with the app's params and auto exposure. Papers print Portra 400."""
    if stock["paper"]:
        film, paper = SAMPLE_FILMS_FOR_PAPERS[stock["bw"]], stock["id"]
    else:  # the app's paper (Catalog.defaultPaper); slides still need one for the helper, which skips it
        film, paper = stock["id"], default_paper(stocks, stock) or SLIDE_HELPER_PAPER
    params = json.loads((FIXTURES / f"parity-params-{'slide' if stocks[film]['positive'] else 'negative'}.json").read_text())
    params["io"]["output_color_space"] = "sRGB"
    params["camera"]["auto_exposure"] = True
    params["camera"]["exposure_compensation_ev"] = 0.0
    frame = call.dir / "sample.rgba"
    try:
        _, reply = call({"command": "render", "input": str(input_path), "film": film, "paper": paper, "params": params,
                         "limit_preview": True, "interactive_scale": SAMPLE_LONG_EDGE / 2000,
                         "preview_path": str(frame)})
    except RuntimeError as error:
        return None, f"Render failed: {error}"
    rgba = np.frombuffer(frame.read_bytes(), dtype=np.uint8).reshape(reply["height"], reply["width"], 4)
    note = f"Printed from {stocks[film]['name']}" if stock["paper"] else ""
    return png_data_uri(Image.fromarray(rgba[..., :3])), note


def card(stock, info, data, metadata, figures, image, note):
    rows = "".join(f"<tr><th>{html.escape(k)}</th><td>{html.escape(str(v))}</td></tr>" for k, v in [
        ("Manufacturer type", info.get("type")), ("Use", info.get("use")), ("Channel model", info.get("channel_model")),
        ("Antihalation", info.get("antihalation")), ("Densitometer", info.get("densitometer")),
        ("Reference illuminant", info.get("reference_illuminant")),
        ("Grain", json.dumps(stock["grain"])), ("Halation", json.dumps(stock["halation"])),
        ("DIR couplers", json.dumps(stock["dir_couplers"]) if stock["dir_couplers"] else "-"),
        ("Licence", metadata.get("license") or metadata.get("copyright") or "-"),
    ])
    picture = f'<img class="sample" src="{image}" alt="Sample render">' if image else ""
    return f"""<section class="card" id="{stock['id']}">
<h2>{html.escape(stock['name'])} <code>{stock['id']}</code></h2>
<p class="meta">File: <code>vendor/negs/data/profiles/{stock['id']}.json</code></p>
<div class="row">{picture}<img class="plots" src="{figures}" alt="Curves"></div>
<p class="meta">{html.escape(note)}</p>
<table class="params">{rows}</table></section>"""


def main():
    with tempfile.TemporaryDirectory() as scratch:
        call, process = start_helper(scratch)
        stocks = {s["id"]: s for s in call({"command": "catalog"})[1]["profiles"]}
        input_path = make_input(SAMPLE_RAW)[0]
        overview, cards = [], []
        for stock in sorted(stocks.values(), key=lambda s: (source(s) != "Upstream", s["paper"], s["name"])):
            profile = json.loads((DATA / "profiles" / f"{stock['id']}.json").read_text())
            info, data = profile["info"], profile["data"]
            image, note = sample(call, input_path, stock, stocks)
            cards.append(card(stock, info, data, profile.get("metadata", {}), plots(data), image, note))
            overview.append({"Stock": f'<a href="#{stock["id"]}">{html.escape(stock["name"])}</a>',
                             "Source": source(stock), "Kind": kind(stock, info),
                             "B&W": "yes" if stock["bw"] else "",
                             "Checked against upstream": "yes" if stock["id"] in UPSTREAM_PROFILES else "",
                             "Target print": stocks[stock["target_print"]]["name"] if stock["target_print"] else "-",
                             **numbers(stock, data)})
            print(f"{len(cards)}/{len(stocks)} {stock['id']}", flush=True)
        process.stdin.close()
        process.wait()

    head = "".join(f"<th>{k}</th>" for k in overview[0])
    body = "".join("<tr>" + "".join(f"<td>{v}</td>" for v in row.values()) + "</tr>" for row in overview)
    glossary = "".join(f"<tr><td><code>{html.escape(f)}</code></td><td>{s}</td><td>{html.escape(d)}</td></tr>"
                       for f, s, d in GLOSSARY)
    checked = sum(s in UPSTREAM_PROFILES for s in stocks)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Film stock guide</title>
<style>
:root {{ --bg: #fbfbfa; --fg: #1d1d1f; --muted: #6e6e73; --line: #e3e3e0; --card: #fff; }}
@media (prefers-color-scheme: dark) {{ :root {{ --bg: #161617; --fg: #f2f2f2; --muted: #a1a1a6; --line: #333336; --card: #1e1e20; }} }}
body {{ background: var(--bg); color: var(--fg); font: 14px/1.5 -apple-system, system-ui, sans-serif; margin: 0 auto; max-width: 1200px; padding: 24px 16px; }}
table {{ border-collapse: collapse; width: 100%; }} th, td {{ border-bottom: 1px solid var(--line); padding: 4px 8px; text-align: left; vertical-align: top; }}
.scroll {{ overflow-x: auto; }} .overview td {{ white-space: nowrap; }} code {{ font-size: 12px; }}
.card {{ background: var(--card); border: 1px solid var(--line); border-radius: 10px; margin: 20px 0; padding: 16px; }}
.row {{ display: flex; flex-wrap: wrap; gap: 12px; align-items: flex-start; }} .sample {{ max-width: 280px; max-height: 280px; border-radius: 6px; }}
.plots {{ max-width: 100%; flex: 1; min-width: 300px; background: #fff; border-radius: 6px; }}
.meta {{ color: var(--muted); }} .params td {{ font-family: ui-monospace, monospace; font-size: 12px; word-break: break-all; }}
</style></head><body>
<h1>Film stock guide</h1>
<p class="meta">Generated by <code>reference/stock_guide.py</code> from the pinned Negs engine. {len(stocks)} stocks, all shown in Grain Bridge; {checked} are upstream's and checked against it (reference/accuracy).
Every stock runs through the same physics model; a stock is only its data file. Samples use Grain Bridge's settings with auto exposure.</p>
<h2>How a stock is defined</h2><div class="scroll"><table><tr><th>Field</th><th>Stage</th><th>What it does</th></tr>{glossary}</table></div>
<h2>All stocks</h2><div class="scroll"><table class="overview"><tr>{head}</tr>{body}</table></div>
<p class="meta">Peak contrast is the steepest slope of the middle layer's density curve; max density is that layer's highest density.
Grain RMS, halation and sensitivity peaks are per layer (red / green / blue). A layer with a broad, flat sensitivity band
has no sharp peak, so its peak wavelength is only a rough guide (Portra 400's blue layer is flat from 400 to 465 nm).</p>
{''.join(cards)}
</body></html>""")
    print("wrote", OUT)


if __name__ == "__main__":
    main()
