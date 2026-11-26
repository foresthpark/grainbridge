"""Unix socket server. One JSON object per line in, one per line out. One job at a time."""

import asyncio
import json
import os
import traceback

from spektrafilm.profiles.io import list_profiles, load_profile

from sfworker.engine import Engine
from sfworker.imageio import UnsupportedImage
from sfworker.looks import InvalidLook

PROTOCOL_VERSION = 1
DEFAULT_IDLE_MINUTES = 15
WARMUP_PIXELS = 64
MAX_SOCKET_PATH_BYTES = 103  # macOS sockaddr_un limit


class Server:
    def __init__(self, socket_path, idle_minutes=DEFAULT_IDLE_MINUTES):
        self._socket_path = socket_path
        self._idle_seconds = idle_minutes * 60
        self._engine = Engine()
        self._job_lock = asyncio.Lock()
        self._stop = asyncio.Event()
        self._idle_timer = None

    async def run(self):
        if len(os.fsencode(self._socket_path)) > MAX_SOCKET_PATH_BYTES:
            raise ValueError(f"Socket path is longer than {MAX_SOCKET_PATH_BYTES} bytes: {self._socket_path}")
        if os.path.exists(self._socket_path):
            os.unlink(self._socket_path)
        server = await asyncio.start_unix_server(self._handle_connection, path=self._socket_path)
        os.chmod(self._socket_path, 0o600)
        self._reset_idle_timer()
        await self._stop.wait()
        server.close()  # removes the socket file; not wait_closed(), which blocks while a client stays connected

    def _reset_idle_timer(self):
        if self._idle_timer:
            self._idle_timer.cancel()
        self._idle_timer = asyncio.get_running_loop().call_later(self._idle_seconds, self._stop.set)

    async def _handle_connection(self, reader, writer):
        try:
            while line := await reader.readline():
                self._reset_idle_timer()
                reply = await self._handle_line(line)
                writer.write((json.dumps(reply) + "\n").encode())
                await writer.drain()
        finally:
            writer.close()

    async def _handle_line(self, line):
        try:
            request = json.loads(line)
            request_id = request["id"]
        except (json.JSONDecodeError, KeyError, TypeError):
            return _error(None, "bad_request", "Each line must be a JSON object with an id")
        if request.get("v") != PROTOCOL_VERSION:
            return _error(request_id, "protocol_mismatch", f"Worker speaks protocol {PROTOCOL_VERSION}, request sent {request.get('v')}")
        try:
            async with self._job_lock:
                result = await asyncio.to_thread(self._dispatch, request)
            return {"v": PROTOCOL_VERSION, "id": request_id, "ok": True, **result}
        except (InvalidLook, UnsupportedImage, KeyError, ValueError) as error:
            traceback.print_exc()  # lands in the worker log
            return _error(request_id, "invalid_request", str(error))
        except Exception as error:  # report anything else instead of killing the worker
            traceback.print_exc()
            return _error(request_id, "render_failed", f"{type(error).__name__}: {error}")

    def _dispatch(self, request):
        op = request.get("op")
        if op == "hello":
            return {"protocol": PROTOCOL_VERSION, "pid": os.getpid()}
        if op == "list_profiles":
            return {"profiles": [_profile_summary(slug) for slug in list_profiles()]}
        if op == "warmup":
            return self._warmup()
        if op == "open_image":
            return self._engine.open_image(request["path"], request.get("input_is_linear", False))
        if op == "close_image":
            self._engine.close_image(request["image"])
            return {}
        if op == "render":
            return self._engine.render(
                request["image"], request["look"], request["mode"], request["out_path"],
                long_edge=request.get("long_edge"), crop_fraction=request.get("crop_fraction", 1.0),
            )
        if op == "shutdown":
            self._stop.set()
            return {}
        raise ValueError(f"Unknown op: {op}")

    def _warmup(self):
        """Compile or load numba kernels so the first real render is not slow."""
        import numpy as np
        from spektrafilm import Simulator, digest_params, init_params

        Simulator(digest_params(init_params())).process(np.full((WARMUP_PIXELS, WARMUP_PIXELS, 3), 0.18))
        return {}


def _profile_summary(slug):
    info = load_profile(slug).info
    return {
        "slug": slug, "name": info.name, "type": info.type, "support": info.support, "stage": info.stage,
        "use": info.use, "target_print": info.target_print,
    }


def _error(request_id, code, message):
    return {"v": PROTOCOL_VERSION, "id": request_id, "ok": False, "error": {"code": code, "message": message}}
