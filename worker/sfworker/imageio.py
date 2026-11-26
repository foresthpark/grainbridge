"""Read Capture One TIFF exports and write previews and results."""

import resource
import sys
from importlib import resources

import colour
import numpy as np
import OpenImageIO as oiio
from skimage.transform import resize
from spektrafilm.utils.io import read_image_metadata, write_image_metadata

PHOTOMETRIC_SEPARATED = 5  # TIFF PhotometricInterpretation for CMYK
# Matches output_color_space "ProPhoto RGB" with CCTF encoding (gamma 1.8).
PROPHOTO_ENCODED_ICC = "ellelstone/LargeRGB-elle-V2-g18.icc"


class UnsupportedImage(Exception):
    pass


def load_rgb_image(path):
    """Read a TIFF as float64 RGB in [0, 1]. Raise UnsupportedImage with a user-facing message."""
    image_input = oiio.ImageInput.open(path)
    if not image_input:
        raise UnsupportedImage(f"Cannot open {path}")
    try:
        spec = image_input.spec()
        if spec.get_int_attribute("tiff:PhotometricInterpretation", -1) == PHOTOMETRIC_SEPARATED:
            raise UnsupportedImage("CMYK input is not supported. Export RGB from Capture One.")
        if spec.nchannels < 3:
            raise UnsupportedImage(f"Input has {spec.nchannels} channel(s). Expected RGB.")
        if spec.format == oiio.TypeDesc("uint8"):
            raise UnsupportedImage("8-bit input is not supported. Export 16-bit from Capture One.")
        pixels = np.asarray(image_input.read_image(spec.format)).reshape(spec.height, spec.width, spec.nchannels)
    finally:
        image_input.close()

    pixels = pixels[:, :, :3].astype(np.float64)  # drops alpha
    if spec.format == oiio.TypeDesc("uint16"):
        pixels /= 65535.0
    return pixels


def downscale_to_long_edge(image, long_edge):
    scale = long_edge / max(image.shape[:2])
    if scale >= 1:
        return image
    size = (round(image.shape[0] * scale), round(image.shape[1] * scale))
    return resize(image, size, anti_aliasing=True)


def prophoto_to_srgb(pixels, input_is_linear, exposure_ev):
    """Display version of the unprocessed image, for before/after. Applies the locked exposure."""
    return np.clip(colour.RGB_to_RGB(
        pixels * 2.0 ** exposure_ev, "ProPhoto RGB", "sRGB",
        apply_cctf_decoding=not input_is_linear, apply_cctf_encoding=True,
    ), 0, 1)


def write_preview_png(path, image):
    """8-bit sRGB PNG for the UI. Untagged PNG is read as sRGB."""
    pixels = (np.clip(image, 0, 1) * 255.0 + 0.5).astype(np.uint8)
    height, width, channels = pixels.shape
    _write(path, oiio.ImageSpec(width, height, channels, oiio.TypeDesc("uint8")), pixels)


def write_result_tiff(path, image, source_path):
    """Uncompressed 16-bit ProPhoto TIFF with ICC (upstream's saver always compresses)."""
    height, width, channels = image.shape
    spec = oiio.ImageSpec(width, height, channels, oiio.TypeDesc("uint16"))
    spec.attribute("Compression", "none")
    icc_bytes = resources.files("spektrafilm.data.icc").joinpath(*PROPHOTO_ENCODED_ICC.split("/")).read_bytes()
    icc_array = np.frombuffer(icc_bytes, dtype=np.uint8)
    spec.attribute("ICCProfile", oiio.TypeDesc(f"uint8[{icc_array.size}]"), icc_array)
    _write(path, spec, (np.clip(image, 0, 1) * 65535.0).astype(np.uint16))
    write_image_metadata(
        path,
        read_image_metadata(source_path),
        saving_color_space="ProPhoto RGB",
        saving_cctf_encoding=True,
    )


def peak_rss_mb():
    divisor = 1024 * 1024 if sys.platform == "darwin" else 1024  # macOS reports bytes
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / divisor


def _write(path, spec, pixels):
    image_output = oiio.ImageOutput.create(path)
    if not image_output:
        raise OSError(f"Cannot create {path}")
    try:
        image_output.open(path, spec)
        image_output.write_image(pixels)
    finally:
        image_output.close()
