# Dev commands. Run `just` to list them.
default:
    @just --list

# Native app: fetch the pinned Negs engine and build its helper.
setup-mac:
    git submodule update --init --depth 1 vendor/negs
    cd vendor/negs && cargo build --release -p spektrafilm-native
    uv sync --project reference

# Build and open the dev app bundle.
app:
    mac/make_app.sh
    open "mac/build/Grain Bridge.app"

# Signed, notarized installer pkg for other Macs (needs the Developer ID certificates and notary credentials; see mac/release.sh).
release version="0.1.0":
    VERSION={{version}} mac/release.sh

# Builds the release pkg and publishes it as a GitHub release: tags HEAD v<version>, pushes, uploads the pkg.
# Commit first: the tag must be the exact source the pkg was built from (GPL). Add --prerelease for a beta build.
publish version *flags:
    test -z "$(git status --porcelain)" || { echo "Commit your changes first: the release tag must match the pkg's source."; exit 1; }
    VERSION={{version}} mac/release.sh
    git tag -a v{{version}} -m "Grain Bridge {{version}}"
    git push origin HEAD v{{version}}
    gh release create v{{version}} mac/build/Grain-Bridge-{{version}}.pkg --title "Grain Bridge {{version}}" --generate-notes {{flags}}

# Adds "Open raw in Grain Bridge" and "Open Capture One edit in Grain Bridge" to Capture One's Scripts menu (Capture One may need a restart to list it).
install-c1-script:
    mkdir -p "$HOME/Library/Scripts/Capture One Scripts"
    # Entries of the earlier names (Film Bridge, then Spektra Bridge, 2026-11-28) open URL schemes nothing handles now.
    for name in "Film Bridge" "Spektra Bridge"; do rm -rf "$HOME/Library/Scripts/Capture One Scripts/Open in $name.scpt" "$HOME/Library/Scripts/Capture One Scripts/Open raw in $name.scpt" "$HOME/Library/Scripts/Capture One Scripts/Open Capture One edit in $name.scpt" "$HOME/Library/Scripts/Capture One Scripts/$name presets"; done
    osacompile -o "$HOME/Library/Scripts/Capture One Scripts/Open raw in Grain Bridge.scpt" "mac/capture-one/Open raw in Grain Bridge.applescript"
    osacompile -o "$HOME/Library/Scripts/Capture One Scripts/Open Capture One edit in Grain Bridge.scpt" "mac/capture-one/Open Capture One edit in Grain Bridge.applescript"

test-mac:
    cd mac && swift test

# The app's tests, then the quick accuracy tier (needs test_raws/).
test: test-mac accuracy-quick

# Five cases of the engine against upstream: four stocks without grain and one with, Canon, sRGB.
accuracy-quick *args:
    uv run --project reference pytest reference/accuracy -q -k "(without_grain and Canon and sRGB) or (grain_matches and Canon and portra_400)" {{args}}

# The full accuracy suite against upstream Python at the pinned SHA, gated: missing inputs fail, every baseline case
# must run and no metric may get worse than reference/accuracy-baseline.json. Writes a report to docs/measurements/.
# Upstream renders are cached in test_raws/parity-cache/ (about 10 min warm, 1 h cold); --refresh-reference renders again.
accuracy *args:
    uv run --project reference pytest reference/accuracy -q --gate {{args}}

# Runs the whole gated suite and, only if it all passes, makes this run the new baseline. Run after reviewing a report.
accuracy-accept:
    uv run --project reference pytest reference/accuracy -q --accept

# Names the stage where the helper and upstream part ways for one case, e.g. `just accuracy-triage kodak_portra_400 --paper kodak_portra_endura`.
accuracy-triage *args:
    uv run --project reference python reference/accuracy/triage.py {{args}}

# Before bumping vendor/negs: old build vs new build pixel for pixel, then the gated suite on the new build.
accuracy-engine-diff old_helper old_data new_helper new_data:
    uv run --project reference python reference/accuracy/engine_diff.py {{old_helper}} {{old_data}} {{new_helper}} {{new_data}}
    GRAINBRIDGE_HELPER={{new_helper}} GRAINBRIDGE_DATA={{new_data}} uv run --project reference pytest reference/accuracy -q --gate

# Film character controls against upstream, and that each changes the render (Canon only; IMPLEMENTATION Step 26).
accuracy-controls *args:
    uv run --project reference pytest reference/accuracy/test_controls.py -q -s -k Canon {{args}}

# The original 24 parity cases (2026-11-26).
test-parity *args:
    uv run --project reference pytest reference/accuracy/test_engine.py -q {{args}}

# Kodak Portra 400's stored profile against Kodak's datasheet (reference/datasheets/portra_400/README.md).
datasheets:
    uv run --project reference pytest reference/datasheets -q -s -rx

# Guide to every stock the pinned engine ships: what defines it, its numbers and a sample render.
stock-guide:
    uv run --project reference python reference/stock_guide.py
