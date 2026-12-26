"""Runs the launcher's tests: python tests/run_tests.py [path to Godot console program]"""
import functools
import hashlib
import http.server
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools"))
import publish as tool

godot = tool.find_godot(sys.argv[1] if len(sys.argv) > 1 else None)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temp:
    temp = Path(temp)
    game, build, site, data = (temp / n for n in ("Test Game", "build", "site", "data"))
    for folder in (game, build / tool.HOST / "data", data):
        folder.mkdir(parents=True)
    # Any small program that starts and exits will do as the game.
    shutil.copy("C:/Windows/System32/whoami.exe" if tool.HOST == "windows" else "/usr/bin/true",
                build / tool.HOST / ("TestGame.exe" if tool.HOST == "windows" else "TestGame.x86_64"))
    (build / tool.HOST / "data/level.txt").write_text("level")

    def publish(version):
        (game / "project.godot").write_text(
            f'[application]\nconfig/name="Test Game"\nconfig/description="A test."\nconfig/version="{version}"\n')
        subprocess.run([sys.executable, "-B", ROOT / "tools/publish.py", "publish", game,
                        "--build-dir", build, "--local", site, "--base-url", base, "--notes", "Test"], check=True)

    class Handler(http.server.SimpleHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/publish-v2":
                publish("2.0.0")
                self.send_response(204)
                self.end_headers()
            else:
                super().do_GET()

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(site)))
    base = f"http://127.0.0.1:{server.server_port}"
    publish("1.0.0")
    catalog = json.loads((site / "catalog.json").read_text())
    good = catalog["games"][0]
    program = good["builds"][tool.HOST]["exe"]
    with zipfile.ZipFile(site / "sneaky.zip", "w") as z:
        z.writestr(program, "x")
        z.writestr("../../escaped.txt", "x")
    sneaky = hashlib.sha256((site / "sneaky.zip").read_bytes()).hexdigest()

    def variant(id, **changes):
        return {**good, "id": id, "builds": {tool.HOST: {**good["builds"][tool.HOST], **changes}}}

    catalog["games"] += [
        variant("tampered", sha256="0" * 64),
        variant("sneaky", url=f"{base}/sneaky.zip", sha256=sneaky),
        variant("gone", url=f"{base}/gone.zip"),
        variant("../evil"),
        {**good, "id": "other-system", "builds": {"amiga": good["builds"][tool.HOST]}},
    ]
    (site / "catalog.json").write_text(json.dumps(catalog))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    # The two halves don't share anything, so they run side by side.
    parts = []
    for part in ("playtime", "updates"):
        (data / part).mkdir()
        parts.append(subprocess.Popen(
            [godot, "--headless", "--path", ROOT, "-s", "res://tests/launcher_test.gd", "--", f"--part={part}",
             f"--data-dir={(data / part).as_posix()}", f"--catalog-url={base}/catalog.json"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8"))
    for part in parts:
        print(part.communicate(timeout=60)[0])
    if list(temp.rglob("escaped.txt")):
        sys.exit("FAIL  a file escaped the install folder")
sys.exit(any(part.returncode for part in parts))
