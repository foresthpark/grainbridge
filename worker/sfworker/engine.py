"""Holds the open images and one upstream Simulator. Not thread safe: the server runs one job at a time."""

import itertools

from spektrafilm import Simulator, digest_params
from spektrafilm.utils.autoexposure import measure_autoexposure_ev

from sfworker.imageio import (
    downscale_to_long_edge,
    load_rgb_image,
    peak_rss_mb,
    prophoto_to_srgb,
    write_preview_png,
    write_result_tiff,
)
from sfworker.looks import DEFAULT_METERING, METERING_METHODS, look_to_params, validate_look, validate_metering

AUTO_EXPOSURE_MEASURE_LONG_EDGE = 256
PREVIEW_OUTPUT_SPACE = "sRGB"
RESULT_OUTPUT_SPACE = "ProPhoto RGB"


class OpenImage:
    def __init__(self, path, pixels, input_is_linear):
        self.path = path
        self.pixels = pixels
        self.input_is_linear = input_is_linear
        self._measure_copy = downscale_to_long_edge(pixels, AUTO_EXPOSURE_MEASURE_LONG_EDGE)
        self._locked_ev_by_metering = {}
        self.locked_ev = self.locked_ev_for(DEFAULT_METERING)

    def locked_ev_for(self, metering):
        """Measured once per metering method and then locked, so every render of this image uses the same EV."""
        if metering not in self._locked_ev_by_metering:
            self._locked_ev_by_metering[metering] = float(measure_autoexposure_ev(
                self._measure_copy, "ProPhoto RGB", not self.input_is_linear, METERING_METHODS[metering]))
        return self._locked_ev_by_metering[metering]


class Engine:
    def __init__(self):
        self._images = {}
        self._ids = itertools.count(1)
        # ponytail: always update_params; soft_update and stage caching come after the MVP
        self._simulator = None

    def open_image(self, path, input_is_linear=False):
        pixels = load_rgb_image(path)
        image_id = str(next(self._ids))
        image = OpenImage(path, pixels, input_is_linear)
        self._images[image_id] = image
        height, width = pixels.shape[:2]
        return {"image": image_id, "width": width, "height": height, "locked_ev": image.locked_ev}

    def close_image(self, image_id):
        self._images.pop(image_id, None)

    def render(self, image_id, look, mode, out_path, long_edge=None, crop_fraction=1.0):
        """mode "preview": 8-bit sRGB PNG, optionally downscaled. mode "full": 16-bit ProPhoto TIFF.
        mode "original": the unprocessed image as an sRGB PNG with the locked exposure, for before/after."""
        image = self._images.get(image_id)
        if image is None:
            raise KeyError(f"Unknown image {image_id}")
        if mode == "original":
            pixels = downscale_to_long_edge(image.pixels, long_edge) if long_edge else image.pixels
            locked_ev = image.locked_ev_for(validate_metering(look))
            write_preview_png(out_path, prophoto_to_srgb(pixels, image.input_is_linear, locked_ev))
            return {"output": out_path}
        if mode not in ("preview", "full"):
            raise ValueError(f"Unknown render mode: {mode}")
        look = validate_look(look)
        output_space = PREVIEW_OUTPUT_SPACE if mode == "preview" else RESULT_OUTPUT_SPACE
        params = look_to_params(
            look,
            locked_ev=image.locked_ev_for(look["metering"]),
            crop_fraction=crop_fraction,
            input_is_linear=image.input_is_linear,
            output_space=output_space,
        )
        digested = digest_params(params)
        if self._simulator is None:
            self._simulator = Simulator(digested)
        else:
            self._simulator.update_params(digested)

        pixels = downscale_to_long_edge(image.pixels, long_edge) if long_edge else image.pixels
        result = self._simulator.process(pixels)
        if mode == "preview":
            write_preview_png(out_path, result)
        else:
            write_result_tiff(out_path, result, image.path)
        return {
            "output": out_path,
            "timings_ms": {name: round(seconds * 1000) for name, seconds in self._simulator.get_timings().items()},
            "total_ms": round(self._simulator.get_total_elapsed_time() * 1000),
            "rss_mb": round(peak_rss_mb()),
        }

