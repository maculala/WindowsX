# Core X M0 host-side collector: serves scripts/measure-memory.ps1 to the guest VM
# and saves POSTed JSON snapshots to run/m0-reports/<name>.json.
# Usage: python scripts/m0-report-server.py [--port 18080] [--dir run/m0-reports]
# Guest reaches the host at http://10.0.2.2:<port>/measure-memory.ps1 (QEMU user-mode net).
import argparse
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scripts", "measure-memory.ps1")


class Handler(BaseHTTPRequestHandler):
    server_version = "CoreXM0/1.0"

    def log_message(self, fmt, *args):
        pass

    def _reply(self, code, body, ctype="text/plain; charset=ascii"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urlparse(self.path).path
        if path.endswith(".ps1") and "/" not in path[1:]:
            name = path.lstrip("/")
            target = os.path.join(ROOT, "scripts", name)
            try:
                with open(target, "rb") as f:
                    body = f.read()
                self._reply(200, body, "text/plain; charset=ascii")
                print(time.strftime("%H:%M:%S"), "GET", name, len(body), "bytes", flush=True)
            except Exception as exc:
                self._reply(404, ("missing: %s" % exc).encode())
        elif path == "/ping":
            self._reply(200, b"pong")
        else:
            self._reply(404, b"not found")

    def do_POST(self):
        parsed = urlparse(self.path)
        if parsed.path != "/report":
            self._reply(404, b"not found")
            return
        qs = parse_qs(parsed.query)
        name = (qs.get("name") or ["report"])[0]
        safe = "".join(c for c in name if c.isalnum() or c in "-_.")
        if not safe:
            safe = "report"
        try:
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length)
            # Snapshots are validated JSON; text probes (e.g. log tails) are stored raw.
            if self.headers.get("X-CoreX-Raw", "") != "1":
                json.loads(body.decode("utf-8"))
            out_dir = self.server.out_dir
            os.makedirs(out_dir, exist_ok=True)
            out_file = os.path.join(out_dir, safe + ".json")
            tmp = out_file + ".tmp"
            with open(tmp, "wb") as f:
                f.write(body)
            os.replace(tmp, out_file)
            print(time.strftime("%H:%M:%S"), "POST", safe, len(body), "bytes ->", out_file, flush=True)
            self._reply(200, b"ok")
        except Exception as exc:
            print(time.strftime("%H:%M:%S"), "POST error:", exc, flush=True)
            self._reply(400, ("bad report: %s" % exc).encode())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--dir", default=os.path.join(ROOT, "run", "m0-reports"))
    args = ap.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    server.out_dir = os.path.abspath(args.dir)
    os.makedirs(server.out_dir, exist_ok=True)
    print("M0 report server listening on 127.0.0.1:%d -> %s" % (args.port, server.out_dir), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
