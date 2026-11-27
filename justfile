# Dev commands. Run `just` to list them.
default:
    @just --list

# Python worker for the Tauri app (removed at the native app cutover).
setup:
    uv sync --project worker

test:
    uv run --project worker pytest tests

# Native app: fetch the pinned Negs engine and build its helper.
setup-mac:
    git submodule update --init --depth 1 vendor/negs
    cd vendor/negs && cargo build --release -p spektrafilm-native
    uv sync --project reference

# Build and open the dev app bundle.
app:
    mac/make_app.sh
    open "mac/build/Film Bridge.app"

test-mac:
    cd mac && swift test

# Native engine against upstream Python at the pinned SHA (about 10 min; needs test_raws/).
test-parity:
    uv run --project reference pytest reference/test_parity.py -q

# Guide to every stock the pinned engine ships: what defines it, its numbers and a sample render.
stock-guide:
    uv run --project reference python reference/stock_guide.py
