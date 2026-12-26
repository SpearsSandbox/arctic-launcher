"""Checks that a built launcher can replace itself: python tests/self_update_test.py <built launcher file>

Offers the same file as version 999, then waits for it to be swapped in and started again.
"""
import functools
import http.server
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools"))
import publish as tool

source = Path(sys.argv[1]).resolve()
requests = []
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temp:
    temp = Path(temp).resolve()
    site, home, data = temp / "site", temp / "My Apps", temp / "data"
    for folder in (site, home, data):
        folder.mkdir()
    shutil.copy(source, site / source.name)
    mine = home / f"Renamed by player{source.suffix}"
    shutil.copy(source, mine)

    class Handler(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *_):
            requests.append(self.path)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(site)))
    base = f"http://127.0.0.1:{server.server_port}"
    with source.open("rb") as f:
        digest = tool.hashlib.file_digest(f, "sha256").hexdigest()
    (site / "catalog.json").write_text(json.dumps({"games": [], "launcher": {
        "id": tool.LAUNCHER_ID, "name": "Arctic Launcher", "version": "999.0.0", "builds": {tool.HOST: {
            "exe": source.name, "url": f"{base}/{source.name}", "sha256": digest}}}}))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    before = mine.stat().st_mtime_ns
    subprocess.run([mine, "--headless", "--", "--update-now", f"--data-dir={data.as_posix()}",
                    f"--catalog-url={base}/catalog.json"], timeout=45)
    deadline = time.time() + 30
    while time.time() < deadline and requests.count("/catalog.json") < 2:
        time.sleep(0.25)
    checks = {
        "downloaded the update": f"/{source.name}" in requests,
        "replaced the player's file": mine.stat().st_mtime_ns != before,
        "kept the player's file name": [p.name for p in home.iterdir()] == [mine.name],
        "started again": requests.count("/catalog.json") == 2,
    }
    if tool.HOST == "windows":
        subprocess.run(["powershell", "-NoProfile", "-Command",
                        "Get-Process | Where-Object { $_.Path -eq $args[0] } | Stop-Process -Force".replace("$args[0]", f"'{mine}'")])
    else:
        subprocess.run(["pkill", "-f", "--", f"--data-dir={data.as_posix()}"])
    time.sleep(0.5)
for name, ok in checks.items():
    print("PASS" if ok else "FAIL", name)
sys.exit(not all(checks.values()))
