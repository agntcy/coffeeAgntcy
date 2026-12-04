"""OpenAI-compatible proxy for the model, with a record mode.

Every litellm caller of the applications (ChatOpenAI, the ADK callers, the
Brazil farm) posts to ``<base>/chat/completions`` with a bearer key. Pointing
``LITELLM_PROXY_BASE_URL`` at this proxy needs no application change.

Record mode forwards each request to the real model proxy, hands the request
and the final response to a sink, and answers the client. The upstream is
always asked without streaming and without its response cache. A streaming client gets the final message
re-chunked, so the real chunk boundaries are not preserved (design decision 3).
"""

from __future__ import annotations

import json
import threading
import urllib.error
import urllib.request
from collections.abc import Callable, Iterator
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PATHS = ("/chat/completions", "/v1/chat/completions")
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


class ModelProxy:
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
        """``host`` is the bind address: 0.0.0.0 lets a container reach the
        proxy. ``token``, when set, is the bearer key every client must send,
        so a proxy that is reachable from outside the loopback never forwards
        for a stranger with the real upstream key."""
        self._upstream = upstream_base_url.rstrip("/")
        self._key = upstream_api_key
        self._sink = sink
        self._token = token
        self.bound_host = host
        proxy = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self) -> None:  # noqa: N802 - http.server API
                proxy._handle(self)

            def log_message(self, *args) -> None:
                pass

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

    def __enter__(self) -> "ModelProxy":
        self._thread.start()
        return self

    def __exit__(self, *exc) -> None:
        self._server.shutdown()
        self._server.server_close()
        self._thread.join()

    # -- request handling ---------------------------------------------------

    def _handle(self, handler: BaseHTTPRequestHandler) -> None:
        if handler.path not in PATHS:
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
        wants_stream = bool(request.get("stream"))

        status, payload = self._forward(request)
        if status != 200:
            self._reply(handler, status, payload)
            return
        try:
            self._sink(request, payload)
        except Exception as error:  # reported to the caller, never swallowed
            self._reply(handler, 500, {"error": {"message": f"recording failed: {error}"}})
            return
        if wants_stream:
            self._stream(handler, payload)
        else:
            self._reply(handler, 200, payload)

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
