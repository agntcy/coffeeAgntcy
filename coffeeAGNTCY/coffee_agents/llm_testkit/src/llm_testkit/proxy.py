"""OpenAI-compatible proxy for the model, with a record mode and a replay mode.

Every litellm caller of the applications (ChatOpenAI, the ADK callers, the
Brazil farm) posts to ``<base>/chat/completions`` with a bearer key. Pointing
``LITELLM_PROXY_BASE_URL`` at this proxy needs no application change.

Record mode forwards each request to the real model proxy, hands the request
and the final response to a sink, and answers the client. The upstream is
always asked without streaming and without its response cache. A streaming client gets the final message
re-chunked, so the real chunk boundaries are not preserved (design decision 3).

Replay mode answers from recordings and never calls a model. A request without
a recording gets HTTP 422 with the nearest recorded request, and is kept in
``ReplayProxy.unknown`` so a test run can fail even when an application
swallows the error.
"""

from __future__ import annotations

import json
import os
import random
import threading
import urllib.error
import urllib.request
from collections.abc import Callable, Iterator
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from llm_testkit.normalize import normalize_request, request_key
from llm_testkit.replay import MODES, ReplaySession, ReplaySet, UnknownRequest

DUMP_DIR_VARIABLE = "LLM_PROXY_DUMP_DIR"
PATHS = ("/chat/completions", "/v1/chat/completions")
# A client that cannot call the recorder (a browser test) puts a recording in
# scope, and starts a new conversation, with a POST of {"prompt", "reset"}.
SCOPE_PATH = "/llm_testkit/scope"
CONTENT_CHUNK_SIZE = 24
UPSTREAM_TIMEOUT_SECONDS = 300


def sse_events(body: dict, chunk_size: int = CONTENT_CHUNK_SIZE) -> list[str]:
    """The data lines of an SSE stream carrying a final chat completion.

    Always at least three events (role, content, finish), so a stream is never
    a single update, even for a short answer.
    """
    choice = (body.get("choices") or [{}])[0]
    message = choice.get("message") or {}
    base = {
        "id": body.get("id", "chatcmpl-replay"),
        "object": "chat.completion.chunk",
        "created": body.get("created", 0),
        "model": body.get("model"),
    }

    def chunk(delta: dict, finish=None) -> str:
        payload = {**base, "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
        return json.dumps(payload, separators=(",", ":"))

    events = [chunk({"role": "assistant", "content": ""})]
    content = message.get("content") or ""
    for start in range(0, len(content), chunk_size):
        events.append(chunk({"content": content[start : start + chunk_size]}))
    if not content and not message.get("tool_calls"):
        events.append(chunk({"content": ""}))
    calls = message.get("tool_calls") or []
    if calls:
        deltas = [
            {
                "index": index,
                "id": call.get("id"),
                "type": call.get("type", "function"),
                "function": call.get("function"),
            }
            for index, call in enumerate(calls)
        ]
        events.append(chunk({"tool_calls": deltas}))
    events.append(chunk({}, choice.get("finish_reason") or "stop"))
    events.append("[DONE]")
    return events


class _Proxy:
    """The server part both modes share: routes, bearer key, replies."""

    def __init__(self, host: str, port: int, token: str | None) -> None:
        """``host`` is the bind address: 0.0.0.0 lets a container reach the
        proxy. ``token``, when set, is the bearer key every client must send,
        so a proxy that is reachable from outside the loopback never answers
        (or forwards, in record mode) for a stranger."""
        self._token = token
        self.access_log: Callable[[str], None] | None = None
        self.bound_host = host
        proxy = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self) -> None:  # noqa: N802 - http.server API
                proxy._handle(self)

            def log_message(self, format: str, *args) -> None:  # noqa: A002
                if proxy.access_log is not None:
                    proxy.access_log(f"{self.address_string()} {format % args}")

        self._server = ThreadingHTTPServer((host, port), Handler)
        self._server.daemon_threads = True
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)

    @property
    def url(self) -> str:
        """Always a loopback URL: the address the host uses, whatever the bind."""
        return f"http://127.0.0.1:{self._server.server_port}"

    @property
    def port(self) -> int:
        return self._server.server_port

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *exc) -> None:
        self._server.shutdown()
        self._server.server_close()
        self._thread.join()

    # -- request handling ---------------------------------------------------

    def _handle(self, handler: BaseHTTPRequestHandler) -> None:
        if handler.path not in PATHS + (SCOPE_PATH,):
            self._reply(handler, 404, {"error": {"message": f"no route {handler.path}"}})
            return
        length = int(handler.headers.get("content-length", 0))
        body = handler.rfile.read(length)
        if self._token is not None and (
            handler.headers.get("authorization") != f"Bearer {self._token}"
        ):
            self._reply(handler, 401, {"error": {"message": "invalid proxy key"}})
            return
        request = json.loads(body or b"{}")
        if handler.path == SCOPE_PATH:
            self._scope(request.get("prompt"), bool(request.get("reset")))
            self._reply(handler, 200, {})
            return
        self._dump(request)
        status, payload = self._respond(request)
        if status != 200:
            self._reply(handler, status, payload)
        elif request.get("stream"):
            self._stream(handler, payload)
        else:
            self._reply(handler, 200, payload)

    def _dump(self, request: dict) -> None:
        """Debug aid: with LLM_PROXY_DUMP_DIR set, keep the normalized form of
        every request under its key, so two runs can be compared with diff."""
        directory = os.environ.get(DUMP_DIR_VARIABLE)
        if not directory:
            return
        Path(directory).mkdir(parents=True, exist_ok=True)
        path = Path(directory) / f"{request_key(request)}.json"
        path.write_text(
            json.dumps(normalize_request(request), indent=1, sort_keys=True, ensure_ascii=True),
            encoding="utf-8",
        )

    def _respond(self, request: dict) -> tuple[int, dict]:
        raise NotImplementedError

    def _scope(self, prompt: str | None, reset: bool) -> None:
        """Only a replay has a scope: a recording proxy ignores the call."""

    @staticmethod
    def _reply(handler: BaseHTTPRequestHandler, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode()
        handler.send_response(status)
        handler.send_header("content-type", "application/json")
        handler.send_header("content-length", str(len(data)))
        handler.end_headers()
        handler.wfile.write(data)

    @staticmethod
    def _stream(handler: BaseHTTPRequestHandler, payload: dict) -> None:
        handler.send_response(200)
        handler.send_header("content-type", "text/event-stream")
        handler.send_header("cache-control", "no-cache")
        handler.send_header("connection", "close")
        handler.end_headers()
        for event in sse_events(payload):
            handler.wfile.write(f"data: {event}\n\n".encode())
            handler.wfile.flush()
        handler.close_connection = True

class ModelProxy(_Proxy):
    """Record-mode proxy. Use as a context manager."""

    def __init__(
        self,
        upstream_base_url: str,
        upstream_api_key: str,
        sink: Callable[[dict, dict], None],
        host: str = "127.0.0.1",
        port: int = 0,
        token: str | None = None,
    ) -> None:
        super().__init__(host, port, token)
        self._upstream = upstream_base_url.rstrip("/")
        self._key = upstream_api_key
        self._sink = sink

    def _respond(self, request: dict) -> tuple[int, dict]:
        status, payload = self._forward(request)
        if status != 200:
            return status, payload
        try:
            self._sink(request, payload)
        except Exception as error:  # reported to the caller, never swallowed
            return 500, {"error": {"message": f"recording failed: {error}"}}
        return 200, payload

    def _forward(self, request: dict) -> tuple[int, dict]:
        # Ask the upstream to bypass its response cache, in the body and as a
        # header: a caching proxy would answer every sample with the first
        # answer, and the recording would show no variance at all.
        upstream_request = {
            k: v for k, v in request.items() if k not in ("stream", "stream_options")
        }
        upstream_request["cache"] = {"no-cache": True}
        http_request = urllib.request.Request(
            f"{self._upstream}/chat/completions",
            data=json.dumps(upstream_request).encode(),
            headers={
                "content-type": "application/json",
                "authorization": f"Bearer {self._key}",
                "cache-control": "no-cache",
            },
        )
        try:
            with urllib.request.urlopen(
                http_request, timeout=UPSTREAM_TIMEOUT_SECONDS
            ) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            try:
                raw = error.read()
                try:
                    return error.code, json.loads(raw)
                except ValueError:
                    return error.code, {"error": {"message": raw.decode(errors="replace")}}
            finally:
                error.close()

class ReplayProxy(_Proxy):
    """Replay-mode proxy: answers from recordings, calls no model."""

    def __init__(
        self,
        replay: ReplaySet,
        mode: str = "modal",
        seed: int | None = None,
        host: str = "127.0.0.1",
        port: int = 0,
        token: str | None = None,
    ) -> None:
        if mode not in MODES:
            raise ValueError(f"replay mode must be modal or sample, got {mode!r}")
        super().__init__(host, port, token)
        self._replay = replay
        self._mode = mode
        self._rng = random.Random(seed)
        self._session = ReplaySession()
        self._lock = threading.Lock()
        self.unknown: list[str] = []

    def reset(self) -> None:
        """Start a new conversation: forget which recorded samples were followed."""
        with self._lock:
            self._session.reset()

    def set_scope(self, prompt_id: str | None) -> None:
        """Prefer the recording of this prompt when answering."""
        with self._lock:
            self._session.scope = prompt_id

    def _scope(self, prompt: str | None, reset: bool) -> None:
        with self._lock:
            if reset:
                self._session.reset()
            self._session.scope = prompt

    def _respond(self, request: dict) -> tuple[int, dict]:
        try:
            with self._lock:
                return 200, self._replay.respond(
                    request, self._mode, self._rng, self._session
                )
        except UnknownRequest as error:
            with self._lock:
                self.unknown.append(str(error))
            return 422, {
                "error": {"type": "llm_testkit_unknown_request", "message": str(error)}
            }
