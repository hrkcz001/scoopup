"""Exercise real Scoop in disposable roots, serving only test release bytes on loopback."""
import argparse
import http.server
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import threading
from typing import cast
import zipfile


class ReleaseServer(http.server.ThreadingHTTPServer):
    archives: dict[str, bytes]
    offline: bool = False


class Releases(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        server = cast(ReleaseServer, self.server)
        if self.path == '/latest':
            data = json.dumps({'tag_name': 'v99.0.0'}).encode()
        elif self.path == '/offline':
            server.offline = True
            data = b'{}'
        elif self.path in server.archives and not server.offline:
            data = server.archives[self.path]
        else:
            self.send_error(503 if server.offline else 404)
            return
        self.send_response(200)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, format, *args):
        pass


def run(shell, script, *arguments, env):
    subprocess.run([shell, '-NoLogo', '-NoProfile', '-File', str(script), *map(str, arguments)],
                   check=True, env=env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scoop-root', type=Path, required=True, help='Existing Scoop core; copied, never modified')
    parser.add_argument('--published-archive', type=Path, help='Optional real archive to install before the fixture upgrade')
    parser.add_argument('--shell', action='append', choices=('pwsh', 'powershell'))
    args = parser.parse_args()
    source = Path(__file__).resolve().parent.parent
    for shell in args.shell or ('pwsh', 'powershell'):
        with tempfile.TemporaryDirectory(prefix='sup-lifecycle-') as temporary:
            fixture = Path(temporary)
            env = os.environ.copy()
            env.update(SCOOP=str(fixture / 'scoop'), SCOOP_GLOBAL=str(fixture / 'global'),
                       SCOOP_CACHE=str(fixture / 'cache'), XDG_CONFIG_HOME=str(fixture / 'config'))
            # Copy core, not an installation with its buckets or private config.
            core = fixture / 'scoop/apps/scoop/current'
            shutil.copytree(args.scoop_root, core, ignore=shutil.ignore_patterns('.git', '.github', '.vscode', 'test'))
            config = fixture / 'config/scoop/config.json'
            config.parent.mkdir(parents=True)
            config.write_text(json.dumps({'aria2-enabled': False, 'use_external_7zip': False,
                                          'last_update': '2099-01-01T00:00:00', 'autostash_on_conflict': False}))
            output = fixture / 'releases'
            run(shell, source / 'scripts/build.ps1', '-OutputDirectory', output, env=env)
            built_archive = next(output.glob('scoopup-*.zip'))
            archive = args.published_archive or built_archive
            # This is a local lifecycle fixture, never a published release or version bump.
            upgrade = output / 'scoopup-99.0.0.zip'
            with zipfile.ZipFile(built_archive) as old, zipfile.ZipFile(upgrade, 'w', zipfile.ZIP_DEFLATED) as new:
                for entry in old.infolist():
                    data = old.read(entry)
                    if entry.filename == 'ScoopUP.psd1':
                        data, count = re.subn(rb"ModuleVersion = '[^']+'", b"ModuleVersion = '99.0.0'", data)
                        if count != 1:
                            raise ValueError('Cannot identify ModuleVersion in the test payload')
                    new.writestr(entry.filename, data)
            server = ReleaseServer(('127.0.0.1', 0), Releases)
            server.archives = {'/' + archive.name: archive.read_bytes(), '/' + upgrade.name: upgrade.read_bytes()}
            server.offline = False
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                print(f'{shell}: isolated Scoop lifecycle', flush=True)
                run(shell, source / 'tests/package-lifecycle.Integration.ps1', '-FixtureRoot', fixture,
                    '-BaseUrl', f'http://127.0.0.1:{server.server_port}', '-ArchivePath', archive,
                    '-UpgradeArchive', upgrade, env=env)
            finally:
                server.shutdown()
                server.server_close()


if __name__ == '__main__':
    main()
