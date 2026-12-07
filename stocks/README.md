# Grain Bridge stocks

Film stocks Grain Bridge builds itself from manufacturer datasheets, for films neither upstream spektrafilm nor Negs ships (CLAUDE.md non-negotiable 1, Forest 2026-12-02). They never modify or replace an upstream or Negs profile.

Each stock is one folder:

- `recipe.json`: the datasheet (URL, SHA-256), which PDF paths were read and how the axes map, the build settings, and the grain values.
- `*.csv`: the points read from the sheet, with their PDF coordinates.
- `<id>.json`: the profile, in the layout the helper reads.
- `build_report.json`: axis and source-point errors, hashes.

The datasheet PDFs are not committed (the manufacturer's copyright). Keep them in `reference/datasheets/.pdf-cache/`.

## Building

`build_bw.py` builds a B&W negative with Negs' B&W preparation (`vendor/negs/scripts/bw_expansion/prepare.py`), imported unchanged: the same continuation, normal-CDF fit, reference-gray normalisation and profile layout as Negs' Tri-X 400. Gates: every axis tick within 0.2% of its range, every source point within 0.01 D.

```sh
uv run --no-project --with pymupdf --with numpy --with scipy --with colour-science --with matplotlib --with pillow \
    python -I stocks/build_bw.py kodak_tmax_400 --pdf reference/datasheets/.pdf-cache/f4043_tmax_400.pdf
```

Without `--pdf` it rebuilds from the committed points.

## Stocks

| Stock | Source | Development | Source-point error | Notes |
|---|---|---|---|---|
| `kodak_tmax_400`, Kodak T-MAX 400 (experimental) | Kodak F-4043, February 2016, pages 7 and 8 | D-76 at 20 °C: 6, 8 (default), 11 min | 0.0073, 0.0087, 0.0070 D | Sensitivity from the D=1.0 curve, 385 to 635 nm. Grain RMS 10 from the sheet; uniformity, density min and sub-layer scales are upstream's B&W class defaults. Base density 0.20 and density ceiling 3.8 are estimates. |

## Spikes not shipped

- `kodak_ultra_color_400`, Kodak Ultra Color 400 (E-4035, May 2007, page 7). Extracted with Negs' extractor (`stocks/extract_colour.py` adds only a frame drawn as loose lines; axes within 0.03 %) and built with Negs' `build.py` unchanged (variant `mid`, grey-ramp neutrality 0.081). Fails Negs' check 6: the generic dyes miss Kodak's midscale minus D-min by 0.040 D at 550 nm (gate 0.03) and, weighted through the print, green by 0.014 D (gate 0.01). Tried without changing the method: the other reconstruction models (not usable in Negs' port), the four Endura papers (0.014 to 0.015 D on all), and the dye fit run to convergence (0.037 D and 0.013 D; it had converged). Kodak's magenta peak is sharper than the generic magenta dye allows. Only `build_recipe.json` and the extracted points are kept; without a `recipe.json` it is not bundled.

## Grain

The helper compiles its grain presets in from Negs' `grain.toml`, so a stock of ours has no preset: the catalog reports upstream's schema defaults (RMS 6, uniformity 0.97). So the app sends the `grain` values from `recipe.json` with every render (`Catalog.ownStocks`, `Stock.grainOverrides`); Grain amount scales the sheet's RMS figure.

## In the app

`mac/make_app.sh` copies each `<id>.json` next to Negs' profiles and each `recipe.json` to `Resources/stocks/<id>/`. The folder name must be the stock id. The build fails if a stock would replace a Negs or upstream profile of the same name. The stock list labels these stocks "Grain Bridge".

## Licence

The profiles, points and preparation here are CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/), not the repo's GPLv3. Method and generic data: spektrafilm by Andrea Volpato and contributors; B&W preparation: Negs (`scripts/bw_expansion`). Measurement data © the manufacturer named in each recipe. No endorsement by any manufacturer is claimed.
