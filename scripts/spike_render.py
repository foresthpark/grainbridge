"""Render one TIFF through spektrafilm from the command line, without the worker's socket.

Run from the repo root:
    uv run --project worker python scripts/spike_render.py IN.tif OUT.tif \
        --film kodak_portra_400 --paper kodak_portra_endura [--ev 0.5] [--linear-input]
"""

import argparse
import time

from sfworker.engine import RESULT_OUTPUT_SPACE
from sfworker.imageio import load_rgb_image, peak_rss_mb, write_result_tiff
from sfworker.looks import look_to_params, validate_look
from spektrafilm import Simulator, digest_params
from spektrafilm.utils.autoexposure import measure_autoexposure_ev


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("input")
    parser.add_argument("output")
    parser.add_argument("--film", default="kodak_portra_400")
    parser.add_argument("--paper", default="kodak_portra_endura")
    parser.add_argument("--ev", type=float, default=0.0, help="exposure offset on top of the measured EV")
    parser.add_argument("--linear-input", action="store_true", help="input is linear light, not a Capture One export")
    args = parser.parse_args()

    started = time.perf_counter()
    image = load_rgb_image(args.input)
    load_seconds = time.perf_counter() - started

    locked_ev = float(measure_autoexposure_ev(image[::8, ::8], "ProPhoto RGB", not args.linear_input))
    look = validate_look({"film": args.film, "paper": args.paper, "exposure_ev": args.ev})
    params = look_to_params(look, locked_ev=locked_ev, crop_fraction=1.0,
                            input_is_linear=args.linear_input, output_space=RESULT_OUTPUT_SPACE)
    simulator = Simulator(digest_params(params))
    started = time.perf_counter()
    result = simulator.process(image)
    render_seconds = time.perf_counter() - started

    started = time.perf_counter()
    write_result_tiff(args.output, result, args.input)
    write_seconds = time.perf_counter() - started

    print(f"locked EV {locked_ev:.2f}  load {load_seconds:.2f}s  render {render_seconds:.2f}s  write {write_seconds:.2f}s  peak RSS {peak_rss_mb():.0f} MB")
    simulator.print_timings()


if __name__ == "__main__":
    main()
