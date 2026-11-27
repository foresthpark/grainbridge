"""The native app's renders against upstream Python spektrafilm at 28bf883 (plan: feature checklist, parity suite).

Run: uv run --project reference pytest reference/test_parity.py
The helper gets the exact params the Swift app sends (mac/Tests/FilmBridgeTests/Fixtures/parity-params-*.json,
which LookTests checks against Look.swift). Inputs are made from the raws in test_raws/ with rawpy, so the suite
does not depend on Capture One; both engines read the same file, so the decode itself does not matter.
"""

import copy
import json
import subprocess
from pathlib import Path

import colour
import numpy as np
import pytest
import rawpy
import tifffile
from scipy.ndimage import gaussian_filter
from skimage.transform import resize
from spektrafilm import Simulator, digest_params, init_params
from spektrafilm.utils.autoexposure import measure_autoexposure_ev

REPO = Path(__file__).resolve().parent.parent
HELPER = REPO / "vendor/negs/target/release/spektrafilm-native"
DATA = REPO / "vendor/negs/data"
FIXTURES = REPO / "mac/Tests/FilmBridgeTests/Fixtures"
RAWS = ["Canon-eos-r-raw-00004.cr3", "DSCF8527.RAF"]
INPUT_LONG_EDGE = 2000
MEASURE_LONG_EDGE = 256  # upstream's metering copy
CASES = [  # film, paper (None for slides), Swift params fixture
    ("kodak_portra_400", "kodak_portra_endura", "negative"),
    ("kodak_ektar_100", "kodak_portra_endura", "negative"),
    ("kodak_kodachrome_64", None, "slide"),
    ("kodak_vision3_500t", "kodak_2383", "cine"),
]
SPACES = ["sRGB", "ProPhoto RGB"]
SLIDE_HELPER_PAPER = "fujifilm_crystal_archive_typeii"  # what Look.helperPaper sends for slides
# The two engines draw different grain patterns with the same statistics, so the blurred difference is grain
# noise that halves each time the blur doubles (Vision3 500T: 0.66 at 4 px, 0.33 at 8, 0.16 at 16; no mean shift).
GRAIN_BLUR_SIGMA_PX = 8
MAX_MEAN_SHIFT = 0.002  # per channel, encoded RGB


def start_helper(scratch):
    """Starts the helper. Returns call(command) -> (id, result), which raises on an error reply, and the process."""
    process = subprocess.Popen([HELPER, "--data-dir", DATA], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True)
    state = {"id": 0}

    def call(command):
        state["id"] += 1
        process.stdin.write(json.dumps({"id": state["id"], **command}) + "\n")
        process.stdin.flush()
        reply = json.loads(process.stdout.readline())
        if "error" in reply:
            raise RuntimeError(reply["error"])
        return state["id"], reply["result"]

    call.dir = Path(scratch)
    return call, process


@pytest.fixture(scope="session")
def helper(tmp_path_factory):
    if not HELPER.exists():
        pytest.skip("helper not built (just setup-mac)")
    call, process = start_helper(tmp_path_factory.mktemp("helper"))
    yield call
    process.stdin.close()
    process.wait()


@pytest.fixture(scope="session", params=RAWS)
def image(request):
    if not (REPO / "test_raws" / request.param).exists():
        pytest.skip(f"{request.param} not in test_raws/")
    return make_input(request.param)


def make_input(raw_name):
    """A 2000 px ProPhoto (gamma 1.8) 16-bit TIFF made once from the raw, cached next to it."""
    raw_path = REPO / "test_raws" / raw_name
    path = REPO / "test_raws/parity-inputs" / f"{raw_path.stem}.tif"
    if not path.exists():
        with rawpy.imread(str(raw_path)) as raw:
            rgb = raw.postprocess(output_color=rawpy.ColorSpace.ProPhoto, gamma=(1.8, 16), output_bps=16,
                                  no_auto_bright=True, use_camera_wb=True).astype(np.float64) / 65535
        scale = INPUT_LONG_EDGE / max(rgb.shape[:2])
        rgb = resize(rgb, (round(rgb.shape[0] * scale), round(rgb.shape[1] * scale)), anti_aliasing=True)
        path.parent.mkdir(exist_ok=True)
        tifffile.imwrite(path, np.round(np.clip(rgb, 0, 1) * 65535).astype(np.uint16))
    pixels = tifffile.imread(path).astype(np.float64) / 65535
    measure = resize(pixels, [round(s * MEASURE_LONG_EDGE / max(pixels.shape[:2])) for s in pixels.shape[:2]],
                     anti_aliasing=True)
    locked_ev = float(measure_autoexposure_ev(measure, "ProPhoto RGB", True, "center_weighted"))
    return path, pixels, locked_ev


def render_both(helper, image, film, paper, fixture, space, grain):
    path, pixels, locked_ev = image
    app = json.loads((FIXTURES / f"parity-params-{fixture}.json").read_text())
    app["camera"]["exposure_compensation_ev"] = locked_ev
    app["io"]["output_color_space"] = space
    app["film_render"]["grain"]["active"] = grain

    py = init_params(film_profile=film, **({"print_profile": paper} if paper else {}))
    py.io.input_color_space = "ProPhoto RGB"
    py.io.input_cctf_decoding = True
    py.io.output_color_space = space
    py.io.output_cctf_encoding = True
    py.workflow.route = app["workflow"]["route"]
    py.camera.auto_exposure = False
    py.camera.exposure_compensation_ev = locked_ev
    py.camera.film_format_mm = app["camera"]["film_format_mm"]
    py.enlarger.print_exposure_compensation = False
    py.film_render.grain.active = grain
    py.film_render.glare.active = app["film_render"]["glare"]["active"]
    py.print_render.glare.active = app["print_render"]["glare"]["active"]
    py.settings.use_fast_stats = False
    python_rgb = np.clip(Simulator(digest_params(py)).process(pixels), 0, 1)
    python_rgb = np.round(python_rgb * 65535) / 65535  # the saved TIFF's quantisation

    render_id, _ = helper({"command": "render", "input": str(path), "film": film,
                           "paper": paper or SLIDE_HELPER_PAPER, "params": app, "limit_preview": False,
                           "preview_path": str(helper.dir / "frame.rgba")})
    saved = helper.dir / "out.tif"
    helper({"command": "save", "render_id": render_id, "output": str(saved),
            "save_options": {"bit_depth": 16, "color_space": space, "copy_metadata": False, "jpeg_quality": 95}})
    return python_rgb, tifffile.imread(saved).astype(np.float64)[..., :3] / 65535


def delta_e(reference, candidate, space):
    def lab(rgb):
        cs = colour.RGB_COLOURSPACES[space]
        return colour.XYZ_to_Lab(colour.RGB_to_XYZ(rgb, cs, apply_cctf_decoding=True), cs.whitepoint)
    return colour.delta_E(lab(reference), lab(candidate), method="CIE 2000").ravel()


@pytest.mark.parametrize("space", SPACES)
@pytest.mark.parametrize("film,paper,fixture", CASES)
def test_pixels_match_without_grain(helper, image, film, paper, fixture, space):
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, space, grain=False)
    de = delta_e(python_rgb, helper_rgb, space)
    print(f"{image[0].stem} {film} {space}: mean {de.mean():.4f} max {de.max():.3f}")
    assert de.mean() <= 0.05
    assert (de > 0.5).mean() <= 1e-4


@pytest.mark.parametrize("film,paper,fixture", CASES)
def test_grain_matches(helper, image, film, paper, fixture):
    python_rgb, helper_rgb = render_both(helper, image, film, paper, fixture, "sRGB", grain=True)
    blur = lambda rgb: gaussian_filter(rgb, sigma=(GRAIN_BLUR_SIGMA_PX, GRAIN_BLUR_SIGMA_PX, 0))
    blurred_de = delta_e(blur(python_rgb), blur(helper_rgb), "sRGB").mean()
    rms = lambda rgb: np.sqrt(((rgb - blur(rgb)) ** 2).mean(axis=(0, 1)))
    ratio = rms(helper_rgb) / rms(python_rgb)
    print(f"{image[0].stem} {film} grain: blurred mean ΔE {blurred_de:.3f}, RMS ratio {np.round(ratio, 3)}")
    assert blurred_de <= 0.5
    assert np.all(np.abs((helper_rgb - python_rgb).mean(axis=(0, 1))) <= MAX_MEAN_SHIFT)
    assert np.all(np.abs(ratio - 1) <= 0.15)
