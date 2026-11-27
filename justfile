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
    open "mac/build/Film Bridge.app"

# Adds "Open in Film Bridge" to Capture One's Scripts menu (Capture One may need a restart to list it).
install-c1-script:
    mkdir -p "$HOME/Library/Scripts/Capture One Scripts"
    osacompile -o "$HOME/Library/Scripts/Capture One Scripts/Open in Film Bridge.scpt" "mac/capture-one/Open in Film Bridge.applescript"

test-mac:
    cd mac && swift test

# Everything: the app's tests, then the engine against upstream (needs test_raws/).
test: test-mac test-parity

# Native engine against upstream Python at the pinned SHA (about 10 min; needs test_raws/).
test-parity:
    uv run --project reference pytest reference/test_parity.py -q

# Guide to every stock the pinned engine ships: what defines it, its numbers and a sample render.
stock-guide:
    uv run --project reference python reference/stock_guide.py
