#!/usr/bin/env python3
"""rpc.py METHOD [JSON_PARAMS] [--cid N] [--timeout S]: one vphoned RPC over vsock (port 1339),
read up to Content-Length (vphoned keeps the connection open ~30 s after replying). Prints the
JSON reply; exits 1 when it holds an error. METHOD "health" does GET /v1/health instead."""
import argparse
import json
import os
import socket
import sys

ap = argparse.ArgumentParser()
ap.add_argument("method")
ap.add_argument("params", nargs="?", default="{}")
ap.add_argument("--cid", type=int, default=int(os.environ.get("CID", 3)))
ap.add_argument("--timeout", type=float, default=300)
a = ap.parse_args()

s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
s.settimeout(a.timeout)
s.connect((a.cid, 1339))
if a.method == "health":
    s.sendall(b"GET /v1/health HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
else:
    body = json.dumps({"method": a.method, "params": json.loads(a.params), "id": 1}).encode()
    s.sendall(b"POST /v1/rpc HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\n"
              b"Connection: close\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
raw = b""
while b"\r\n\r\n" not in raw:
    chunk = s.recv(65536)
    if not chunk:
        break
    raw += chunk
head, _, rest = raw.partition(b"\r\n\r\n")
n = next((int(l.split(b":", 1)[1]) for l in head.split(b"\r\n") if l.lower().startswith(b"content-length:")), None)
while n is None or len(rest) < n:
    chunk = s.recv(1 << 20)
    if not chunk:
        break
    rest += chunk
s.close()
out = rest[:n] if n is not None else rest
print(out.decode(errors="replace"))
try:
    reply = json.loads(out)
except ValueError:
    sys.exit(1)
sys.exit(1 if "error" in reply or (a.method == "health" and "status" not in reply) else 0)
