#!/usr/bin/env python3
"""Allowlisting HTTP proxy for container pods.

The pod container sits on an internal Docker network with no route out.
This proxy is the only thing on that network that also has a route out. It
allows:
  - CONNECT host:port   (HTTPS tunnels) when host:port is on the allowlist;
  - plain HTTP requests  when the target host:port is on the allowlist.
Everything else gets 403. The allowlist comes from POD_EGRESS_ALLOW,
comma-separated host:port pairs, exact match, case-insensitive.
Every decision is logged to stdout as ALLOW/DENY host:port.
"""
import os
import select
import socket
import socketserver
import sys
from urllib.parse import urlsplit

ALLOW = {h.strip().lower() for h in os.environ.get("POD_EGRESS_ALLOW", "").split(",") if h.strip()}
PORT = int(os.environ.get("POD_PROXY_PORT", "3128"))


def log(msg):
    print(msg, flush=True)


def pipe(a, b):
    socks = [a, b]
    while True:
        r, _, x = select.select(socks, [], socks, 300)
        if x or not r:
            return
        for s in r:
            data = s.recv(65536)
            if not data:
                return
            (b if s is a else a).sendall(data)


class Handler(socketserver.StreamRequestHandler):
    # unbuffered reads: bytes after the headers (a request body, an early TLS
    # hello) stay in the socket for pipe() instead of being stranded in a
    # read buffer
    rbufsize = 0

    def deny(self, target):
        log(f"DENY {target}")
        self.wfile.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")

    def handle(self):
        line = self.rfile.readline(8192).decode("latin-1").strip()
        if not line:
            return
        try:
            method, target, version = line.split(" ", 2)
        except ValueError:
            return
        headers = []
        while True:
            h = self.rfile.readline(8192)
            if h in (b"\r\n", b"\n", b""):
                break
            headers.append(h)
        if method.upper() == "CONNECT":
            host, _, port = target.rpartition(":")
            key = f"{host.lower()}:{port}"
            if key not in ALLOW:
                return self.deny(key)
            try:
                up = socket.create_connection((host, int(port)), timeout=30)
            except OSError as e:
                log(f"FAIL {key} {e}")
                self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n")
                return
            log(f"ALLOW {key}")
            self.wfile.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            self.wfile.flush()
            pipe(self.connection, up)
            up.close()
            return
        u = urlsplit(target)
        if u.scheme != "http" or not u.hostname:
            return self.deny(target[:80])
        port = u.port or 80
        key = f"{u.hostname.lower()}:{port}"
        if key not in ALLOW:
            return self.deny(key)
        try:
            up = socket.create_connection((u.hostname, port), timeout=30)
        except OSError as e:
            log(f"FAIL {key} {e}")
            self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n")
            return
        log(f"ALLOW {key}")
        path = (u.path or "/") + (f"?{u.query}" if u.query else "")
        fwd = [h for h in headers if not h.lower().startswith((b"proxy-", b"connection:"))]
        up.sendall(f"{method} {path} {version}\r\n".encode("latin-1") + b"".join(fwd) + b"Connection: close\r\n\r\n")
        pipe(self.connection, up)
        up.close()


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


if not ALLOW:
    sys.exit("egress-proxy: POD_EGRESS_ALLOW is empty")
log("allow: " + ",".join(sorted(ALLOW)))
Server(("0.0.0.0", PORT), Handler).serve_forever()
