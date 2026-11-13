"""Step 2 spike: render one TIFF through spektrafilm from the command line.

Run from the repo root:
    uv run --project worker python scripts/spike_render.py IN.tif OUT.tif \
        --film kodak_portra_400 --paper kodak_portra_endura
"""

import argparse
import resource
import sys
import time
from importlib import resources

import numpy as np
import OpenImageIO as oiio
from spektrafilm import Simulator, digest_params, init_params
from spektrafilm.utils.io import read_image_metadata, write_image_metadata

PHOTOMETRIC_SEPARATED = 5  # TIFF PhotometricInterpretation for CMYK
# Matches output_color_space "ProPhoto RGB" with CCTF encoding (gamma 1.8).
PROPHOTO_ENCODED_ICC = "ellelstone/LargeRGB-elle-V2-g18.icc"


def load_rgb_image(path):
    """Read a TIFF as float64 RGB in [0, 1]. Exit with a clear message on unsupported input."""
    image_input = oiio.ImageInput.open(path)
    if not image_input:
        sys.exit(f"Cannot open {path}")
    try:
        spec = image_input.spec()
        if spec.get_int_attribute("tiff:PhotometricInterpretation", -1) == PHOTOMETRIC_SEPARATED:
            sys.exit("CMYK input is not supported. Export RGB from Capture One.")
        if spec.nchannels < 3:
            sys.exit(f"Input has {spec.nchannels} channel(s). Expected RGB.")
        if spec.format == oiio.TypeDesc("uint8"):
            sys.exit("8-bit input is not supported. Export 16-bit from Capture One.")
        if spec.nchannels > 3:
            print(f"warning: dropping {spec.nchannels - 3} extra channel(s) (alpha)", file=sys.stderr)

        icc_profile = spec.getattribute("ICCProfile")
        print(f"input: {spec.width}x{spec.height}, {spec.format}, ICC embedded: {icc_profile is not None}")

        pixels = np.asarray(image_input.read_image(spec.format)).reshape(spec.height, spec.width, spec.nchannels)
    finally:
        image_input.close()

    pixels = pixels[:, :, :3].astype(np.float64)
    if spec.format == oiio.TypeDesc("uint16"):
        pixels /= 65535.0
    return pixels


def write_uncompressed_tiff_16bit(path, image):
    """Upstream's saver always compresses, so write our own uncompressed 16-bit TIFF with ICC."""
    height, width, channels = image.shape
    spec = oiio.ImageSpec(width, height, channels, oiio.TypeDesc("uint16"))
    spec.attribute("Compression", "none")

    icc_bytes = resources.files("spektrafilm.data.icc").joinpath(*PROPHOTO_ENCODED_ICC.split("/")).read_bytes()
    icc_array = np.frombuffer(icc_bytes, dtype=np.uint8)
    spec.attribute("ICCProfile", oiio.TypeDesc(f"uint8[{icc_array.size}]"), icc_array)

    pixels = (np.clip(image, 0, 1) * 65535.0).astype(np.uint16)
    image_output = oiio.ImageOutput.create(path)
    if not image_output:
        sys.exit(f"Cannot create {path}")
    try:
        image_output.open(path, spec)
        image_output.write_image(pixels)
    finally:
        image_output.close()


def peak_rss_mb():
    # macOS reports bytes, Linux reports kilobytes.
    divisor = 1024 * 1024 if sys.platform == "darwin" else 1024
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / divisor


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("input")
    parser.add_argument("output")
    parser.add_argument("--film", default="kodak_portra_400")
    parser.add_argument("--paper", default="kodak_portra_endura")
    parser.add_argument("--ev", type=float, default=0.0, help="exposure compensation in EV")
    parser.add_argument("--linear-input", action="store_true", help="input is linear light (upstream test image), not a Capture One export")
    args = parser.parse_args()

    started = time.perf_counter()
    image = load_rgb_image(args.input)
    load_seconds = time.perf_counter() - started

    params = init_params(film_profile=args.film, print_profile=args.paper)
    params.io.input_color_space = "ProPhoto RGB"
    # Capture One ProPhoto exports are gamma 1.8 encoded (Step 3); upstream's test image is linear.
    params.io.input_cctf_decoding = not args.linear_input
    params.io.output_color_space = "ProPhoto RGB"
    params.io.output_cctf_encoding = True
    params.camera.auto_exposure = False  # exposure is locked by the worker (Step 8)
    params.camera.exposure_compensation_ev = args.ev
    params.settings.use_enlarger_lut = True
    params.settings.use_scanner_lut = True
    params.settings.use_fast_stats = False  # HANDOFF 6f: fast stats makes grain non-repeatable

    simulator = Simulator(digest_params(params))
    started = time.perf_counter()
    result = simulator.process(image)
    render_seconds = time.perf_counter() - started

    started = time.perf_counter()
    write_uncompressed_tiff_16bit(args.output, result)
    write_image_metadata(
        args.output,
        read_image_metadata(args.input),
        saving_color_space="ProPhoto RGB",
        saving_cctf_encoding=True,
    )
    write_seconds = time.perf_counter() - started

    print(f"load {load_seconds:.2f}s  render {render_seconds:.2f}s  write {write_seconds:.2f}s  peak RSS {peak_rss_mb():.0f} MB")
    simulator.print_timings()


if __name__ == "__main__":
    main()
