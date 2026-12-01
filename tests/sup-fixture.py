"""Run both PowerShell integration suites against a controlled, slow HTTP server."""
import argparse
import http.server
import json
import subprocess
import threading
import time
from pathlib import Path


class Fixture(http.server.BaseHTTPRequestHandler):
    active = max_active = requests = 0
    lock = threading.Lock()

    def do_GET(self):
        cls = type(self)
        if self.path == '/stats':
            with cls.lock:
                data = json.dumps({'max_active': cls.max_active, 'requests': cls.requests}).encode()
            self.send_response(200)
            self.end_headers()
            self.wfile.write(data)
            return
        with cls.lock:
            cls.active += 1
            cls.requests += 1
            cls.max_active = max(cls.max_active, cls.active)
        try:
            time.sleep(2)
            data = b'sup-fixture-payload'
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        finally:
            with cls.lock:
                cls.active -= 1

    def log_message(self, *_):
        pass


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--package-root')
    args = parser.parse_args()
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Fixture)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        for shell in ('pwsh', 'powershell'):
            Fixture.max_active = Fixture.requests = 0
            print(shell, flush=True)
            subprocess.run([
                shell, '-NoLogo', '-NoProfile', '-File',
                str(Path(__file__).with_name('sup-download.Integration.ps1')),
                '-BaseUrl', f'http://127.0.0.1:{server.server_port}',
                *(['-PackageRoot', args.package_root] if args.package_root else [])
            ], check=True)
    finally:
        server.shutdown()
        server.server_close()