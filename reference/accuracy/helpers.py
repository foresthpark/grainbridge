"""Shared pieces of the accuracy suite: the helper process, test inputs, and both engines' renders.

The helper gets the exact params the Swift app sends (mac/Tests/GrainBridgeTests/Fixtures/parity-params-*.json,
which LookTests checks against Look.swift). Inputs are made from the raws in test_raws/ with rawpy, so the suite
does not depend on Capture One; both engines read the same file, so the decode itself does not matter.
"""

import dataclasses
import functools
import hashlib
import json
import os
import subprocess
import tempfile
from pathlib import Path

import colour
import numpy as np
import rawpy
import spektrafilm
import tifffile
from skimage.transform import resize
from spektrafilm import Simulator, digest_params, init_params
from spektrafilm.utils.autoexposure import measure_autoexposure_ev

REPO = Path(__file__).resolve().parents[2]
# The helper build under test; `just accuracy-engine-diff` points these at a candidate build and its data.
HELPER = Path(os.environ.get("GRAINBRIDGE_HELPER", REPO / "vendor/negs/target/release/spektrafilm-native"))
DATA = Path(os.environ.get("GRAINBRIDGE_DATA", REPO / "vendor/negs/data"))
FIXTURES = REPO / "mac/Tests/GrainBridgeTests/Fixtures"
LOCKFILE = REPO / "reference/uv.lock"
INPUTS = REPO / "test_raws/parity-inputs"
REFERENCE_CACHE = REPO / "test_raws/parity-cache"
RAWS = ["Canon-eos-r-raw-00004.cr3", "DSCF8527.RAF"]
INPUT_LONG_EDGE = 2000
MEASURE_LONG_EDGE = 256  # upstream's metering copy
# Bump when the cached file format changes, so old files are not reused (decoded inputs are keyed by decode_recipe).
CACHE_FORMAT = 1
CASES = [  # film, paper (None for slides), Swift params fixture
    ("kodak_portra_400", "kodak_portra_endura", "negative"),
    ("kodak_ektar_100", "kodak_portra_endura", "negative"),
    ("kodak_kodachrome_64", None, "slide"),
    ("kodak_vision3_500t", "kodak_2383", "cine"),
]
SPACES = ["sRGB", "ProPhoto RGB"]
SLIDE_HELPER_PAPER = "fujifilm_crystal_archive_typeii"  # what Look.helperPaper sends for slides
# Profiles upstream ships at the pin: only these can be compared with upstream.
UPSTREAM_PROFILES = {path.stem for path in (Path(spektrafilm.__file__).parent / "data/profiles").glob("*.json")}


def decode_recipe(long_edge):
    return f"rawpy ProPhoto gamma 1.8 16-bit camera WB no auto bright, {long_edge} px anti-aliased"


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def start_helper(scratch, helper=None, data=None):
    """Starts the helper. Returns call(command) -> (id, result), which raises on an error reply, and the process.
    call.defaults holds the helper's own complete params; call.backends every backend a reply named."""
    process = subprocess.Popen([helper or HELPER, "--data-dir", data or DATA], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True)
    state = {"id": 0}

    def call(command):
        state["id"] += 1
        process.stdin.write(json.dumps({"id": state["id"], **command}) + "\n")
        process.stdin.flush()
        reply = json.loads(process.stdout.readline())
        if "error" in reply:
            raise RuntimeError(reply["error"])
        if "backend" in reply["result"]:
            call.backends.add(reply["result"]["backend"])
        return state["id"], reply["result"]

    call.dir = Path(scratch)
    call.backends = set()
    call.defaults = call({"command": "catalog"})[1]["defaults"]
    return call, process


def set_path(target, path, value):
    """Sets a dotted path in a params dict or in upstream's params object (tuples stay tuples). Upstream's frozen
    dataclasses (for example `film_render.chemistry`) are replaced with an updated copy."""
    _set(target, path.split("."), value)


def _set(target, keys, value):
    key, rest = keys[0], keys[1:]
    if isinstance(target, dict):
        target[key] = _set(target[key], rest, value) if rest else value
        return target
    current = getattr(target, key)
    new = _set(current, rest, value) if rest else (tuple(value) if isinstance(current, tuple) else value)
    try:
        setattr(target, key, new)
        return target
    except dataclasses.FrozenInstanceError:
        return dataclasses.replace(target, **{key: new})


def fixture_params(helper, name):
    """The Swift app's params for a fixture, rebuilt on the running helper's own defaults: the fields the fixture
    changes from the defaults it was made with (helper 8cff4c2) go on top of this helper's defaults."""
    fixture = json.loads((FIXTURES / f"parity-params-{name}.json").read_text())
    made_with = json.loads((FIXTURES / "helper-8cff4c2/catalog_full.json").read_text())["defaults"]
    params = json.loads(json.dumps(helper.defaults))
    for path, value in _overrides(fixture, made_with).items():
        set_path(params, path, value)
    return params


def _overrides(fixture, defaults, prefix=""):
    """Dotted paths where the fixture differs from the defaults. An object with other keys is replaced whole, as
    Look.params does (for example `io.input_interpretation` = {"mode": "manual"})."""
    if isinstance(fixture, dict) and isinstance(defaults, dict) and fixture.keys() == defaults.keys():
        return {path: value for key in fixture
                for path, value in _overrides(fixture[key], defaults[key], f"{prefix}{key}.").items()}
    return {} if fixture == defaults else {prefix[:-1]: fixture}


def make_input(raw_name, long_edge=INPUT_LONG_EDGE):
    """A ProPhoto (gamma 1.8) 16-bit TIFF made once from the raw, cached under the raw's and recipe's hash."""
    raw_path = REPO / "test_raws" / raw_name
    key = sha256(raw_path.read_bytes() + decode_recipe(long_edge).encode())[:12]
    path = INPUTS / f"{raw_path.stem}-{key}.tif"
    if not path.exists():
        with rawpy.imread(str(raw_path)) as raw:
            rgb = raw.postprocess(output_color=rawpy.ColorSpace.ProPhoto, gamma=(1.8, 16), output_bps=16,
                                  no_auto_bright=True, use_camera_wb=True).astype(np.float64) / 65535
        scale = long_edge / max(rgb.shape[:2])
        rgb = resize(rgb, (round(rgb.shape[0] * scale), round(rgb.shape[1] * scale)), anti_aliasing=True)
        path.parent.mkdir(exist_ok=True)
        tifffile.imwrite(path, np.round(np.clip(rgb, 0, 1) * 65535).astype(np.uint16))
    return load_input(path)


def load_input(path):
    """(path, pixels, locked EV): the EV both engines share, from upstream's metering of a 256 px copy."""
    pixels = tifffile.imread(path).astype(np.float64) / 65535
    measure = resize(pixels, [round(s * MEASURE_LONG_EDGE / max(pixels.shape[:2])) for s in pixels.shape[:2]],
                     anti_aliasing=True)
    locked_ev = float(measure_autoexposure_ev(measure, "ProPhoto RGB", True, "center_weighted"))
    return path, pixels, locked_ev


def _params_key(params) -> str:
    """A stable text form of upstream's params: arrays by content hash, everything else by value."""
    def encode(value):
        if isinstance(value, np.ndarray):
            return sha256(np.ascontiguousarray(value).tobytes()) + str(value.dtype) + str(value.shape)
        if isinstance(value, (np.floating, np.integer, np.bool_)):
            return value.item()
        raise TypeError(f"cannot key {type(value).__name__}")  # a repr could hold a memory address
    return json.dumps(dataclasses.asdict(params), default=encode, sort_keys=True)


def reference_key(input_path: Path, params) -> str:
    """Everything that decides upstream's pixels: input bytes, final params, upstream and package pins, file format."""
    parts = [sha256(Path(input_path).read_bytes()), _params_key(params), sha256(LOCKFILE.read_bytes()), str(CACHE_FORMAT)]
    return sha256("\n".join(parts).encode())


def python_render(input_path, pixels, params, refresh=False):
    """Upstream's render quantised like a saved 16-bit TIFF, from the cache when the key matches."""
    path = REFERENCE_CACHE / f"{reference_key(input_path, params)}.tif"
    if path.exists() and not refresh:
        python_render.hits += 1
        return tifffile.imread(path).astype(np.float64) / 65535
    python_render.misses += 1
    rgb = np.clip(Simulator(digest_params(params)).process(pixels), 0, 1)
    codes = np.round(rgb * 65535).astype(np.uint16)
    path.parent.mkdir(exist_ok=True)
    tifffile.imwrite(path, codes)
    return codes.astype(np.float64) / 65535


python_render.hits = 0
python_render.misses = 0


@functools.cache
def catalog_profiles():
    """The helper's catalog, read once when tests are collected so they can be parametrized by it ([] without a
    helper; the gated run then fails on the missing helper)."""
    if not HELPER.exists():
        return []
    with tempfile.TemporaryDirectory() as scratch:
        call, process = start_helper(scratch)
        profiles = call({"command": "catalog"})[1]["profiles"]
        process.stdin.close()
        process.wait()
    return profiles


def source(stock):
    """Who made a profile, as Catalog.swift's StockSource."""
    return "negs" if stock["negs_built"] else "fotufilm" if stock["fotufilm"] else "upstream"


def default_paper(profiles, stock):
    """Catalog.defaultPaper: none for slides, else the target print, else a paper of the film's kind, cine first."""
    if stock["positive"]:
        return None
    if stock["target_print"]:
        return stock["target_print"]
    kind = [p for p in profiles.values() if p["paper"] and p["bw"] == stock["bw"]]
    return next((p["id"] for p in kind if p["cine_print"]), kind[0]["id"])


def fixture_for(stock):
    """The Swift params fixture for a film from the helper's catalog (negative and cine fixtures are identical)."""
    return "slide" if stock["positive"] else "negative"


def render_both(helper, image, film, paper, fixture, space, grain, refresh=False, ev_offset=0.0, film_format_mm=None,
                overrides=None, helper_only=None, python_only=None):
    """(upstream, helper) renders. `overrides` (dotted path: value) go to both engines, `helper_only` to the helper,
    `python_only` to upstream (where a field's path differs, e.g. upstream's `film_render.chemistry.development_time`
    against the helper's `film_render.development_time`)."""
    path, pixels, locked_ev = image
    app = fixture_params(helper, fixture)
    app["camera"]["exposure_compensation_ev"] = locked_ev + ev_offset
    if film_format_mm is not None:
        app["camera"]["film_format_mm"] = film_format_mm
    app["io"]["output_color_space"] = space
    app["film_render"]["grain"]["active"] = grain

    py = init_params(film_profile=film, **({"print_profile": paper} if paper else {}))
    py.io.input_color_space = "ProPhoto RGB"
    py.io.input_cctf_decoding = True
    py.io.output_color_space = space
    py.io.output_cctf_encoding = True
    py.workflow.route = app["workflow"]["route"]
    py.camera.auto_exposure = False
    py.camera.exposure_compensation_ev = app["camera"]["exposure_compensation_ev"]
    py.camera.film_format_mm = app["camera"]["film_format_mm"]
    py.enlarger.print_exposure_compensation = False
    py.film_render.grain.active = grain
    py.film_render.glare.active = app["film_render"]["glare"]["active"]
    py.print_render.glare.active = app["print_render"]["glare"]["active"]
    py.settings.use_fast_stats = False
    for field, value in (overrides or {}).items():
        set_path(py, field, value)
        set_path(app, field, value)
    for field, value in (helper_only or {}).items():
        set_path(app, field, value)
    for field, value in (python_only or {}).items():
        set_path(py, field, value)
    python_rgb = python_render(path, pixels, py, refresh)

    render_id, _ = helper({"command": "render", "input": str(path), "film": film,
                           "paper": paper or SLIDE_HELPER_PAPER, "params": app, "limit_preview": False,
                           "preview_path": str(helper.dir / "frame.rgba")})
    saved = helper.dir / "out.tif"
    helper({"command": "save", "render_id": render_id, "output": str(saved),
            "save_options": {"bit_depth": 16, "color_space": space, "copy_metadata": False, "jpeg_quality": 95}})
    return python_rgb, tifffile.imread(saved).astype(np.float64)[..., :3] / 65535


def helper_render(helper, image, film, paper, fixture, space="sRGB", overrides=None):
    """The helper alone, with the app's params at the image's locked EV, no grain, saved as 16-bit like Apply.
    `overrides` (dotted path: value) go on top, as Look.overrides does."""
    path, _, locked_ev = image
    params = fixture_params(helper, fixture)
    for field, value in (overrides or {}).items():
        set_path(params, field, value)
    params["camera"]["exposure_compensation_ev"] = locked_ev
    params["io"]["output_color_space"] = space
    params["film_render"]["grain"]["active"] = False
    render_id, _ = helper({"command": "render", "input": str(path), "film": film, "paper": paper or SLIDE_HELPER_PAPER,
                           "params": params, "limit_preview": False, "preview_path": str(helper.dir / "frame.rgba")})
    saved = helper.dir / "out.tif"
    helper({"command": "save", "render_id": render_id, "output": str(saved),
            "save_options": {"bit_depth": 16, "color_space": space, "copy_metadata": False, "jpeg_quality": 95}})
    return tifffile.imread(saved).astype(np.float64)[..., :3] / 65535


def delta_e(reference, candidate, space):
    def lab(rgb):
        cs = colour.RGB_COLOURSPACES[space]
        return colour.XYZ_to_Lab(colour.RGB_to_XYZ(rgb, cs, apply_cctf_decoding=True), cs.whitepoint)
    return colour.delta_E(lab(reference), lab(candidate), method="CIE 2000").ravel()
