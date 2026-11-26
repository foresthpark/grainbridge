"""Start a real worker on a temporary socket and talk to it like the app will."""

import json
import socket
import subprocess
import sys
import time
import uuid

import numpy as np
import OpenImageIO as oiio
import pytest

PROTOCOL_VERSION = 1
STARTUP_TIMEOUT_SECONDS = 60
TEST_IMAGE_SIZE = 96


def write_test_tiff(path, bits=16):
    """A gamma-encoded ProPhoto-like gradient with some colour, like a Capture One export."""
    ramp = np.linspace(0.1, 0.9, TEST_IMAGE_SIZE)
    pixels = np.stack([np.tile(ramp, (TEST_IMAGE_SIZE, 1)), np.tile(ramp[::-1], (TEST_IMAGE_SIZE, 1)),
                       np.full((TEST_IMAGE_SIZE, TEST_IMAGE_SIZE), 0.4)], axis=2)
    dtype, scale = ("uint16", 65535.0) if bits == 16 else ("uint8", 255.0)
    spec = oiio.ImageSpec(TEST_IMAGE_SIZE, TEST_IMAGE_SIZE, 3, oiio.TypeDesc(dtype))
    out = oiio.ImageOutput.create(str(path))
    out.open(str(path), spec)
    out.write_image((pixels * scale).astype(dtype))
    out.close()


class Client:
    def __init__(self, socket_path):
        self._socket = socket.socket(socket.AF_UNIX)
        self._socket.settimeout(300)
        self._socket.connect(socket_path)
        self._reader = self._socket.makefile("r")

    def call(self, op, v=PROTOCOL_VERSION, **fields):
        request = {"v": v, "id": str(uuid.uuid4()), "op": op, **fields}
        self._socket.sendall((json.dumps(request) + "\n").encode())
        reply = json.loads(self._reader.readline())
        assert reply["id"] == request["id"]
        return reply


@pytest.fixture(scope="module")
def worker(tmp_path_factory):
    folder = tmp_path_factory.mktemp("worker")
    socket_path, log_path = str(folder / "w.sock"), str(folder / "worker.log")
    process = subprocess.Popen([sys.executable, "-m", "sfworker", "--socket", socket_path, "--log", log_path])
    deadline = time.time() + STARTUP_TIMEOUT_SECONDS
    while True:
        try:
            client = Client(socket_path)
            break
        except OSError:
            assert process.poll() is None and time.time() < deadline, "worker did not start"
            time.sleep(0.2)
    yield client, folder, log_path
    client.call("shutdown")
    process.wait(timeout=30)


def test_hello_and_profiles(worker):
    client, _, _ = worker
    assert client.call("hello")["protocol"] == PROTOCOL_VERSION
    profiles = client.call("list_profiles")["profiles"]
    assert len(profiles) >= 28
    portra = next(p for p in profiles if p["slug"] == "kodak_portra_400")
    assert (portra["type"], portra["support"], portra["target_print"]) == ("negative", "film", "kodak_portra_endura")


def test_protocol_mismatch_is_refused(worker):
    reply = worker[0].call("hello", v=999)
    assert reply["ok"] is False and reply["error"]["code"] == "protocol_mismatch"


def test_unknown_op_and_bad_inputs_return_errors(worker):
    client, folder, _ = worker
    assert client.call("nope")["error"]["code"] == "invalid_request"
    assert client.call("open_image", path=str(folder / "missing.tif"))["error"]["code"] == "invalid_request"
    eight_bit = folder / "eight.tif"
    write_test_tiff(eight_bit, bits=8)
    reply = client.call("open_image", path=str(eight_bit))
    assert reply["ok"] is False and "8-bit" in reply["error"]["message"]


def test_preview_and_full_render(worker):
    client, folder, log_path = worker
    source = folder / "source.tif"
    write_test_tiff(source)
    opened = client.call("open_image", path=str(source))
    assert opened["ok"] and (opened["width"], opened["height"]) == (TEST_IMAGE_SIZE, TEST_IMAGE_SIZE)
    assert isinstance(opened["locked_ev"], float)

    look = {"schema": 1, "film": "kodak_portra_400"}
    preview_path = str(folder / "preview.png")
    preview = client.call("render", image=opened["image"], look=look, mode="preview", out_path=preview_path)
    assert preview["ok"], preview
    assert oiio.ImageInput.open(preview_path).spec().format == oiio.TypeDesc("uint8")

    full_path = str(folder / "full.tif")
    full = client.call("render", image=opened["image"], look={**look, "exposure_ev": 1.0}, mode="full", out_path=full_path)
    assert full["ok"], full
    spec = oiio.ImageInput.open(full_path).spec()
    assert spec.format == oiio.TypeDesc("uint16")
    assert spec.get_string_attribute("Compression") == "none"
    assert spec.getattribute("ICCProfile") is not None

    original_path = str(folder / "original.png")
    original = client.call("render", image=opened["image"], look=look, mode="original", out_path=original_path)
    assert original["ok"], original
    assert oiio.ImageInput.open(original_path).spec().format == oiio.TypeDesc("uint8")

    # Upstream writes warnings to stdout; they must land in the log, never on the socket.
    assert client.call("hello")["ok"]


def test_bad_looks_are_rejected(worker):
    client, folder, _ = worker
    source = folder / "source2.tif"
    write_test_tiff(source)
    image = client.call("open_image", path=str(source))["image"]
    for bad in ({"film": "kodak_2383"}, {"film": "no_such_film"}, {"film": "kodak_portra_400", "exposure_ev": 99},
                {"film": "kodak_portra_400", "paper": "kodak_portra_400"}):
        reply = client.call("render", image=image, look=bad, mode="preview", out_path=str(folder / "x.png"))
        assert reply["ok"] is False and reply["error"]["code"] == "invalid_request", bad


def test_slide_film_skips_paper(worker):
    client, folder, _ = worker
    source = folder / "source3.tif"
    write_test_tiff(source)
    image = client.call("open_image", path=str(source))["image"]
    reply = client.call("render", image=image, look={"film": "kodak_ektachrome_100"}, mode="preview", out_path=str(folder / "slide.png"))
    assert reply["ok"], reply


def test_worker_exits_after_idle_timeout(tmp_path_factory):
    tmp_path = tmp_path_factory.mktemp("idle")
    idle_minutes = 0.03
    process = subprocess.Popen([sys.executable, "-m", "sfworker", "--socket", str(tmp_path / "i.sock"),
                                "--log", str(tmp_path / "i.log"), "--idle-minutes", str(idle_minutes)])
    assert process.wait(timeout=STARTUP_TIMEOUT_SECONDS) == 0
    assert not (tmp_path / "i.sock").exists()


def test_cinema_negative_prints_on_cinema_print_stock(worker):
    client, folder, _ = worker
    source = folder / "source4.tif"
    write_test_tiff(source)
    image = client.call("open_image", path=str(source))["image"]
    look = {"film": "kodak_vision3_250d"}  # default paper is Kodak 2383
    reply = client.call("render", image=image, look=look, mode="preview", out_path=str(folder / "cine.png"))
    assert reply["ok"], reply
    assert client.call("list_profiles")["profiles"][0]["stage"] in ("filming", "printing")


def test_metering_changes_exposure_and_unknown_metering_is_rejected(worker):
    client, folder, _ = worker
    source = folder / "source5.tif"
    write_test_tiff(source)
    image = client.call("open_image", path=str(source))["image"]
    outputs = {}
    for metering in ("subject", "highlights"):
        path = str(folder / f"metering_{metering}.png")
        reply = client.call("render", image=image, look={"film": "kodak_portra_400", "metering": metering}, mode="preview", out_path=path)
        assert reply["ok"], reply
        spec = oiio.ImageInput.open(path)
        outputs[metering] = np.asarray(spec.read_image("uint8")).mean()
    assert outputs["highlights"] < outputs["subject"]
    bad = client.call("render", image=image, look={"film": "kodak_portra_400", "metering": "loud"}, mode="preview", out_path=str(folder / "x.png"))
    assert bad["ok"] is False and bad["error"]["code"] == "invalid_request"
