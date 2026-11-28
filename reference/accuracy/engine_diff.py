"""Compares two helper builds pixel for pixel, for a pin bump of vendor/negs.

Each build runs with its own data folder and its own catalog defaults, with the app's params on top
(helpers.fixture_params). Every film either build ships, on its default paper (Catalog.defaultPaper), on both raws
and the chart, sRGB, no grain.
Writes docs/measurements/<date>-engine-diff.md. `just accuracy-engine-diff` also runs the gated suite on the new build,
which scores it against upstream and against the accepted baseline.

Run: just accuracy-engine-diff OLD_HELPER OLD_DATA NEW_HELPER NEW_DATA
"""

import argparse
import datetime
import sys
import tempfile
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from chart import make_chart  # noqa: E402
from helpers import RAWS, REPO, default_paper, delta_e, fixture_for, helper_render, load_input, make_input, sha256, \
    start_helper  # noqa: E402

def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("old_helper", "old_data", "new_helper", "new_data"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    images = {Path(raw).stem: make_input(raw) for raw in RAWS} | {"chart": load_input(make_chart()[0])}
    rows = []
    with tempfile.TemporaryDirectory() as old_dir, tempfile.TemporaryDirectory() as new_dir:
        old, old_process = start_helper(old_dir, args.old_helper, args.old_data)
        new, new_process = start_helper(new_dir, args.new_helper, args.new_data)
        catalogs = [{s["id"]: s for s in helper({"command": "catalog"})[1]["profiles"]} for helper in (old, new)]
        films = sorted({stock_id for catalog in catalogs for stock_id, stock in catalog.items() if not stock["paper"]})
        for film in films:
            if any(film not in catalog for catalog in catalogs):
                rows.append((film, "-", None, None, "only in the " + ("new" if film in catalogs[1] else "old") + " build"))
                continue
            stock = catalogs[1][film]
            paper = default_paper(catalogs[1], stock)
            note = "" if default_paper(catalogs[0], catalogs[0][film]) == paper else "default paper changed"
            for name, image in images.items():
                de = delta_e(helper_render(old, image, film, paper, fixture_for(stock)),
                             helper_render(new, image, film, paper, fixture_for(stock)), "sRGB")
                rows.append((film, name, de.mean(), de.max(), note))
                print(f"{film} {name}: mean ΔE00 {de.mean():.4f} max {de.max():.3f} {note}", flush=True)
        for process in (old_process, new_process):
            process.stdin.close()
            process.wait()

    measured = [row for row in rows if row[2] is not None]
    stamp = datetime.date.today().isoformat()
    lines = [f"# Engine diff {stamp}", "",
             f"Old: `{args.old_helper}` (build {sha256(args.old_helper.read_bytes())[:12]}), data `{args.old_data}`.",
             f"New: `{args.new_helper}` (build {sha256(args.new_helper.read_bytes())[:12]}), data `{args.new_data}`.", "",
             f"{len(measured)} renders, sRGB, no grain. Mean ΔE00 old vs new: median "
             f"{np.median([r[2] for r in measured]):.4f}, largest {max(r[2] for r in measured):.4f}. "
             "This is the size of a look change a re-edit would see; the gated suite says which build is closer to upstream.",
             "", "| Film | Input | Mean ΔE00 | Max ΔE00 | Note |", "| --- | --- | --- | --- | --- |"]
    lines += [f"| {film} | {name} | {'-' if mean is None else f'{mean:.4f}'} | {'-' if peak is None else f'{peak:.3f}'} "
              f"| {note} |" for film, name, mean, peak, note in rows]
    out = REPO / "docs/measurements" / f"{stamp}-engine-diff.md"
    out.write_text("\n".join(lines) + "\n")
    print(f"wrote {out.relative_to(REPO)}")


if __name__ == "__main__":
    main()
