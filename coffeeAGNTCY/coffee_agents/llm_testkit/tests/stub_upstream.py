"""A stub of the real model proxy for tests. It keeps what it received."""

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Upstream:
    """Stands in for the real model proxy and keeps what it received."""

    def __init__(self, reply=None, status=200):
        self.seen = []
        self.reply = reply or self.default_reply
        self.status = status
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                length = int(self.headers.get("content-length", 0))
                body = json.loads(self.rfile.read(length))
                owner.seen.append((self.path, self.headers.get("authorization"), body))
                payload = json.dumps(owner.reply(body)).encode()
                self.send_response(owner.status)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    @staticmethod
    def default_reply(body):
        return {
            "id": "up-1", "object": "chat.completion", "created": 1, "model": body["model"],
            "choices": [{"index": 0, "finish_reason": "stop", "message": {
                "role": "assistant",
                "content": "Brazilian coffee is nutty and chocolatey with low acidity."}}],
            "usage": {"prompt_tokens": 1, "completion_tokens": 9, "total_tokens": 10},
        }

    @property
    def url(self):
        return f"http://127.0.0.1:{self.server.server_port}"

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
