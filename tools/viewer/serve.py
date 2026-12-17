#!/usr/bin/env python3
"""LOCAL DEV TOOL - not shipped. Serves tools/viewer/ on http://127.0.0.1:<port>/ (this machine only) and opens it in the browser.

Usage: python3 tools/viewer/serve.py [--port 8765] [--no-open]
The first run downloads three.js (MIT licence, https://threejs.org) into tools/viewer/lib/ (git-ignored). Models are made with extract_wmo.py.
"""
import argparse, http.server, os, socketserver, sys, urllib.request, webbrowser

HERE = os.path.dirname(os.path.abspath(__file__))
THREE_URL = "https://cdn.jsdelivr.net/npm/three@0.147.0/build/three.min.js"


def ensure_three():
    p = os.path.join(HERE, "lib", "three.min.js")
    if not os.path.exists(p) or os.path.getsize(p) < 100000:
        os.makedirs(os.path.dirname(p), exist_ok=True)
        print("downloading three.js r147 ...")
        req = urllib.request.Request(THREE_URL, headers={"User-Agent": "dungeon-map-tools/0.1"})
        with urllib.request.urlopen(req, timeout=60) as r:
            open(p, "wb").write(r.read())


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=HERE, **k)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")  # always the newest model and script while developing
        super().end_headers()

    def log_message(self, *a):  # quiet
        pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--no-open", action="store_true")
    a = ap.parse_args()
    ensure_three()
    if not os.path.exists(os.path.join(HERE, "models", "index.json")):
        print("no models yet: run extract_wmo.py first (see its header)")
    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.TCPServer(("127.0.0.1", a.port), Handler) as srv:
        url = f"http://127.0.0.1:{a.port}/"
        print("viewer at", url, "(Ctrl+C to stop)")
        if not a.no_open:
            webbrowser.open(url)
        try:
            srv.serve_forever()
        except KeyboardInterrupt:
            print("stopped")


if __name__ == "__main__":
    main()
