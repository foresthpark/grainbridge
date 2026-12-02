# Manual test checklist

Run these on the throwaway documents only (`c1-spike` session, `c1-spike-catalog`). Build first with `just app`, and run `just install-c1-script` once.

## Open

- [ ] Select one raw. Open it with ⌘O, then again from Capture One's **Scripts > Open raw in Grain Bridge** and **Scripts > Open Capture One edit in Grain Bridge**. The name and size show in the toolbar.
- [x] Right-click the selected raw in Capture One, then **Open With > Grain Bridge** (allow Grain Bridge once in Capture One > Settings > Plugins > Open With Menu; checked 2026-11-28). It opens the same way as the Scripts menu. Grain Bridge does not become the default app for raws or TIFFs in Finder.
- [x] Edit With (checked 2026-11-28 in `c1-spike-catalog`): right-click a raw, **Edit With > Grain Bridge**, Apply. Capture One's TIFF shows the film, no new Recent Imports entry, no `_sf_` file.
- [x] Edit With from TIFF pixels (checked 2026-11-30): **Edit With > Grain Bridge** with TIFF 16 bit ProPhoto. The Before view matches Capture One's view, adjustments and crop included. Apply: Capture One's TIFF shows the film.
- [x] Lightroom Classic (checked 2026-11-30): **Edit In > Grain Bridge > Edit a Copy with Lightroom Adjustments**, Apply: the copy shows the film in Lightroom without an import.
- [ ] Edit With and Edit In, Apply a second look: the same TIFF changes to the second look alone, not both stacked.
- [ ] After Apply, the TIFF keeps the host's keywords, rating, copyright and resolution (check with Metadata in the host or `exiftool`).
- [ ] Change the TIFF's metadata in the host after opening, then Apply: Grain Bridge refuses and says to send it again; the file is unchanged.
- [ ] Open With on an existing TIFF older than two minutes while Capture One is not running: it opens with Apply refused, and the TIFF is unchanged.
- [ ] Fresh install with Lightroom Classic run once: **Edit In** lists Grain Bridge without any setup, and the copy is 16-bit ProPhoto.
- [ ] Installer preset: delete `Grain Bridge.lrtemplate` from Lightroom's External Editor Presets, run the pkg, restart Lightroom. Grain Bridge is under **Edit In**; the copy is 16-bit ProPhoto (`sips -g bitsPerSample -g profile`).
- [ ] Several at once, Lightroom: select 3 photos, **Edit In > Grain Bridge > Edit a Copy with Lightroom Adjustments**. The first opens, the batch sheet lists 3; **Apply to 3 images** writes the film into all 3 copies.
- [ ] Several at once, Capture One: select 2 variants, **Edit With > Grain Bridge**. Same as above.
- [ ] Re-edit, Lightroom: on a result, **Edit In > Grain Bridge > Edit Original**. The film and settings come back; Apply with another film replaces the look (no film on film) in the same file.
- [ ] Re-edit, Capture One: right-click a result, **Open With > Grain Bridge**. Same as above.
- [ ] Re-edit after changing the result's rating in Lightroom with **Metadata > Save Metadata to File**: Apply asks before replacing it; Cancel leaves the file unchanged.
- [ ] Capture One **Edit With** on a result (a new TIFF of it): the status says the look was restored on the photo as it was before the film. If it opens as a plain hand-over instead, Capture One drops Grain Bridge's XMP tag; note it.
- [ ] Mac without Capture One (another macOS user, or Capture One renamed): the empty window mentions only Lightroom Classic; no Open selected image, no Batch apply, no menu bar icon; Settings has no Open images from.
- [ ] Open a raw with the default (raw). The panel shows "Develop from: Raw file" and a line "White balance matched to Capture One: … (fit good …)". Change the white balance in Capture One, open again: the match follows it. Switch Develop from to Capture One edit: the image reopens from the export.
- [ ] Apply from the raw route. The raw file is unchanged (same size and date), the result appears next to it.
- [ ] Select nothing, then Open. The banner says to select one image.
- [ ] Select two images, then Open. Same message.
- [ ] Quit Capture One, then Open. The banner says Capture One is not running, and Capture One does not launch.
- [ ] Open a result Grain Bridge made. The status says which raw it came from, and the film and settings switch to the ones it was made with.

## Look

- [ ] After Open, every film in the list gets a small render of your photo. Changing exposure, format or grain redraws them.
- [ ] Pick films in each group (Negative, Slide, Cinema, Black and white). The paper follows the film's target print. Slides hide the paper.
- [ ] Stocks not from upstream show a small "Negs" or "Fotufilm" label. A B&W film offers only B&W papers, and a colour film only colour papers. Kodak Double-X prints on Kodak 2302.
- [ ] Apply a B&W look (HP5+). The result is neutral grey and lands next to the original like a colour result.
- [ ] Pick HP5+: **Development** lists Stock default, 6.5, 9.5 and 14 min. 14 min looks harder than 6.5. Only HP5+'s thumbnail redraws.
- [ ] Pin HP5+ at 6.5 and at 14 min and compare them in the grid. Apply at 14 min, reopen the result: 14 min is restored.
- [ ] Switch to FP4+: the time goes back to Stock default. Double-X shows Development and, on Kodak 2302, Print development.
- [ ] A colour film or a slide shows no Development control.
- [ ] Change format, metering, exposure and grain. The lock line under Metering shows the measured EV, and it changes with metering only.
- [ ] Drag exposure. The preview follows quickly and sharpens when you let go.
- [ ] Quit and relaunch. The film, paper, format, metering and grain come back. Exposure is back at 0.

## Compare

- [ ] Hold `\`, and hold the button, to see the original.
- [ ] Use Slide and Side by side views.
- [ ] Zoom 2× and 4× in Result view and scroll around. Detail sharpens after a moment.
- [ ] Turn on the grain loupe. Click around the photo; the box shows where it is. Hold `\` to see the original crop.
- [ ] Pin two or three looks, then open the Compare grid. Click a cell to switch to that look. Remove one with a right-click. Reopen the image; the pins are still there.
- [ ] Turn on the grain loupe with looks pinned. Each grid cell shows the same 100% crop in its look. Click the photo in Result view, and every cell follows.

## Apply

- [ ] Apply in the session. The result appears in Capture One next to the source, named `<raw>_sf_<film>.tif`. The original variant is unchanged.
- [ ] Apply in the catalog. Same, after Capture One's import. The result is also in the **Grain Bridge** album, made the first time.
- [ ] Apply the same look twice. The second result gets `_2` and nothing is overwritten.

## Presets, quick apply, batch

- [ ] Save as preset. Rename, duplicate, export, import and delete it from the right-click menu in Your presets.
- [ ] With a preset saved, Capture One's **Scripts > Grain Bridge presets** lists it (Capture One may need a restart). Choosing it applies the preset to the selection.
- [ ] The menu bar item lists presets and applies one to the selection.
- [ ] Select three images, then **Batch apply**. Try each exposure option. Cancel one batch part way. Retry failed works.
- [ ] Hide Grain Bridge during a batch. A notification arrives when it finishes.

## Film character and strength

- [ ] Open the Film character section. Each slider changes the preview; a thumbnail redraw follows a print colour change. Double-clicking a name resets that row; **Reset film character** resets all.
- [ ] On Ilford FP4 Plus choose **Filter > Red**: skies darken, overall brightness holds. Switch to Portra 400: Filter is hidden. Back to FP4: Red is still set.
- [ ] On HP5 Plus and Kodachrome, the Print rows are hidden.
- [ ] Apply a preset saved with 0.2.0: Film character goes back to defaults.
- [ ] Lightroom **Edit In** on three photos: set Strength 60% and Halation 1.5×, apply to all. Grain looks as strong as at 100%.
- [ ] Capture One **Edit With**: drag Strength. The preview follows instantly and sharpens when you let go. Thumbnails follow it. The loupe badge says full strength.
- [ ] Open a raw from the Scripts menu with a preset that has strength: no Strength slider; a note says it applies only to Edit With and Edit In.

## Compare and workflow

- [ ] Change film, then ⌘Z: the previous film comes back; ⇧⌘Z goes forward. Type in the stock search, then ⌘Z: the typing is undone. Then move a slider and ⌘Z again: the look is undone (the search field keeps focus but has nothing left to undo). Check that "Turn grain on/off" and the favourite item retitle as you change them.
- [ ] ⌘B swaps between the last two looks; again swaps back.
- [ ] ⌘[ and ⌘] step through papers; ⌘1, ⌘2, ⌘3 set the format; ⌘G toggles grain; ⌘P pins the look. File has no Print item.
- [ ] Right-click a stock, **Add to favourites**: it appears under Favourites at the top with a star; ⌘D toggles the current film. Quit and reopen: still there.
- [ ] Click a pinned paper: it shows "Selected" and a **Use this paper** button top right ("Use this look" when comparing films). The button goes back to the single photo with that paper in use.
- [ ] In the compare grid, **Done** (or Esc) goes back to the single photo; the pins stay pinned and the grid comes back with the Compare grid button.
- [ ] With looks pinned, the grid header says "Comparing N looks: current and M pinned". Columns 2, 3, 4 change the layout (3 by default) and are kept after a relaunch; Export grid uses the same columns.
- [ ] In the compare grid, each caption names the paper first when comparing papers. The pin in use shows "Selected" with a check and an accent outline; hovering another pin outlines it grey; clicking it moves "Selected" there.
- [ ] Portra 400: **Compare papers** (or ⇧⌘P) replaces the grid with four papers, Endura first, and switches to Compare grid. HP5 Plus gives two. Slides show no button.
- [ ] Click between two stocks you just viewed: the second click shows the preview at once, with no "Rendering".
- [ ] Apply a look, then open another photo: it is under **Recent** with a thumbnail; clicking it sets the look. Presets show thumbnails too.
- [ ] With looks pinned, **Export grid…** (or ⇧⌘E) saves a JPEG with each look and its name; it matches the grid, strength included.
- [ ] ⌘I opens **About this film**: type, profile source, datasheet line, print, development, grain and (B&W) filter factors.

- [ ] The title bar reads "Grain Bridge" and the version. Drag the divider right of the stock list: the cursor changes, the list widens up to 480 px and the photo keeps at least 400 px. Quit and reopen: the width is kept.

## Help and About

- [ ] **Help > Copy diagnostics**, then paste. It lists versions, Mac model, session or catalog, how the image was opened, the camera and timings, with no file names or paths (also not in the last error).
- [ ] **Help > Check for updates…** says the version is the latest, or shows the banner with Download, Release notes and Skip this version. Offline, it says GitHub couldn't be reached.
- [ ] Second launch of a fresh install: one question about checking for updates. Either answer is kept; Settings shows it, and it isn't asked again.

- [ ] **Grain Bridge > About Grain Bridge** credits spektrafilm, Negs, spektrafilm-rs, rawler and LibRaw. **Show licences** opens the licence texts.
