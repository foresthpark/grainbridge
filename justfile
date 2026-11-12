# Dev commands. Run `just` to list them.
default:
    @just --list

setup:
    uv sync --project worker

test:
    uv run --project worker pytest tests
