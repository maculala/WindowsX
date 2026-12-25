#!/usr/bin/env python3
"""Test-only HTTP helper for A2 QEMU runs: serves files and accepts JSON reports."""

import argparse
import http.server
import os
import re
import urllib.parse
from pathlib import Path


class Handler(http.server.SimpleHTTPRequestHandler):
    server_version = "CoreXA2/1.0"

    def _log(self, line):
        try:
            with open(self.server.a2_log, "a", encoding="utf-8") as f:
                f.write(line + "\n")
        except OSError:
            pass

    def log_message(self, fmt, *args):
        self._log("[%s] %s" % (self.address_string(), fmt % args))

    def translate_path(self, path):
        rel = urllib.parse.urlparse(path).path.lstrip("/")
        rel = rel.replace("\\", "/")
        parts = [p for p in rel.split("/") if p and p not in (".", "..")]
        return str((Path(self.server.a2_root) / Path(*parts)).resolve())

    def do_GET(self):
        if self.path.startswith("/health"):
            body = b"ok\n"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        super().do_GET()

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/report":
            self.send_error(404)
            return
        qs = urllib.parse.parse_qs(parsed.query)
        name = (qs.get("name") or ["report"])[0]
        safe = re.sub(r"[^A-Za-z0-9._-]", "_", name)
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        out = Path(self.server.a2_reports) / (safe + ".json")
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(body)
        self._log("REPORT %s (%d bytes)" % (out, len(body)))
        resp = b'{"ok":true}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(resp)))
        self.end_headers()
        self.wfile.write(resp)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="run/a2-serve")
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--reports", default="run/a2-reports")
    ap.add_argument("--log", default="run/a2-http.log")
    args = ap.parse_args()
    root = Path(args.root).resolve()
    root.mkdir(parents=True, exist_ok=True)
    server = http.server.ThreadingHTTPServer(("0.0.0.0", args.port), Handler)
    server.a2_root = str(root)
    server.a2_reports = str(Path(args.reports).resolve())
    server.a2_log = str(Path(args.log).resolve())
    print("a2-http listening on 0.0.0.0:%d root=%s reports=%s" % (args.port, root, server.a2_reports), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
