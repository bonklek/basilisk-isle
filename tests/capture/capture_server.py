#!/usr/bin/env python3
"""Local OpenAI-compatible endpoint that records every request body.

Used by the tests to see exactly what pi would send to a model provider,
without any network egress. Each POST body is appended as one JSON line to
the log file. The reply is a fixed assistant message with no tool calls.

    capture_server.py PORT LOGFILE

With CAPTURE_TOOL_CALL='{"name": "bash", "arguments": {...}}' in the
environment, the first reply is that tool call; later replies (once a tool
result is in the conversation) are the fixed message.
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1])
LOG = sys.argv[2]
REPLY = "CAPTURED"
TOOL_CALL = json.loads(os.environ["CAPTURE_TOOL_CALL"]) if os.environ.get("CAPTURE_TOOL_CALL") else None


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
            req = json.loads(body)
        except ValueError:
            req = {}
        stream = req.get("stream", False)
        has_tool_result = any(m.get("role") == "tool" for m in req.get("messages", []))
        call = TOOL_CALL if TOOL_CALL and not has_tool_result else None
        now = int(time.time())
        if stream:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            if call:
                chunks = [{"role": "assistant", "tool_calls": [{"index": 0, "id": "call_1", "type": "function",
                           "function": {"name": call["name"], "arguments": json.dumps(call["arguments"])}}]}, {}]
            else:
                chunks = [{"role": "assistant", "content": REPLY}, {}]
            for i, delta in enumerate(chunks):
                event = {
                    "id": "cap", "object": "chat.completion.chunk", "created": now,
                    "model": "capture",
                    "choices": [{"index": 0, "delta": delta,
                                 "finish_reason": ("tool_calls" if call else "stop") if i == len(chunks) - 1 else None}],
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
