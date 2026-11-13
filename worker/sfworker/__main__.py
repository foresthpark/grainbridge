"""Run the worker: python -m sfworker --socket PATH --log PATH"""

import argparse
import asyncio
import os
import sys

from sfworker.server import DEFAULT_IDLE_MINUTES, Server


def send_stdout_and_stderr_to_log(log_path):
    # Upstream prints warnings. Nothing but protocol traffic may reach the socket, and C code writes to fd 1 and 2 too.
    log_fd = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    os.dup2(log_fd, 1)
    os.dup2(log_fd, 2)
    sys.stdout = open(1, "w", buffering=1, closefd=False)
    sys.stderr = open(2, "w", buffering=1, closefd=False)


def main():
    parser = argparse.ArgumentParser(prog="sfworker")
    parser.add_argument("--socket", required=True)
    parser.add_argument("--log", required=True)
    parser.add_argument("--idle-minutes", type=float, default=DEFAULT_IDLE_MINUTES)
    args = parser.parse_args()
    send_stdout_and_stderr_to_log(args.log)
    asyncio.run(Server(args.socket, args.idle_minutes).run())


if __name__ == "__main__":
    main()
