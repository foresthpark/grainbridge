"""Runs Negs' datasheet extractor (vendor/negs/tools/film_profiles/extract_pdf.py) unchanged, with one addition:
a panel whose frame is drawn as four loose edge lines inside a longer path (E-4035's spectral-dye-density chart)
gets that rectangle as its frame. The extractor already leaves lines on the frame edges out of the gridlines.

  uv run --no-project --with pymupdf --with numpy --with matplotlib python -I stocks/extract_colour.py \
      --recipe stocks/kodak_ultra_color_400/build_recipe.json --pdf-dir reference/datasheets/.pdf-cache \
      --out stocks --stock kodak_ultra_color_400
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "vendor/negs/tools/film_profiles"))
import pymupdf  # noqa: E402
import extract_pdf  # noqa: E402

EDGE_TOL = 0.6  # pt: an edge line lies on the requested rectangle's edge
SPAN = 0.95     # an edge line covers at least this share of its side

negs_find_frame = extract_pdf.find_frame


def frame_from_lines(drawings, rect, tol=3.0):
    """The rectangle closed by four axis-parallel edge lines of one stroked path, near rect."""
    x0, y0, x1, y1 = rect
    for d in drawings:
        if d["type"] not in ("s", "fs"):
            continue
        lines = [(it[1], it[2]) for it in d["items"] if it[0] == "l"]
        found = {}
        for a, b in lines:
            if abs(a.y - b.y) < 0.02 and abs(a.x - b.x) >= SPAN * (x1 - x0):
                for edge, y in (("top", y0), ("bottom", y1)):
                    if abs(a.y - y) < tol:
                        found[edge] = a.y
            elif abs(a.x - b.x) < 0.02 and abs(a.y - b.y) >= SPAN * (y1 - y0):
                for edge, x in (("left", x0), ("right", x1)):
                    if abs(a.x - x) < tol:
                        found[edge] = a.x
        if len(found) == 4:
            return pymupdf.Rect(found["left"], found["top"], found["right"], found["bottom"])
    return None


def find_frame(drawings, rect, *args, **kwargs):
    try:
        return negs_find_frame(drawings, rect, *args, **kwargs)
    except ValueError:
        frame = frame_from_lines(drawings, rect)
        if frame is None:
            raise
        print(f"frame {list(rect)} taken from four edge lines: {[round(v, 2) for v in frame]}")
        return frame


extract_pdf.find_frame = find_frame

if __name__ == "__main__":
    extract_pdf.main()
