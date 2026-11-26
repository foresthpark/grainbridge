# Worker protocol, version 1

The app talks to the Python worker over a Unix domain socket. One JSON object per line, in both directions. The worker handles one request at a time, in order.

Start the worker: `python -m sfworker --socket PATH --log PATH [--idle-minutes 15]`.

- The socket path must be at most 103 bytes (macOS limit). The worker refuses a longer path.
- stdout and stderr go to the log file. Nothing but protocol traffic is written to the socket.
- The worker exits on `shutdown`, or after the idle timeout with no requests.

## Envelope

Request: `{"v": 1, "id": "<uuid>", "op": "<name>", ...fields}`.
Reply: `{"v": 1, "id": "<same id>", "ok": true, ...fields}` or `{"v": 1, "id": "...", "ok": false, "error": {"code": "...", "message": "..."}}`.

Error codes: `bad_request` (not valid JSON or no id), `protocol_mismatch` (wrong `v`), `invalid_request` (unknown op, bad look, unsupported image, missing file), `render_failed` (anything else).

## Operations

| op | request fields | reply fields |
| --- | --- | --- |
| `hello` | none | `protocol`, `pid` |
| `list_profiles` | none | `profiles`: list of `{slug, name, type, support, use, target_print}` |
| `warmup` | none | none. Compiles or loads numba kernels. |
| `open_image` | `path`, optional `input_is_linear` (default false) | `image`, `width`, `height`, `locked_ev` |
| `close_image` | `image` | none |
| `render` | `image`, `look`, `mode` (`preview` or `full`), `out_path`, optional `long_edge`, `crop_fraction` | `output`, `timings_ms`, `total_ms`, `rss_mb` |
| `shutdown` | none | none |

`open_image` reads a Capture One export (16-bit TIFF, ProPhoto, gamma 1.8 encoded, Linear Response curve) and measures the exposure once. That `locked_ev` is used by every render of the image.

`render` modes: `original` writes the unprocessed image as an 8-bit sRGB PNG with the locked exposure applied (for before/after; `look` is ignored but must be present); `preview` writes an 8-bit sRGB PNG (optionally downscaled to `long_edge`); `full` writes an uncompressed 16-bit ProPhoto TIFF with ICC and the source's metadata. `crop_fraction` is the exported crop's long edge divided by the uncropped long edge (default 1.0).

## Look

```json
{"schema": 1, "film": "kodak_portra_400", "paper": "kodak_portra_endura",
 "format_long_edge_mm": 36, "exposure_ev": 0.0, "grain_active": true, "metering": "subject"}
```

Only `film` is required. `paper` defaults to the film's `target_print` and is ignored for slide film. `exposure_ev` is a brightness offset in the range -5 to 5 on top of the locked EV. `format_long_edge_mm` is the film's long edge (135 = 36, 645 = 56, 6x6 = 56, 6x7 = 70). `metering` picks how the starting exposure is measured: `subject` (centre weighted, upstream's default), `balanced` (average) or `highlights` (protects bright areas, darker overall). Each is measured once per image and cached. The `original` render mode uses the look's `metering` too. Anything outside the allowlist is rejected with `invalid_request`.
