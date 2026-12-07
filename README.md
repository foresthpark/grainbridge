<p align="center">
  <img src="mac/Assets/AppIcon.png" alt="Grain Bridge logo" width="180">
</p>

<h1 align="center">Grain Bridge</h1>

<p align="center">
  Browse real film stocks on your own photo, compare them side by side, and send the one you choose back to Capture One or Lightroom Classic.<br>
  Film modeling powered by <a href="https://github.com/andreavolpato/spektrafilm">spektrafilm</a>.
</p>

---

Grain Bridge is a companion app for Capture One and Lightroom Classic on macOS. Send a photo to it with Capture One's **Edit With** or Lightroom Classic's **Edit In**, and every film stock renders on your photo: thumbnails of all of them in a list, a full preview of the one you pick, and side-by-side views to compare. When you have chosen, Apply renders the full-resolution image and writes it back into the file your editor made, which shows the film without an import. Capture One users can also develop straight from the raw through the Scripts menu.

The film simulation is [spektrafilm](https://github.com/andreavolpato/spektrafilm) by Andrea Volpato, a spectral model of colour negative, slide and print film, run on the GPU by [Negs](https://github.com/noahhaasis/negs). Grain Bridge does not change the model. It wraps it, works with your editor, and checks its output against the reference implementation.

It is built around three goals:

1. **Compare.** Seeing stocks side by side against the original is the reason the app exists.
2. **Fast.** The window opens quickly and responds quickly. The slow full-resolution render happens once, after you choose.
3. **Faithful.** The output is what upstream spektrafilm produces, measured and held there by an accuracy suite.

## Contents

- [Features](#features)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Install and build](#install-and-build)
- [Set up Capture One](#set-up-capture-one)
- [Set up Lightroom Classic](#set-up-lightroom-classic)
- [Using Grain Bridge](#using-grain-bridge)
- [Raw file or Capture One edit](#raw-file-or-capture-one-edit)
- [Film stocks](#film-stocks)
- [Accuracy](#accuracy)
- [Your files and privacy](#your-files-and-privacy)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Development](#development)
- [Known limitations](#known-limitations)
- [Contributing and bug reports](#contributing-and-bug-reports)
- [Credits and licences](#credits-and-licences)

## Features

- **Every stock on your photo.** 75 films and 14 print papers, each shown as a small real render of your image, grouped as Negative, Slide, Cinema and Black and white, with search.
- **Real previews.** The preview, the grain loupe and every thumbnail are renders of the film model, not LUT approximations. Previews follow a dragged slider at a reduced size and sharpen when you let go.
- **Compare tools.** Hold `\` to see the original. Slide and side-by-side views. Pin several looks and see them in a compare grid, each cell the same image or the same 100% crop.
- **Grain loupe.** A 100% view of any part of the image, with grain at its true size for the film format and crop.
- **Darkroom controls.** Film format (135, 645 or 6x6, 6x7), print paper, B&W development time, metering (subject, balanced, highlights), exposure and grain. Exposure is measured once per image and locked, so every stock and every Apply uses the same exposure.
- **Open from the raw.** By default the film develops from your raw file in floating point, with its full highlight range. Capture One's white balance is matched automatically, and your Capture One crop goes onto the result.
- **Or from your Capture One edit.** Every edit you made in Capture One, exported as a 16-bit TIFF, for images where local adjustments should go into the film.
- **Edit With and Edit In.** Capture One and Lightroom Classic hand over a TIFF with all your adjustments. The film develops from those pixels, and Apply writes the result into that TIFF, in its own colour space and bit depth, with its keywords, rating, copyright and resolution. Both editors show the change without an import, and a second Apply replaces the first look rather than stacking on it. Send several photos at once and one look goes on all of them.
- **Apply to Capture One.** From the Scripts menu or Open With, a full-resolution 16-bit ProPhoto TIFF lands next to the original as `<raw>_sf_<film>.tif`. Nothing is overwritten.
- **Re-edit.** Open a result again and its film and settings are restored. A result written through Edit With or Edit In opens writable at any age and develops from the photo as it was before the film, so a new look replaces the old one.
- **Film character.** More of spektrafilm's own controls, in a section that starts collapsed: halation, glow (scatter in the emulsion), colour separation (interlayer effects), grain amount, a Pro-Mist style diffusion filter, contrast filters for black and white film, and print colour (enlarger Y and M filtration). Each is relative to the film's own physics, so it stays set while you browse stocks.
- **Strength.** For photos sent with Edit With or Edit In, mix the film look with your edit from 0 to 100%. Grain stays at full strength, so 0% is your edit with the film's grain.
- **Undo and compare faster.** Undo and redo look changes, swap between the last two looks, step through papers, and pin one film on up to four papers with one click. Going back to a look you just saw shows it at once.
- **Favourites, recent looks and film info.** Star the stocks you use, reuse the last looks you applied (with thumbnails, like presets), and see what the catalog says about each film.
- **Export the compare grid** as one JPEG, each look with its name.
- **Presets, quick apply and batch.** Save looks as presets, apply one from Capture One's Scripts menu or the menu bar without opening the window, or apply a look to many selected images at once.
- **Runs locally.** No image or metadata leaves your Mac. The one network request is an optional update check.

## How it works

Edit With (Capture One) and Edit In (Lightroom Classic) need nothing from the editor beyond the TIFF it makes: Grain Bridge copies it, develops the film from the copy, and swaps the result into the editor's file in one rename. The Scripts menu route works with Capture One directly:

```
Capture One                     Grain Bridge                          Negs helper (GPU)
-----------                     ------------                          -----------------
select an image   ── Open ──▶   reads the selection (AppleScript)
                                raw route: reads the raw file  ──▶    decodes the raw (Apple RAW)
                                edit route: exports a 16-bit TIFF ─▶  reads the TIFF
                                matches Capture One's white balance
                                locks the exposure                     renders previews,
                                thumbnails, preview, loupe      ◀──    thumbnails and the loupe
             ◀── Apply ──       full-resolution render          ◀──    renders and saves a TIFF
result next to the original     sets the crop, imports or lists it
```

- **The app** is native SwiftUI (`mac/`). It talks to Capture One through the AppleScripts in `applescript/` and to the engine through the helper's JSON-lines protocol.
- **The engine** is Negs' `spektrafilm-native` helper, a Rust and GPU port of spektrafilm, used unmodified at a pinned commit (`vendor/negs`). One helper process runs per app, and it exits when the app does.
- **The reference** is upstream spektrafilm in Python at a pinned commit (`reference/`). It is never run by the app; the accuracy suite renders the same images with it and compares.

## Requirements

- A Mac with Apple Silicon, macOS 14 or later.
- Capture One Pro for Mac (tested with 16.9), or Adobe Lightroom Classic (tested with 15.2). The Scripts menu, Open With, presets in Capture One, quick apply and batch need Capture One Pro's AppleScript support.
- To build from source: Xcode command line tools (Swift), [Rust](https://rustup.rs) (`cargo`), [uv](https://docs.astral.sh/uv/) and [just](https://github.com/casey/just).

## Install and build

### Install

Download `Grain-Bridge-<version>.pkg` and open it. The installer puts Grain Bridge in Applications, adds its entries to Capture One's Scripts menu when Capture One is installed, and adds a Grain Bridge Edit In preset when Lightroom Classic has been run. Its last page lists the steps only you can do.

### Build from source

```sh
git clone --recurse-submodules https://github.com/foresthpark/grainbridge.git
cd grainbridge
just setup-mac      # fetch the pinned Negs engine, build its helper, set up the Python reference
just app            # build "Grain Bridge.app" in mac/build and open it
just install-c1-script
```

`just release <version>` builds the signed, notarized installer, `mac/build/Grain-Bridge-<version>.pkg`. It needs the Developer ID Application and Developer ID Installer certificates and notary credentials (see `mac/release.sh`).

## Set up Capture One

1. **Scripts menu.** Grain Bridge adds two entries to Capture One's Scripts menu when it is installed and on every launch (`just install-c1-script` does it for a dev build without launching): **Open raw in Grain Bridge** and **Open Capture One edit in Grain Bridge**. Capture One may need a restart to list them. With presets saved, a **Grain Bridge presets** submenu appears there too.
2. **Right-click Edit With (recommended).** Choose **Edit With > Grain Bridge** (the first time, pick Grain Bridge in Applications with **Other…**). In the Edit With dialog, set **TIFF, 16 bit**, and under ICC Profile choose **Show All > ProPhoto** (Adobe RGB and sRGB also work, with a smaller colour range). Capture One makes a TIFF of the variant with your adjustments, next to the original and in the same collection. Grain Bridge develops the film from that TIFF, and Apply writes the film into it. No import, so no extra Recent Imports entry. To develop from the raw instead, use the Scripts menu.
3. **Right-click Open With.** Grain Bridge appears under **Open With** once you allow it in **Capture One > Settings > Plugins > Open With Menu**. It opens the image the same way as the Scripts menu, using your default source.
4. **Automation permission.** The first time, macOS asks whether Grain Bridge may control Capture One. Allow it. You can change this later in System Settings > Privacy & Security > Automation.
5. **Recipes.** Grain Bridge creates and checks its own export recipes ("spektrafilm full" and "spektrafilm proxy") in each document. You don't need to set them up.
6. **Catalogs.** A catalog needs an output location set in Capture One's Process tab before Grain Bridge can export from it.

Tip: give the Scripts menu entries keyboard shortcuts in System Settings > Keyboard > Keyboard Shortcuts > App Shortcuts, with Capture One as the application and the entry's exact name as the menu title.

## Set up Lightroom Classic

The installer adds a **Grain Bridge** Edit In preset when Lightroom Classic has been run on this Mac: 16-bit ProPhoto TIFF. Choose **Photo > Edit In > Grain Bridge**, then **Edit a Copy with Lightroom Adjustments**. Lightroom makes a TIFF with your adjustments, stacked with the original, and Grain Bridge writes the film into it. Grain Bridge also adds the preset itself at launch if Lightroom Classic was installed later, and repairs it if Grain Bridge moved. Lightroom reads presets when it starts, so restart it if Grain Bridge is not under Edit In. To add Grain Bridge by hand, open **Settings > External Editing > Additional External Editor**, choose Grain Bridge, set TIFF, ProPhoto RGB, 16 bits, and save it as a preset.

Lightroom (the cloud version) is not supported. On a Mac without Capture One, Grain Bridge hides the controls that need it (Open selected image, batch apply from a selection, the menu bar quick apply).

## Using Grain Bridge

### Open an image

Select one image in Capture One, then open it with Edit With, the Scripts menu, Open With, or `⌘O` in Grain Bridge. From Lightroom Classic, use Edit In (see below). The toolbar shows its name and size. Opening locks the exposure for the image and renders the first preview and every thumbnail.

### Choose a look

- **Stock list:** click a film. Its target print paper is chosen with it; slides have no paper. Stocks not from upstream spektrafilm carry a small "Negs", "Fotufilm" or "Grain Bridge" label. Drag the list's right edge to make it wider or narrower; the width is remembered.
- **Print paper:** any paper of the same kind (colour papers for colour films, B&W papers for B&W films).
- **Film format:** 135, 645 or 6x6, 6x7. It sets the size of grain and halation relative to the frame.
- **Metering:** subject (centre weighted), balanced (average) or highlights (protects bright areas). The exposure is measured once per image and metering, with upstream's own metering, and shown as a locked line.
- **Exposure:** adds to the locked exposure, from −2 to +2 EV.
- **Grain:** on or off.
- **Film character:** open the section to adjust halation, glow, colour separation and grain amount (0 to 2 times the film's own amount; grain from 0.5), diffusion (0 to 100%), the filter (black and white films: yellow, orange, red, green or yellow-green; exposure opens up by the film's filter factor, so the image keeps its brightness), and print colour Y and M (−20 to +20 CC, colour papers only). Hover a name for the upstream term. Double-click a name to reset it, or use **Reset film character**. Controls that don't apply to the current film are hidden and keep their value.
- **Thumbnails** show colour: film, paper, exposure, development, colour separation, the filter and print colour. Grain, glow, halation and diffusion don't show at that size, so changing them doesn't redraw the list.
- **Strength:** at the top of the panel for photos from Edit With or Edit In. Dragging shows a quick mix; letting go shows the exact result, with the grain at full strength. Double-click the name to reset.
- **Development (B&W):** for B&W films and papers measured at several development times, choose one: **Stock default**, or a time in minutes (HP5 Plus: 6.5, 9.5 or 14 min). Longer development gives more contrast and density; print brightness moves a little too, as in a darkroom. Changing film or paper goes back to its default. Pin two times of one film to compare them.

### Compare

- Hold `\`, or the original button, to see the image without film.
- **Slide** and **side by side** views show original and film together.
- **Zoom** 2× and 4× renders more detail after a moment.
- **Grain loupe:** turn it on, then click the photo to move it. It shows a 100% region with true grain size.
- **Pin looks** and open the **compare grid**: each cell shows the image, or the loupe region, in one pinned look, captioned with what differs between the looks first (the paper, when comparing papers). The header counts the looks, and **Columns** sets 2, 3 or 4 per row (3 by default, remembered). Click a cell to switch to it: it gets a **Selected** badge and an outline, and **Use this paper** (or **Use this look**) keeps it and goes back to the single photo. Right-click a cell to remove it. **Done** or `Esc` leaves the grid; pins are kept per image.

### Apply

**Apply** (or Return) renders the full-resolution image with the same locked exposure as the preview and places it in Capture One:

- **Opened with Edit With or Edit In:** written into the TIFF the host made for it, in that TIFF's colour space and bit depth, with its keywords, rating, copyright and resolution. Capture One and Lightroom Classic show the change without an import. Apply again to replace it with another look; Grain Bridge always develops from the TIFF as it arrived, so looks never stack. If the host changed the file after it opened, Apply stops and asks you to send it again. A TIFF older than two minutes, such as an original opened with Open With, opens for viewing only.
- **Several photos at once:** select several and use Edit With or Edit In once. The first photo opens so you can choose the look, and the batch sheet lists them all; **Apply to N images** develops and writes each one in turn.
- **Changing the look later:** in Lightroom Classic, choose **Photo > Edit In > Grain Bridge** on the result, then **Edit Original**. In Capture One, right-click the result and choose **Open With > Grain Bridge**. The film and settings come back and the photo develops from a copy of it as it was handed over, kept in `~/Library/Application Support/Grain Bridge/pre-film/` (about the size of the TIFF; removed at the next launch after the result is deleted). If anything changed the file since Grain Bridge wrote it, such as a rating your editor saved into it, Apply asks before replacing it.
- **Session:** saved in the session's Capture folder, then listed.
- **Catalog:** imported; Capture One copies it into the library by its import settings. Every import adds an entry to Capture One's Recent Imports, and scripts cannot avoid that; Edit With does not import.

Outside Edit With and Edit In, the result is named `<raw>_sf_<film>.tif`, with `_2`, `_3` and so on when that name exists. Your original variant is not changed. Open the result again later and its look is restored for re-editing.

Every result is also added to a **Grain Bridge** album in the document, made the first time, so all your film versions are in one place.

### Presets, quick apply and batch

- **Save as preset** keeps the current look. Rename, duplicate, export, import and delete presets from the right-click menu.
- **Quick apply:** choose a preset from Capture One's **Scripts > Grain Bridge presets**, or from Grain Bridge's menu bar item, to apply it to the selection without opening the window.
- **Batch apply:** select several images and apply a look to all of them, each with its own measured exposure or with the first image's exposure shared by all. Batches can be cancelled part way and failed images retried. A notification arrives when a batch finishes.

### Keyboard shortcuts

| Key             | Action                                              |
| --------------- | --------------------------------------------------- |
| `⌘O`            | Open the image selected in Capture One              |
| `\` (hold)      | Show the original                                   |
| `↑` `↓`         | Move through the film stocks (click the list first) |
| Return          | Apply                                               |
| `⌘Z` `⇧⌘Z`      | Undo or redo a look change (in a text field, its own undo) |
| `⌘B`            | Swap with the previous look                         |
| `⌘[` `⌘]`       | Previous or next paper                              |
| `⌘1` `⌘2` `⌘3`  | Film format 135, 645 / 6x6, 6x7                     |
| `⌘G`            | Grain on or off                                     |
| `⌘P`            | Pin the look to the compare grid                    |
| `⇧⌘P`           | Compare papers: pin this film on up to four papers  |
| `⇧⌘E`           | Export the compare grid as one JPEG                 |
| `Esc`           | Leave the compare grid                              |
| `⌘D`            | Add or remove the film from favourites              |
| `⌘I`            | Show or hide About this film                        |
| Click the photo | Move the grain loupe (when it is on)                |

**Help > Copy diagnostics** copies versions, your setup (Mac model, session or catalog, how the image was opened, the camera model) and timings for bug reports. File names and paths are left out, also from error messages. Remove the camera line before sending if you prefer.

**Help > Check for updates** asks GitHub whether a newer Grain Bridge is out. On the second launch Grain Bridge asks once whether to check automatically, each time it opens; change it in Settings, where **Include beta versions** also offers pre-releases.

## Raw file or Capture One edit

Grain Bridge can develop the film from two sources. Set the default in **Grain Bridge > Settings** (`⌘,`), pick one per image with the two Scripts menu entries, or switch with **Develop from** in the panel.

Choose a 16-bit TIFF when you want to apply film to the edit you already see in Capture One or Lightroom Classic. The TIFF preserves that rendering with high precision, including your color grading and local adjustments. Any color or highlight detail clipped during export is already lost by the time Grain Bridge receives it. If you want the film stock to work with more of the original color and highlight range, select the RAW photo in Capture One and choose **Scripts → Open raw in Grain Bridge**.

|                                                                               | Raw file (default)                                     | Capture One edit                                   |
| ----------------------------------------------------------------------------- | ------------------------------------------------------ | -------------------------------------------------- |
| Input                                                                         | Your raw file, decoded by the helper in floating point | A 16-bit export of the variant with all your edits |
| Highlights                                                                    | Full range of the raw                                  | Clipped at white                                   |
| White balance                                                                 | Capture One's, matched automatically                   | Capture One's                                      |
| Crop                                                                          | Capture One's, set on the result (still adjustable)    | Baked into the export                              |
| Local adjustments, curves, grading, noise reduction, lens corrections, styles | Not used                                               | Included                                           |
| Opening time                                                                  | A few seconds longer (white balance match)             | Shorter                                            |

A TIFF or JPEG original always opens from its Capture One edit. So does a raw from a camera the helper's decoders can't read (Capture One supports more cameras than they do); the panel says so.

### Matching Capture One's white balance

Capture One's Kelvin and tint mean something different from the raw decoder's, and differ by camera, so they are not copied. Instead, Capture One exports a small proxy of your variant while the helper decodes the raw. Grain Bridge then finds the temperature and tint that give the raw the proxy's overall colour balance, and confirms the result with a real render. The panel shows what it found, for example:

> White balance matched to Capture One: 5199 K, tint 1.00 (fit good, within 0.1%).

It falls back to the camera's as-shot white balance, and says why, when Capture One is not running, the image is black and white in Capture One, or too little of it is usable. A Capture One white balance beyond what the raw can be developed at (very warm or very cool) is reported as such, with a suggestion to use the Capture One edit for that look.

## Film stocks

The helper ships 89 profiles, and Grain Bridge shows all of them, plus the stocks it builds itself from datasheets (`stocks/`).

| Source                                                                                         | Films | Papers | Compared with upstream spektrafilm    |
| ---------------------------------------------------------------------------------------------- | ----- | ------ | ------------------------------------- |
| [spektrafilm](https://github.com/andreavolpato/spektrafilm) (Andrea Volpato), colour and B&W   | 22    | 9      | Yes                                   |
| [Negs](https://github.com/noahhaasis/negs)-built, from manufacturers' datasheets (Noah Haasis) | 23    | 4      | No, held to the helper's own baseline |
| [Fotufilm](https://fotufilm.com) (MUAStudio Inc.), converted for Negs                          | 29    | 0      | No, held to the helper's own baseline |
| Negs' B&W expansion (spektrafilm-rs contributors)                                              | 1     | 1      | No, held to the helper's own baseline |
| Grain Bridge, from manufacturers' datasheets with Negs' method (`stocks/README.md`); experimental | 1     | 0      | No, checked against the datasheet's points |

All profiles are CC BY-SA 4.0. Film and manufacturer names identify the film types a profile simulates; they do not imply endorsement. `just stock-guide` writes `docs/stocks/stock-guide.html`, a guide to every stock with its data, curves and a sample render.

## Accuracy

The app must produce what upstream spektrafilm produces. `reference/accuracy/` renders the same inputs with the helper and with upstream Python at the pinned commit, and compares them in CIE ΔE 2000:

| Check                                                                                     | Result                                                     |
| ----------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| Every upstream stock, both test raws, sRGB and ProPhoto, plus a synthetic chart, no grain | mean ΔE00 0.0000 to 0.0002                                 |
| Grain on flat patches at 36, 56 and 70 mm                                                 | RMS 0.98 to 1.02 of upstream's                             |
| The app's locked exposure for each metering method                                        | matches upstream's auto exposure                           |
| Preview, drag preview, thumbnails and loupe against the full render                       | within set limits                                          |
| Saved TIFF                                                                                | 16-bit, ProPhoto ICC profile embedded                      |
| Stocks upstream does not have                                                             | render sanely, B&W stays neutral, recorded for regressions |

Repeat renders are bit-identical on both engines, so the gated run (`just accuracy`) can flag any change against an accepted baseline. `just accuracy-triage` names the stage where the engines part ways, and `just accuracy-engine-diff` compares two helper builds before the engine is updated.

A separate check, `just datasheets`, compares Kodak Portra 400's profile with Kodak's own published curves. Its verdict is inconclusive for now: the Status M densitometer data available cannot reproduce Kodak's own numbers closely enough.

## Your files and privacy

- **Everything runs locally.** No image, metadata or telemetry leaves your Mac.
- **The only network request** is the update check, if you allow it or ask for it: one anonymous request to GitHub for this project's releases. Nothing about you, your images or your use of the app is sent.
- **Your raw files are only read.** Grain Bridge never writes, moves or deletes them.
- **Results never overwrite your files.** Each gets a new name. The one exception is the TIFF Capture One's Edit With or Lightroom Classic's Edit In has just made for Grain Bridge, which your editor expects back, and that same file again when you change its look later. A TIFF older than two minutes opens for viewing only, so an existing master is never changed. If your editor changes the file while Grain Bridge has it open, Apply stops and asks you to send it again.
- **Temporary files** (exports, previews, loupe crops) live in Grain Bridge's own folders and are deleted when an image closes or the app quits.

| What                                     | Where                                                        |
| ---------------------------------------- | ------------------------------------------------------------ |
| Render records (for re-edit) and presets | `~/Library/Application Support/Grain Bridge/`                |
| Exports while an image is open           | `~/Library/Caches/studio.doubletree.grainbridge/exports/`    |
| Results waiting for a catalog import     | `~/Pictures/Grain Bridge/`                                   |
| Settings                                 | Grain Bridge's preferences (`studio.doubletree.grainbridge`) |

## Troubleshooting

| Problem                                                        | Fix                                                                                                                                                                                                         |
| -------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The Grain Bridge entries are not in Capture One's Scripts menu | Open Grain Bridge once, then restart Capture One.                                                                                                                                                     |
| Grain Bridge is not under right-click Open With                | Allow it in **Capture One > Settings > Plugins > Open With Menu**.                                                                                                                                          |
| Grain Bridge is not under Lightroom Classic's Edit In           | Restart Lightroom Classic. If it is still missing, add it by hand (see Set up Lightroom Classic).                                                                                                          |
| "… has no ProPhoto RGB, Adobe RGB or sRGB profile" or "must be RGB, 8 or 16 bits" | Set the editor's hand-over to TIFF, RGB, 16 bits, ProPhoto (Capture One: in the Edit With dialog, ICC Profile **Show All > ProPhoto**).                                                       |
| "… opens for viewing only"                                     | The TIFF was not just made for this edit. Send the photo again with Edit With or Edit In.                                                                                                                  |
| A result opens without its look, or on top of the old film       | Its pre-film copy is gone (the result was renamed or moved while Grain Bridge was closed). Send the original photo again with Edit With or Edit In.                                                       |
| "Not allowed to control Capture One"                           | Allow Grain Bridge in System Settings > Privacy & Security > Automation. If it is not listed, run `tccutil reset AppleEvents studio.doubletree.grainbridge` and open an image again to get the prompt back. |
| Opening from a catalog fails at the export                     | Set an output location in Capture One's Process tab.                                                                                                                                                        |
| The white balance note says it fell back to as shot            | The note gives the reason. Open the image from its Capture One edit if the colour matters for that image.                                                                                                   |
| A result does not appear in a session                          | Browse the session's Capture folder in Capture One once; it lists new files only after it has looked at the folder.                                                                                         |

## Uninstall

1. Quit Grain Bridge and delete it from Applications. If you used the installer, also run `sudo pkgutil --forget studio.doubletree.grainbridge.pkg` to remove its install record.
2. Remove the Scripts menu entries: the Grain Bridge files and the **Grain Bridge presets** folder in `~/Library/Scripts/Capture One Scripts/`. For Lightroom Classic, delete `Grain Bridge.lrtemplate` in `~/Library/Application Support/Adobe/Lightroom/External Editor Presets/` after removing the app (a running Grain Bridge puts it back).
3. Delete its data, if you no longer want your presets and re-edit records:
   ```sh
   rm -rf ~/Library/Application\ Support/Grain\ Bridge ~/Library/Caches/studio.doubletree.grainbridge
   defaults delete studio.doubletree.grainbridge
   ```
4. `~/Pictures/Grain Bridge/` holds only results waiting for a catalog import. Check it is empty before deleting it.

Results you applied stay in your Capture One sessions and catalogs and your Lightroom Classic catalog.

## Development

### Repository layout

| Path           | Contents                                                                                                                                             |
| -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| `mac/`         | The SwiftUI app (`Sources/GrainBridge`), its tests, the app icon (`Assets/`), build and release scripts, and the manual test checklist (`MANUAL.md`) |
| `applescript/` | The scripts that drive Capture One                                                                                                                   |
| `reference/`   | Upstream spektrafilm in Python at a pinned commit, the accuracy suite (`accuracy/`), the datasheet check (`datasheets/`) and the stock guide         |
| `vendor/negs`  | The Negs engine, a git submodule at a pinned commit                                                                                                  |
| `docs/`        | Local working notes, not in the repository: decisions, the build plan, dated measurements, and the reports the accuracy suite and stock guide write  |

### Commands

| Command                         | What it does                                                         |
| ------------------------------- | -------------------------------------------------------------------- |
| `just setup-mac`                | Fetch and build the pinned engine, set up the Python reference       |
| `just app`                      | Build and open the dev app                                           |
| `just test`                     | App tests, then the quick accuracy tier (needs `test_raws/`)         |
| `just test-mac`                 | App tests only                                                       |
| `just accuracy`                 | The full gated accuracy suite, with a report in `docs/measurements/` |
| `just accuracy-accept`          | Run the full suite and, if it all passes, make it the new baseline   |
| `just accuracy-triage <film>`   | Find the stage where the helper and upstream differ                  |
| `just accuracy-engine-diff ...` | Compare two helper builds before updating the engine                 |
| `just datasheets`               | Portra 400's profile against Kodak's datasheet                       |
| `just stock-guide`              | Write the stock guide                                                |
| `just install-c1-script`        | Install the Capture One Scripts menu entries                         |
| `just release <version>`        | Signed, notarized installer pkg                                      |
| `just publish <version>`        | Build the pkg, tag, push and publish it as a GitHub release (commit first; `--prerelease` for a beta) |

The accuracy suite and some app tests need test raws in `test_raws/` (not in the repository). Live tests that drive Capture One are opt-in with `GRAINBRIDGE_LIVE_C1=1` and run only on throwaway Capture One documents.

### Rules the project keeps

- Upstream spektrafilm is the source of truth. Its code and profile data are never edited or forked here; missing features become upstream proposals.
- The app talks to the engine only through the helper's public protocol.
- The stock list comes from the helper at runtime; no stock lists are hard-coded.
- Your files are never overwritten, and nothing leaves the machine.

## Known limitations

- macOS on Apple Silicon only. Windows and Lightroom (the cloud version) are out of scope for now. There is no standalone mode: to use spektrafilm without Capture One or Lightroom Classic, use [Negs](https://github.com/noahhaasis/negs).
- Capture One Pro is needed for AppleScript.
- Edit With and Edit In develop from your editor's 16-bit TIFF, so highlights above white are clipped there, as on the Capture One edit route.
- A TIFF stored rotated (with an orientation tag) is refused. Both editors' Edit With and Edit In copies are upright.
- The raw route works only for cameras the helper's raw decoders know. Other raws open from their Capture One edit, without the raw's extra highlight range.
- Highlights above white are clipped on the Capture One edit route. Use the raw route to keep them.
- On the raw route, Capture One's local adjustments, curves, grading, noise reduction and lens corrections do not reach the film. No lens correction is applied on that route.
- Zoom beyond about 1.8× shows the helper's 12-megapixel preview magnified. Use the grain loupe for a true 100% view.
- Strength works only on photos sent with Edit With or Edit In. On the raw route and the Capture One edit route it is hidden: the engine cannot save a full-resolution original there, and the Capture One edit is a flat Linear Response export, not your look.
- The grain loupe shows the film at full strength.
- Diffusion uses the Black Pro-Mist family only.
- Glare varies slightly between renders, so the same look applied twice is not guaranteed to be pixel-identical.

## Contributing and bug reports

Report bugs and ideas in [GitHub issues](https://github.com/foresthpark/grainbridge/issues). Include the output of **Help > Copy diagnostics**: versions, setup and timings, with no file names or paths.

- **App and Capture One problems** belong here. Run `just test` before sending a pull request.
- **How a film renders** is the engine's and the profiles' job. Report a difference from upstream spektrafilm here, with the stock and settings, since the accuracy suite should catch it. Report a problem with the film model itself to [spektrafilm](https://github.com/andreavolpato/spektrafilm/issues), and one in the GPU port or the Negs-built profiles to [Negs](https://github.com/noahhaasis/negs/issues).
- Contributions are accepted under GPL-3.0-only, the licence of the project.

## Credits and licences

Grain Bridge connects other people's work to Capture One.

- **[spektrafilm](https://github.com/andreavolpato/spektrafilm)** by Andrea Volpato: the spectral film and print model and its profiles. Code GPL-3.0, profiles CC BY-SA 4.0.
- **[Negs](https://github.com/noahhaasis/negs)** by Noah Haasis, with contributions from yosoyelchris: the GPU engine and helper, and the Negs-built profiles. GPL-3.0, profiles CC BY-SA 4.0.
- **[spektrafilm-rs](https://github.com/turbasvin/spektrafilm-rs)** by turbasvin: the Rust port Negs builds on. GPL-3.0.
- **[Fotufilm](https://fotufilm.com)** profiles by MUAStudio Inc., converted for Negs. CC BY-SA 4.0.
- **[rawler](https://github.com/dnglab/dnglab)** (LGPL-2.1) and **[LibRaw](https://www.libraw.org)** (LGPL-2.1 or CDDL-1.0): raw decoding inside the helper, with Apple RAW.

Grain Bridge is free software under the [GNU GPL version 3 only](LICENSE) (GPL-3.0-only), the licence of the Negs engine it ships and the code it ports from it. Attribution details are in [NOTICE](NOTICE), and the app shows every licence text under **Grain Bridge > Show licences**.

Grain Bridge is an independent project. It is not made, endorsed or supported by Capture One A/S or by the authors of spektrafilm. Capture One is a trademark of Capture One A/S. Kodak, Fujifilm, Ilford and other film names are trademarks of their owners and are used only to identify the film types the profiles simulate.
