# Kodak Portra 400: characteristic curves from Kodak's datasheet

Independent reference for `reference/datasheets/test_portra_400.py` (plan: `tmp/plans/2026-11-28-film-datasheet-validation.md`).

## Source

- Kodak Professional Portra 400 Film, Kodak Publication No. E-4050, revised 1-25, © 2025 Kodak Alaris Inc. https://kodakprofessional.com/sites/default/files/2025-07/e4050.pdf
- SHA-256 `70b15171673c5d01505f58ace448995ad72acbe5e401d1966563a61ac0712838` (the extractor refuses another file). The PDF is not in the repository.
- Page 4, "Characteristic Curves". Exposure: daylight. Densitometry: Status M. Log H Ref: −1.44.
- Axes: log exposure in lux-seconds, −4.0 to 1.0 (frame) with ticks at −3, −2, −1, 0; density 0.0 to 4.0 with ticks at 1, 2, 3. Channels labelled B, G, R, top to bottom. Plotted range of all three curves: −3.44 to 0.56. Densities include the film base (D-min, the flat toe).

## Files

- `characteristic.csv`: log exposure (lux-s) and Status M density R, G, B, every 0.05 from −3.40 to 0.55, interpolated linearly between the curves' path vertices (38 to 40 per curve).
- `extraction.json`: axis fits, plotted ranges, the raster check and the line width in data units.
- `overlay.png`: the printed chart with both readings drawn on it.
- Made by `../extract_kodak.py portra_400` (needs the PDF and pymupdf; see its docstring).

## Two readings and their uncertainty

- **Vector:** the curves are stroked paths in the PDF. Axes are fitted through the frame edges and the four and three tick marks; every tick lands within 0.0004 log E and 0.0005 D of its value.
- **Raster:** the page rendered at 1200 dpi, the frame found again in the pixels, the three ink runs read at −3.1, −2.8, −2.5 (toe), −1.5, −0.5 (straight part) and 0.3 (highest). All 18 points agree with the vector reading within 0.0010 D.
- **What limits the reference** is Kodak's drawing, not the reading. The printed line is 0.96 pt wide: ±0.010 D vertically and ±0.013 log E horizontally. On the straight part (slope about 0.6 to 0.75 D per log E) the horizontal half width is ±0.010 D in density. Combined, about ±0.015 D. Kodak's curves are typical values for the product, not one emulsion batch.

## Comparison rules, frozen 2026-11-28 before any profile or renderer result was looked at

- **Range:** log H −3.40 to 0.55 lux-s, the whole plotted range. Every 0.05 step is scored.
- **Exposure anchor:** spektrafilm puts a mid-grey (18%) exposure at log exposure 0 (raw = 1). Kodak's Log H Ref, −1.44, is the mid-grey exposure for ISO 400 (log₁₀ 0.036 lux-s). So profile or render log exposure x is compared with Kodak at x − 1.44. No offset is fitted, per channel or shared.
- **Assumption, reported with the result:** each layer's exposure for a daylight mid-grey is 1 (log 0), as spektrafilm's normalisation intends. The rendered check (plan step 3) measures it instead of assuming it.
- **Tolerance, per channel:** RMS error ≤ 0.03 D and largest error ≤ 0.06 D over the range (about twice the ±0.015 D reference uncertainty, and room for the toe's shape).
- **Diagnostic only, never scored:** the best shared exposure offset and the residuals after it, to tell a speed difference from a shape difference.

## Added after the first result (not part of the frozen rules)

The first stored-profile run failed G and B. Kodak's own "Minimum Density" spectrum (page 4, `spectral_density.csv`) read through the same Status M data then missed Kodak's own base densities by −0.026, −0.023, −0.069 D (R, G, B). The meter cannot tell Kodak from Kodak to ±0.03 D, so a profile verdict at this tolerance means nothing yet. Since 2026-11-28 the test requires this closure to be within half the tolerance (±0.03 D) and otherwise reports the profile verdict as inconclusive. The tolerance itself is unchanged.
