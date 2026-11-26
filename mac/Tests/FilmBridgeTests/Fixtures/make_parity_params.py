"""Dumps the helper params that passed Phase 0d parity, for LookTests to compare against.

Usage: python3 make_parity_params.py   (from this folder; reads helper-8cff4c2/catalog_full.json)
helper_params is copied verbatim from docs/measurements/2026-11-25-phase0-parity.py.
"""

import copy
import json
from pathlib import Path

FORMAT_LONG_EDGE_MM = 36.0
UPSTREAM_COLOUR_SETTINGS = {"spectral_boundary": "upstream", "output_adaptation": "direct"}
LOCKED_EV = 0.75
CASES = {"negative": "kodak_portra_endura", "slide": None, "cine": "kodak_2383"}


def helper_params(defaults, paper, locked_ev, output_space):
    params = copy.deepcopy(defaults)
    params["io"].update({"input_interpretation": {"mode": "manual"}, "input_color_space": "ProPhoto RGB",
                         "input_cctf_decoding": True,
                         "output_color_space": output_space, "output_cctf_encoding": True,
                         "scan_film": paper is None})
    params["camera"].update({"auto_exposure": False, "exposure_compensation_ev": locked_ev,
                             "film_format_mm": FORMAT_LONG_EDGE_MM})
    params["enlarger"]["print_exposure_compensation"] = False
    params["film_render"]["grain"]["active"] = False
    params["film_render"]["glare"]["active"] = False
    params["print_render"]["glare"]["active"] = False
    params["settings"]["use_fast_stats"] = False
    if paper is None:
        params["workflow"]["route"] = "input > film > scan"
    params["settings"].update(UPSTREAM_COLOUR_SETTINGS)
    return params


here = Path(__file__).parent
defaults = json.loads((here / "helper-8cff4c2/catalog_full.json").read_text())["defaults"]
for name, paper in CASES.items():
    out = here / f"parity-params-{name}.json"
    out.write_text(json.dumps(helper_params(defaults, paper, LOCKED_EV, "ProPhoto RGB"), indent=1))
    print("wrote", out.name)
