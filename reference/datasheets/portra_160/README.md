# Kodak Portra 160: characteristic curves from Kodak's datasheet

Independent reference for `reference/datasheets/test_datasheets.py`, the second stock after Portra 400 (`../portra_400/README.md`).

## Source

- Kodak Professional Portra 160 Film, Kodak Publication No. E-4051, revised 1-25, © 2025 Kodak Alaris Inc. https://www.kodakprofessional.com/sites/default/files/2025-07/e4051.pdf
- SHA-256 `1f3430cd8e1b4ad370d8bbf8c648f6f5871a9911dfd5794613e9bbf3bbf9cb82` (the extractor refuses another file). The PDF is not in the repository.
- Page 4, "Characteristic Curves". Exposure: daylight. Densitometry: Status M. Log H Ref: −1.051. Process C-41.
- Axes: log exposure in lux-seconds, −4.0 to 1.0 (frame) with ticks at −3, −2, −1, 0; density 0.0 to 4.0 with ticks at 1, 2, 3. Channels labelled B, G, R, top to bottom. Plotted range of all three curves: −3.03 to 0.82. Densities include the film base (D-min, the flat toe).
- Spectral chart: "Typical Densities for D-min and a Midscale Neutral Subject", 400 to 700 nm. Only 500 and 600 nm are ticked, so the wavelength axis is fitted through those ticks and the frame's 400 and 700 nm edges.

## Files

- `characteristic.csv`: log exposure (lux-s) and Status M density R, G, B, every 0.05 from −3.00 to 0.80, interpolated linearly between the curves' path vertices (21 per curve).
- `spectral_density.csv`: minimum density and midscale neutral density, every 5 nm from 400 to 700.
- `extraction.json`: axis fits, plotted ranges, the raster check and the line width in data units.
- `overlay.png`: the printed chart with both readings drawn on it.
- Made by `../extract_kodak.py portra_160` (needs the PDF and pymupdf; see its docstring).

## Two readings and their uncertainty

- **Vector:** the curves are stroked paths (one at 1.0 pt, two at 0.96 pt). Axes are fitted through the frame (drawn as one rectangle here) and the ticks. Log exposure ticks land within 0.0006 log E. Density ticks land only within 0.0098 D: Kodak's frame is about 1 pt shorter than four tick spacings, so the drawing itself is inconsistent by that much.
- **Raster:** the page rendered at 1200 dpi, the three ink runs read at −2.8, −2.6, −2.4 (toe), −1.5, −0.5 (straight part) and 0.3. All 18 points agree with the vector reading within 0.0103 D. The raster reading fits the frame and the vector reading fits the ticks, so this matches the drawing's own inconsistency.
- **Reference uncertainty:** the printed line is ±0.010 D tall and ±0.013 log E wide, about ±0.015 D combined on the straight part, plus up to 0.01 D from the axis inconsistency. Kodak's curves are typical values for the product, not one emulsion batch.

## Comparison rules, frozen 2026-11-29 before any profile or renderer result was looked at

The same rules as Portra 400, with this sheet's anchor:

- **Range:** log H −3.00 to 0.80 lux-s, the whole plotted range on the 0.05 grid. Every step is scored.
- **Exposure anchor:** spektrafilm puts a mid-grey (18%) exposure at log exposure 0. Kodak's Log H Ref, −1.051, is the mid-grey exposure for ISO 160. So profile log exposure x is compared with Kodak at x − 1.051. No offset is fitted, per channel or shared.
- **Assumption, reported with the result:** each layer's exposure for a daylight mid-grey is 1 (log 0), as spektrafilm's normalisation intends.
- **Tolerance, per channel:** RMS error ≤ 0.03 D and largest error ≤ 0.06 D over the range.
- **Meter closure, a prerequisite:** Kodak's own minimum density spectrum read through Status M must give back the curves' base within ±0.03 D, or the verdict is inconclusive whatever the scores say.
- **Diagnostic only, never scored:** the best shared exposure offset and the residuals after it.
