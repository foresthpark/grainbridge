# Grain Bridge beta

Thanks for testing Grain Bridge. The beta runs for two weeks. It should answer three questions: does it work
outside one photographer's setup, is it fast enough on your Mac, and which film looks earn their place.

## Install

1. Download the latest `Grain-Bridge-<version>.pkg` from [Releases](https://github.com/foresthpark/grainbridge/releases) and open it. It is signed and notarized.
2. Follow the installer's last page. For Capture One: allow Grain Bridge under **Capture One > Settings > Plugins > Open With Menu**, and click **Allow** when macOS asks whether Grain Bridge may control Capture One. For Lightroom Classic: nothing to set up, use **Photo > Edit In > Grain Bridge**.
3. In Grain Bridge's **Settings**, turn on **Check for updates at launch** and **Include beta versions**, so you hear about each beta build.

## What to try

Over the two weeks, open at least 20 of your own images:
- Some with **Edit With > Grain Bridge** (the film develops from Capture One's TIFF with your adjustments, and the result goes back into it), some with **Scripts > Open raw in Grain Bridge** or Open With.
- In Lightroom Classic, **Edit In > Grain Bridge > Edit a Copy with Lightroom Adjustments**, then Apply twice with different looks.
- Both **Raw file** and **Capture One edit** as the source.
- A session and a catalog, if you use both.
- Compare stocks side by side (pins and the compare grid), use the grain loupe, Apply, and reopen a result to re-edit it.
- A B&W stock with different **development** times.
- Presets, quick apply from the Scripts menu, and batch apply on a few images.

## How to report

Open an issue with a [bug report](https://github.com/foresthpark/grainbridge/issues/new?template=bug_report.md) or [film look feedback](https://github.com/foresthpark/grainbridge/issues/new?template=film_look.md). For a bug, paste **Help > Copy diagnostics**: versions, your setup and timings, with no file names or paths. Remove the camera line if you prefer.

Slow is worth reporting too: the diagnostics include how long opening, previews and Apply took.

## Known issues

Please don't report these; they are known:
- **Recent Imports entries.** Applying through the Scripts menu, Open With, quick apply or batch imports the result, and Capture One adds an entry to Recent Imports for each. Scripts can't avoid it. Edit With doesn't import, so it adds none.
- **Zoom past about 1.8×** enlarges the preview rather than rendering more detail. Use the grain loupe for a true 100% view.
- **Glare varies slightly** between renders, so the same look applied twice may not be pixel-identical.
- **Raws the engine can't read** (some cameras) open from the Capture One edit instead, with a note saying so.
- **Apple Silicon only.**

## Uninstall

See [Uninstall](README.md#uninstall) in the README. Results you applied stay in your Capture One documents.
