"""The app's locked EV against upstream's own auto exposure (Phase 0e: the app locks the helper's in-pipeline metering).

For each metering method the helper meters exactly as BridgeModel.lockExposure asks it to (auto exposure on, a
1000 px draft through `interactive_scale`), then renders at that EV with auto exposure off, as Apply does. Upstream
renders the same film with its auto exposure on. Upstream keeps its EV internal, so the two are compared by pixels.
"""


import numpy as np
import pytest
import tifffile
from spektrafilm import init_params

from helpers import CASES, SLIDE_HELPER_PAPER, delta_e, fixture_params, python_render

METHODS = ["center_weighted", "average", "highlight_weighted"]  # Look.Metering.upstreamMethod
DRAG_LONG_EDGE = 1000  # BridgeModel.dragLongEdge, the size the app meters at


def app_params(helper, fixture, **camera):
    params = fixture_params(helper, fixture)
    params["io"]["output_color_space"] = "sRGB"
    params["camera"].update(camera)
    return params


def locked_ev(helper, path, film, paper, fixture, method):
    """The EV the app locks: BridgeModel.open's capped preview size, then lockExposure's draft render."""
    render = {"command": "render", "input": str(path), "film": film, "paper": paper or SLIDE_HELPER_PAPER,
              "limit_preview": True, "preview_path": str(helper.dir / "meter.rgba")}
    _, original = helper({"command": "original", "input": str(path), "params": app_params(helper, fixture),
                          "limit_preview": True, "preview_path": str(helper.dir / "original.rgba")})
    preview_long_edge = max(original["width"], original["height"])
    params = app_params(helper, fixture, auto_exposure=True, auto_exposure_method=method, exposure_compensation_ev=0.0)
    _, draft = helper({**render, "params": params, "interactive_scale": DRAG_LONG_EDGE / preview_long_edge})
    _, full = helper({**render, "params": params, "limit_preview": False})
    return draft["film_histogram"]["ev"], full["film_histogram"]["ev"]


@pytest.mark.parametrize("method", METHODS)
@pytest.mark.parametrize("film,paper,fixture", CASES)
def test_locked_ev_reproduces_upstream_auto_exposure(helper, image, film, paper, fixture, method, refresh, record):
    path, pixels, _ = image
    draft_ev, full_ev = locked_ev(helper, path, film, paper, fixture, method)

    render_id, _ = helper({"command": "render", "input": str(path), "film": film, "paper": paper or SLIDE_HELPER_PAPER,
                           "params": app_params(helper, fixture, auto_exposure=False, exposure_compensation_ev=draft_ev),
                           "limit_preview": False, "preview_path": str(helper.dir / "frame.rgba")})
    saved = helper.dir / "metered.tif"
    helper({"command": "save", "render_id": render_id, "output": str(saved),
            "save_options": {"bit_depth": 16, "color_space": "sRGB", "copy_metadata": False, "jpeg_quality": 95}})
    helper_rgb = tifffile.imread(saved).astype(np.float64)[..., :3] / 65535

    app = app_params(helper, fixture)
    py = init_params(film_profile=film, **({"print_profile": paper} if paper else {}))
    py.io.input_color_space = "ProPhoto RGB"
    py.io.input_cctf_decoding = True
    py.io.output_color_space = "sRGB"
    py.io.output_cctf_encoding = True
    py.workflow.route = app["workflow"]["route"]
    py.camera.auto_exposure = True
    py.camera.auto_exposure_method = method
    py.camera.exposure_compensation_ev = 0.0
    py.camera.film_format_mm = app["camera"]["film_format_mm"]
    py.enlarger.print_exposure_compensation = False
    py.film_render.grain.active = False
    py.film_render.glare.active = False
    py.print_render.glare.active = False
    py.settings.use_fast_stats = False
    python_rgb = python_render(path, pixels, py, refresh)

    de = delta_e(python_rgb, helper_rgb, "sRGB")
    print(f"{path.stem} {film} {method}: locked EV {draft_ev:+.4f} (full-size meter {full_ev:+.4f}, "
          f"draft − full {draft_ev - full_ev:+.4f}), mean ΔE {de.mean():.4f} max {de.max():.3f}")
    record(mean_de=de.mean(), max_de=de.max(), locked_ev=draft_ev, draft_minus_full_ev=draft_ev - full_ev)
    assert de.mean() <= 0.05
    assert (de > 0.5).mean() <= 1e-4
