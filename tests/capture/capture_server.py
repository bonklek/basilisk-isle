#!/usr/bin/env python3
"""Local OpenAI-compatible endpoint that records every request body.

Used by the tests to see exactly what pi would send to a model provider,
without any network egress. Each POST body is appended as one JSON line to
the log file. The reply is a fixed assistant message with no tool calls.

    capture_server.py PORT LOGFILE
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1])
LOG = sys.argv[2]
REPLY = "CAPTURED"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"object":"list","data":[{"id":"capture","object":"model"}]}')

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        with open(LOG, "a") as f:
            f.write(body.decode("utf-8", "replace").replace("\n", " ") + "\n")
        try:
            stream = json.loads(body).get("stream", False)
        except ValueError:
            stream = False
        now = int(time.time())
        if stream:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            chunks = [
                {"role": "assistant", "content": REPLY},
                {},
            ]
            for i, delta in enumerate(chunks):
                event = {
                    "id": "cap", "object": "chat.completion.chunk", "created": now,
                    "model": "capture",
                    "choices": [{"index": 0, "delta": delta,
                                 "finish_reason": "stop" if i == len(chunks) - 1 else None}],
                }
                if i == len(chunks) - 1:
                    event["usage"] = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}
                self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())
            self.wfile.write(b"data: [DONE]\n\n")
        else:
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({
                "id": "cap", "object": "chat.completion", "created": now, "model": "capture",
                "choices": [{"index": 0, "finish_reason": "stop",
                             "message": {"role": "assistant", "content": REPLY}}],
                "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
            }).encode())


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
