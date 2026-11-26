"""A Look is the user's choice of film, paper and settings. Only allowlisted fields reach upstream."""

from spektrafilm import init_params
from spektrafilm.profiles.io import list_profiles, load_profile

LOOK_SCHEMA = 1
EXPOSURE_RANGE_EV = (-5.0, 5.0)
FORMAT_RANGE_MM = (10.0, 200.0)
DEFAULT_FORMAT_LONG_EDGE_MM = 36.0  # 135 film
# How the starting exposure is metered (upstream's auto_exposure_method). "highlights" protects bright areas
# and makes the rest of the image darker.
METERING_METHODS = {"subject": "center_weighted", "balanced": "average", "highlights": "highlight_weighted"}
DEFAULT_METERING = "subject"


class InvalidLook(ValueError):
    pass


def validate_metering(look):
    metering = look.get("metering", DEFAULT_METERING)
    if metering not in METERING_METHODS:
        raise InvalidLook(f"Unknown metering: {metering}")
    return metering


def validate_look(look):
    """Return a cleaned copy of the look, or raise InvalidLook."""
    if look.get("schema", LOOK_SCHEMA) != LOOK_SCHEMA:
        raise InvalidLook(f"Unsupported look schema {look.get('schema')}")
    known = set(list_profiles())
    film = look.get("film")
    if film not in known:
        raise InvalidLook(f"Unknown film: {film}")
    profile = load_profile(film)
    if profile.info.stage != "filming":
        raise InvalidLook(f"{film} is not a film stock")

    is_slide = profile.info.type == "positive"
    paper = None if is_slide else look.get("paper", profile.info.target_print)
    # Print papers and cine print stocks (Kodak 2383, 2393) both have stage "printing".
    if paper is not None and (paper not in known or load_profile(paper).info.stage != "printing"):
        raise InvalidLook(f"Unknown paper: {paper}")

    format_mm = float(look.get("format_long_edge_mm", DEFAULT_FORMAT_LONG_EDGE_MM))
    if not FORMAT_RANGE_MM[0] <= format_mm <= FORMAT_RANGE_MM[1]:
        raise InvalidLook(f"Film format out of range: {format_mm}")
    exposure_ev = float(look.get("exposure_ev", 0.0))
    if not EXPOSURE_RANGE_EV[0] <= exposure_ev <= EXPOSURE_RANGE_EV[1]:
        raise InvalidLook(f"Exposure out of range: {exposure_ev}")

    return {
        "schema": LOOK_SCHEMA,
        "film": film,
        "paper": paper,
        "format_long_edge_mm": format_mm,
        "exposure_ev": exposure_ev,
        "grain_active": bool(look.get("grain_active", True)),
        "metering": validate_metering(look),
    }


def look_to_params(look, *, locked_ev, crop_fraction, input_is_linear, output_space):
    """Build upstream params. `look` must come from validate_look.

    Exposure model (HANDOFF Decision log, Step 3): auto exposure off, print compensation off,
    so camera EV is a brightness control and the locked EV reproduces upstream's auto exposure.
    """
    profiles = {"film_profile": look["film"]}
    if look["paper"] is not None:
        profiles["print_profile"] = look["paper"]
    params = init_params(**profiles)
    params.io.input_color_space = "ProPhoto RGB"
    params.io.input_cctf_decoding = not input_is_linear
    params.io.output_color_space = output_space
    params.io.output_cctf_encoding = True
    params.io.scan_film = look["paper"] is None  # slides skip the print step

    params.camera.auto_exposure = False
    params.camera.exposure_compensation_ev = locked_ev + look["exposure_ev"]
    params.enlarger.print_exposure_compensation = False
    params.camera.film_format_mm = look["format_long_edge_mm"] * crop_fraction

    params.film_render.grain.active = look["grain_active"]
    params.settings.use_enlarger_lut = True
    params.settings.use_scanner_lut = True
    params.settings.use_fast_stats = False  # fast stats makes grain non-repeatable (HANDOFF 6f)
    return params
