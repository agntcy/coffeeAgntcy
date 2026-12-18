"""Serve the recordings of a project as a fake model proxy, until interrupted.

    python -m llm_testkit.proxy_cli <recordings dir> [--port N] [--host H]
                                    [--mode modal|sample] [--seed N]

Prints the environment to give to an application (or a manual run of the UI)
so it asks this proxy and not the real model. The proxy calls no model.
Exit code: 0 after an interrupt, 2 for an unusable directory.
"""

from __future__ import annotations

import argparse
import secrets
import sys
import threading
from collections.abc import Callable
from pathlib import Path

from llm_testkit.proxy import ReplayProxy
from llm_testkit.replay import MODES, ReplaySet


def _wait_for_interrupt() -> None:
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


def main(argv: list[str] | None = None, wait: Callable[[], None] = _wait_for_interrupt) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("recordings", type=Path)
    parser.add_argument("--port", type=int, default=0, help="default: a free port")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--mode", choices=MODES, default="modal")
    parser.add_argument("--seed", type=int)
    parser.add_argument("--log-requests", action="store_true", help="print each request with its status")
    parser.add_argument("--token", help="the API key to accept (default: a random one)")
    args = parser.parse_args(argv)

    if not args.recordings.is_dir() or not any(args.recordings.glob("*.json")):
        print(f"error: no recordings in {args.recordings}", file=sys.stderr)
        return 2
    replay = ReplaySet.from_directory(args.recordings)
    token = args.token or secrets.token_hex(8)
    with ReplayProxy(
        replay, mode=args.mode, seed=args.seed, host=args.host, port=args.port, token=token
    ) as proxy:
        if args.log_requests:
            proxy.access_log = lambda line: print(line, flush=True)
        print(f"replaying {len(replay)} recorded requests ({args.mode})", flush=True)
        print(f"export LITELLM_PROXY_BASE_URL={proxy.url}", flush=True)
        print(f"export LITELLM_PROXY_API_KEY={token}", flush=True)
        if len(replay.models) == 1:
            print(f"export LLM_MODEL={next(iter(replay.models))}", flush=True)
        wait()
        for message in proxy.unknown:
            print(f"unknown request: {message}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
