"""Authenticated loopback transport controls under the installed shell defaults."""
import http.server
import os
from pathlib import Path
import subprocess
import threading
import time


class Peer(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        if (self.path != "/capabilities" or
                self.headers.get("x-webview-interactive-token") != "a" * 32):
            self.send_error(403)
            return
        mode = self.server.mode
        body = b'{"version":2,"edition":"full","timeout_ms":4000}'
        if mode == "nan":
            body = body[:-1] + b',"latency":NaN}'
        if mode == "trailing":
            body += b'\0'
        self.send_response(200)
        self.send_header("Content-Length", str(len(body) + (mode in ("short", "timeout"))))
        self.end_headers()
        self.wfile.write(body)
        self.wfile.flush()
        if mode == "timeout":
            time.sleep(6)


# Forward the exact Reader-side command to the runner's curl.
script = r'''
source ./install.sh
docker() {
  case $1 in
    inspect) echo true ;;
    exec) shift 3; "$@" ;;
    *) return 1 ;;
  esac
}
[[ ! -o pipefail ]] || exit 2
key=$(printf 'a%.0s' {1..32})
body=$(set -o pipefail; probe_request "$1" "$key" view | tail -c 4)
rc=$?
[[ $body == $'\n200' ]] || exit 3
edition=$(probe_pair "$1" "$key")
pair_rc=$?
printf '%s %s %s\n' "$rc" "$pair_rc" "${edition:-none}"
'''
env = {k: v for k, v in os.environ.items() if k not in ("SHELLOPTS", "BASH_ENV")}
with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Peer) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for mode, expected in [("valid", "0 0 full"), ("short", "18 1 none"),
                           ("timeout", "28 1 none"), ("nan", "0 1 none"),
                           ("trailing", "0 1 none")]:
        server.mode = mode
        output = subprocess.check_output(
            ["bash", "-c", script, "probe", f"http://127.0.0.1:{server.server_port}"],
            cwd=Path(__file__).resolve().parents[1], env=env, timeout=20, text=True)
        if output.strip() != expected:
            raise RuntimeError(f"{mode} returned {output.strip()!r}")
        print(f"PASS HTTP 200 {mode}, pipefail off: curl_rc pair_rc edition = {expected}")
    server.shutdown()
