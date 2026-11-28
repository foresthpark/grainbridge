"""Finds the stage where the helper and upstream part ways, for a case the accuracy suite flagged.

The helper has no stage taps, so this renders the case on both engines again with one stage switched off at a time
through public params, and names the switch that removes most of the difference.

Run: just accuracy-triage kodak_portra_400 [--paper kodak_portra_endura] [--input Canon-eos-r-raw-00004.cr3|chart]
     [--space sRGB] [--helper-only film_render.halation.halation_amount=3]
--helper-only changes the helper side only, to check that triage finds a known break.
"""

import argparse
import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from chart import make_chart  # noqa: E402
from helpers import delta_e, load_input, make_input, render_both, start_helper  # noqa: E402

# (both engines, helper only): upstream skips the print by its route; the helper also needs io.scan_film.
SWITCHES = {
    "halation and scatter": ({"film_render.halation.active": False}, {}),
    "DIR couplers": ({"film_render.dir_couplers.active": False}, {}),
    "print step": ({"workflow.route": "input > film > scan"}, {"io.scan_film": True}),
}
EXPLAINED_SHARE = 0.5  # a switch that removes at least half the difference names the stage


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("film")
    parser.add_argument("--paper", help="omit for slides")
    parser.add_argument("--input", default="Canon-eos-r-raw-00004.cr3", help="a raw in test_raws/, or 'chart'")
    parser.add_argument("--space", default="sRGB")
    parser.add_argument("--helper-only", action="append", default=[], metavar="PATH=JSON")
    args = parser.parse_args()
    broken = {path: json.loads(value) for path, value in (item.split("=", 1) for item in args.helper_only)}
    image = load_input(make_chart()[0]) if args.input == "chart" else make_input(args.input)
    fixture = "negative" if args.paper else "slide"

    with tempfile.TemporaryDirectory() as scratch:
        helper, process = start_helper(scratch)

        def difference(both=None, helper_only=None):
            python_rgb, helper_rgb = render_both(helper, image, args.film, args.paper, fixture, args.space, grain=False,
                                                 overrides=both, helper_only={**broken, **(helper_only or {})})
            return delta_e(python_rgb, helper_rgb, args.space).mean()

        start = difference()
        print(f"{args.film}/{args.paper} on {Path(image[0]).stem}, {args.space}: mean ΔE00 {start:.4f}")
        results = {}
        for name, (both, helper_only) in SWITCHES.items():
            if name == "print step" and not args.paper:
                continue
            results[name] = difference(both, helper_only)
            print(f"  {name} off: {results[name]:.4f}")
        process.stdin.close()
        process.wait()

    stage, left = min(results.items(), key=lambda item: item[1])
    if start > 0 and (start - left) / start >= EXPLAINED_SHARE:
        print(f"diverges in: {stage} (switching it off removes {(start - left) / start:.0%} of the difference)")
    else:
        print("diverges in: no single switch explains it (look at the input, colour conversion or development)")


if __name__ == "__main__":
    main()
