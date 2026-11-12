import subprocess
import sys

from spektrafilm.profiles.io import list_profiles, load_profile

MIN_PROFILE_COUNT = 28
GUI_PACKAGES = ("PySide6", "napari", "qtpy")


def test_every_upstream_profile_loads():
    slugs = list_profiles()
    assert len(slugs) >= MIN_PROFILE_COUNT
    for slug in slugs:
        load_profile(slug)


def test_importing_spektrafilm_does_not_import_gui_packages():
    probe = (
        "import sys, spektrafilm;"
        f"print([m for m in {GUI_PACKAGES!r} if m in sys.modules])"
    )
    result = subprocess.run([sys.executable, "-c", probe], capture_output=True, text=True, check=True)
    assert result.stdout.strip().splitlines()[-1] == "[]"
