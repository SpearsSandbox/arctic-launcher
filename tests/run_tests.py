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


def check_presets(temp):
    """Export presets are found by platform, whatever a game calls them."""
    game = Path(temp) / "presets"
    game.mkdir()
    (game / "export_presets.cfg").write_text(
        '[preset.0]\n\nname="Web"\nplatform="Web"\n\n[preset.0.options]\n\n[preset.1]\n\nname="My PC build"\n'
        'platform="Windows Desktop"\n\n[preset.1.options]\n\n[preset.2]\n\nname="Linux"\nplatform="Linux"\n', "utf-8")
    good = tool.preset_names(game) == {"windows": "My PC build", "linux": "Linux"}
    print("PASS " if good else "FAIL ", "export presets are matched by platform")
    if not good:
        sys.exit(1)


def check_icon(folder):
    """A big project icon stops the release, unless the store folder has a small one."""
    game = folder / "icons"
    (game / "store").mkdir(parents=True)
    (game / "project.godot").write_text('[application]\n\nconfig/icon="res://icon.png"\n', "utf-8")
    (game / "icon.png").write_bytes(b"x" * 200_001)
    try:
        tool.icon_fields(game)
        stopped = False
    except SystemExit:
        stopped = True
    (game / "store/icon.png").write_bytes(b"small")
    good = stopped and tool.icon_fields(game) == {"icon_png": "c21hbGw="}
    print("PASS " if good else "FAIL ", "a big icon needs a small copy in the store folder")
    if not good:
        sys.exit(1)


def check_release(folder):
    """The launcher is released under its own name. A game's files go elsewhere, and nothing there says what they are."""
    calls, real = [], (tool.gh, tool.save_catalog)
    tool.gh = lambda *a, **_: calls.append(a) or subprocess.CompletedProcess(a, int(a[:2] == ("release", "view")), "", "")
    tool.save_catalog = lambda *_: None
    urls = {}
    for id, name in ((tool.LAUNCHER_ID, "Launcher"), ("my-game", "My Game")):
        file = folder / f"{id}-1.0-windows.zip"
        file.write_text("x")
        entry = {"id": id, "name": name, "version": "1.0", "notes": "New", "builds": {"windows": {"sha256": "ab" * 32}}}
        tool.publish_github("me/hub", "me/files", folder, {"windows": file}, entry)
        urls[id] = entry["builds"]["windows"]["url"]
    tool.gh, tool.save_catalog = real
    launcher, game = (" ".join(c) for c in calls if c[:2] == ("release", "create"))
    good = "me/hub" in launcher and "Launcher 1.0" in launcher and urls[tool.LAUNCHER_ID].endswith("/arctic-launcher-1.0-windows.zip") \
        and "me/files" in game and "my-game" not in game.replace(str(folder), "").lower() and "My Game" not in game \
        and urls["my-game"] == "https://github.com/me/files/releases/download/abababababababab/abababababababab.zip"
    print("PASS " if good else "FAIL ", "games are released out of sight, the launcher isn't")
    if not good:
        sys.exit(1)


def check_page(entry):
    """Changing only a game's page keeps its release and update history."""
    catalog = {"games": [entry]}
    fields = {k: v for k, v in entry.items() if k in tool.PAGE_KEYS}
    checks = {
        "an unchanged page isn't saved again": tool.with_page(catalog, entry["id"], fields) is None,
        "a page can't go up before its game": tool.with_page(catalog, "nope", fields) is None,
    }
    changed = tool.with_page(catalog, entry["id"], {"about": "New words"})["games"][0]
    checks["a page change leaves the release alone"] = changed["about"] == "New words" and "banner" not in changed \
        and all(changed[k] == entry[k] for k in ("version", "builds", "updates"))
    for name, ok in checks.items():
        print("PASS " if ok else "FAIL ", name)
    if not all(checks.values()):
        sys.exit(1)


godot = tool.find_godot(sys.argv[1] if len(sys.argv) > 1 else None)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temp:
    temp = Path(temp)
    game, build, site, data = (temp / n for n in ("Test Game", "build", "site", "data"))
    for folder in (game, build / tool.HOST / "data", data):
        folder.mkdir(parents=True)
    check_presets(temp)
    check_icon(temp)
    check_release(temp)
    # Any small program that starts and exits will do as the game.
    shutil.copy("C:/Windows/System32/whoami.exe" if tool.HOST == "windows" else "/usr/bin/true",
                build / tool.HOST / ("TestGame.exe" if tool.HOST == "windows" else "TestGame.x86_64"))
    (build / tool.HOST / "data/level.txt").write_text("level")

    (game / "store").mkdir()
    (game / "store/description.txt").write_text("The long description.\n")
    shutil.copy(ROOT / "tests/banner.jpg", game / "store/banner.jpg")

    def publish(version):
        (game / "project.godot").write_text(
            f'[application]\nconfig/name="Test Game"\nconfig/description="A test."\nconfig/version="{version}"\n')
        subprocess.run([sys.executable, "-B", ROOT / "tools/publish.py", "publish", game,
                        "--build-dir", build, "--local", site, "--base-url", base, "--notes", "Test"], check=True)

    busy = {}

    class Handler(http.server.SimpleHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/publish-v2":
                publish("2.0.0")
                self.send_response(204)
                self.end_headers()
            elif self.path.startswith("/busy"):  # like GitHub on a bad day: /busy2/ works on the third try
                busy[self.path] = busy.get(self.path, 0) + 1
                fails, self.path = int(self.path[5]), self.path[6:]
                if busy[f"/busy{fails}{self.path}"] > fails:
                    super().do_GET()
                else:
                    self.send_error(503)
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
        {**variant("bad-banner"), "banner": {**good["banner"], "sha256": "0" * 64}},
        {**good, "id": "other-system", "builds": {"amiga": good["builds"][tool.HOST]}},
    ]
    (site / "catalog.json").write_text(json.dumps(catalog))
    check_page(good)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    # The parts don't share anything, so they run side by side.
    parts = []
    for part in ("playtime", "updates", "home"):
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
