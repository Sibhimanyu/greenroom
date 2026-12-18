#!/bin/bash
# Serves server/short-link/redirect-site locally and, with system Chrome headless, opens each old URL shape and prints where it
# ended up after 1 s, to prove the redirect keeps the path, query and #hash. Targets may 404; only the address matters.
set -euo pipefail
cd "$(dirname "$0")/.."
node server/short-link/build-redirect-site.js >/dev/null
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
python3 - "$PORT" <<'PY' >/dev/null 2>&1 &
import sys, os, http.server
os.chdir("server/short-link/redirect-site")
class H(http.server.SimpleHTTPRequestHandler):
    # Like a host with a custom 404: unknown paths (/483920) get 404.html with status 200 so the page's script runs.
    def send_head(self):
        if not os.path.exists(self.translate_path(self.path.split("?")[0].split("#")[0])):
            self.path = "/404.html"
        return super().send_head()
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
SRV=$!
trap 'kill $SRV 2>/dev/null || true' EXIT
sleep 1
node scripts/slate-redirect-check.js "http://127.0.0.1:$PORT" "$CHROME"
