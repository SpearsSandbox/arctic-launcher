"""Build Godot games for Windows and Linux and release them to Arctic Launcher.

  python tools/publish.py setup   "C:/path/to/Game"   add export presets, a version and a release workflow
  python tools/publish.py build   "C:/path/to/Game"   build into the game's export folder and try the result
  python tools/publish.py publish "C:/path/to/Game"   build, release on GitHub and list it in the catalog
  python tools/publish.py page    "C:/path/to/Game"   update its banner and description, without a new version
  python tools/publish.py check   "C:/path/to/Game"   say whether config/version is newer than what's out

A game's page comes from its store folder: store/banner.jpg (about 1920 x 720) and store/description.txt.
Its icon is the project's own, or store/icon.png if that's there.
The version is config/version in project.godot (Project Settings > Application > Config > Version).
The launcher's own releases go on "hub_repo" in launcher_config.json. The catalog it reads is catalog.json on that
repo's "catalog" branch. Games' files go on "files_repo", under names that don't say which game they are.
"""
import argparse
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote

HERE = Path(__file__).resolve().parent
LAUNCHER = HERE.parent
LAUNCHER_ID = "arctic-launcher"
PRESETS = {"windows": "Windows Desktop", "linux": "Linux"}
MAX_UPDATES = 20
PAGE_KEYS = ("description", "about", "banner", "icon_svg", "icon_png")
HOST = "windows" if os.name == "nt" else "linux"


def fail(message):
    sys.exit(f"Stopped: {message}")


def run(args, **kwargs):
    return subprocess.run([str(a) for a in args], text=True, encoding="utf-8", errors="replace",
                          capture_output=True, **kwargs)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def project_setting(project, key, fallback=""):
    match = re.search(rf'^{re.escape(key)}="((?:[^"\\]|\\.)*)"', (project / "project.godot").read_text("utf-8"), re.M)
    return match[1].replace('\\"', '"') if match else fallback


def find_godot(given):
    for candidate in (given, os.environ.get("GODOT"), shutil.which("godot")):
        if candidate and Path(candidate).is_file():
            return Path(candidate)
    found = sorted(Path.home().glob("Downloads/Godot_v*/Godot_v*_console.exe"), key=lambda p: p.stat().st_mtime)
    return found[-1] if found else fail("can't find Godot. Pass --godot or set the GODOT environment variable.")


def templates_dir(godot):
    version = ".".join(run([godot, "--version"]).stdout.strip().split(".official")[0].split("."))
    base = Path(os.environ["APPDATA"]) / "Godot" if os.name == "nt" else Path.home() / ".local/share/godot"
    return base / "export_templates" / version


def preset_names(project):
    """The project's own name for each system's preset, like {"windows": "Windows Desktop"}."""
    names = {}
    for block in re.split(r"^\[preset\.\d+\]\s*$", (project / "export_presets.cfg").read_text("utf-8"), flags=re.M)[1:]:
        found = {k: re.search(rf'^{k}="(.*)"', block, re.M) for k in ("name", "platform")}
        for system, platform in PRESETS.items():
            if all(found.values()) and found["platform"][1] == platform:
                names.setdefault(system, found["name"][1])
    return names


def add_presets(project):
    path = project / "export_presets.cfg"
    if path.exists():
        missing = [platform for system, platform in PRESETS.items() if system not in preset_names(project)]
        if missing:
            fail(f'{path} has no preset for {" or ".join(missing)}. Add it in Godot under Project > Export.')
        return False
    text = ""
    for i, preset in enumerate(PRESETS.values()):
        text += f'''[preset.{i}]

name="{preset}"
platform="{preset}"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter="{"launcher_config.json" if project == LAUNCHER else ""}"
exclude_filter="tests/*, tools/*"
export_path=""

[preset.{i}.options]

binary_format/embed_pck=true
binary_format/architecture="x86_64"

'''
    path.write_text(text, "utf-8", newline="\n")
    return True


def version_of(project):
    version = project_setting(project, "config/version")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", version):
        fail("set a version like 0.1.0 in Project Settings > Application > Config > Version.")
    return version


def require_committed(project):
    if run(["git", "-C", project, "rev-parse", "--verify", "HEAD"]).returncode:
        fail("the project isn't in git with at least one commit.")
    if run(["git", "-C", project, "status", "--porcelain", "."]).stdout.strip():
        fail("there are uncommitted changes. Commit them first, so the release matches what's in git.")


def program_name(project, system):
    name = re.sub(r"[^A-Za-z0-9]+", "", project_setting(project, "config/name", project.name)) or "Game"
    if system == "windows":
        return f"{name}.exe"
    return f"{name}.AppImage" if project == LAUNCHER else f"{name}.x86_64"


def build(project, godot, out, systems):
    """Exports into out/windows and out/linux, then starts the one that runs on this computer."""
    templates = templates_dir(godot)
    if not templates.is_dir():
        fail(f"export templates aren't installed at {templates}. In Godot: Editor > Manage Export Templates.")
    add_presets(project)
    presets = preset_names(project)
    run([godot, "--headless", "--path", project, "--import"])
    for system in systems:
        folder = out / system
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)
        program = folder / program_name(project, system)
        appimage = program.suffix == ".AppImage"
        target = program.with_suffix(".x86_64") if appimage else program
        result = run([godot, "--headless", "--path", project, "--export-release", presets[system], target])
        if result.returncode or not target.is_file():
            fail(f"the {system} export failed.\n" + (result.stdout + result.stderr)[-3000:])
        if appimage:
            make_appimage(project, target, program)
        elif project != LAUNCHER:
            add_licenses(project, folder)
        print(f"Built {program} ({program.stat().st_size / 1048576:.0f} MB)")
        if system == HOST:
            try_out(program)


def try_out(program):
    """A build that can't start and quit cleanly never gets released."""
    with tempfile.TemporaryDirectory() as temp:
        try:
            result = run([program, "--headless", "--quit-after", "120"], cwd=temp, timeout=60)
        except subprocess.TimeoutExpired:
            fail(f"{program.name} didn't quit when asked.")
    output = result.stdout + result.stderr
    if result.returncode or "SCRIPT ERROR" in output:
        fail(f"{program.name} doesn't run properly (exit code {result.returncode}).\n{output[-3000:]}")
    print(f"{program.name} starts and quits cleanly.")


def make_appimage(project, program, appimage):
    tool = os.environ.get("APPIMAGETOOL") or shutil.which("appimagetool")
    if not tool:
        fail("appimagetool is missing. It only runs on Linux, so let GitHub build this one.")
    name = project_setting(project, "config/name")
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp) / "AppDir"
        (root / "usr/bin").mkdir(parents=True)
        shutil.move(program, root / "usr/bin" / program.name)
        shutil.copy(project / "icon.png", root / f"{LAUNCHER_ID}.png")
        (root / f"{LAUNCHER_ID}.desktop").write_text(
            f"[Desktop Entry]\nType=Application\nName={name}\nExec={program.name}\nIcon={LAUNCHER_ID}\nCategories=Game;\n")
        (root / "AppRun").write_text(f'#!/bin/sh\nexec "$(dirname "$(readlink -f "$0")")/usr/bin/{program.name}" "$@"\n')
        for path in (root / "AppRun", root / "usr/bin" / program.name):
            path.chmod(0o755)
        result = run([tool, "--no-appstream", root, appimage], env={**os.environ, "ARCH": "x86_64"})
    if result.returncode or not appimage.is_file():
        fail("couldn't make the AppImage.\n" + result.stdout + result.stderr)
    appimage.chmod(0o755)


def add_licenses(project, folder):
    """Fonts and other assets often have to be shipped with their licence."""
    target = folder / "licenses"
    target.mkdir()
    shutil.copy(HERE / "godot_license.txt", target / "Godot.txt")
    for path in project.rglob("*"):
        relative = path.relative_to(project)
        if path.is_file() and not relative.parts[0].startswith(".") and relative.parts[0] != "export" \
                and re.match(r"(.+[-_ ])?(licen[cs]e|copying|ofl)\b", path.name, re.I) and path.suffix.lower() in ("", ".txt", ".md"):
            shutil.copy(path, target / ("-".join(relative.with_suffix("").parts) + ".txt"))


def zip_build(folder, program, archive):
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
        for path in sorted(p for p in folder.rglob("*") if p.is_file()):
            info = zipfile.ZipInfo.from_file(path, path.relative_to(folder).as_posix())
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3  # Unix, so the Linux program stays runnable when unzipped by hand
            info.external_attr = (0o100755 if path.name == program else 0o100644) << 16
            with path.open("rb") as source, z.open(info, "w") as target:
                shutil.copyfileobj(source, target, 1 << 20)


def icon_fields(project):
    """The project's own icon, or store/icon.png when there is one. It travels inside the catalog, so it has to be small."""
    icon = project_setting(project, "config/icon")
    path = project / "store/icon.png"
    if not path.is_file():
        path = project / icon.removeprefix("res://")
        if not icon.startswith("res://") or not path.is_file():
            return {}
    if path.stat().st_size > 200_000:
        fail(f"{path.name} is over 200 KB. Save a smaller copy, about 256 x 256, as store/icon.png.")
    if path.suffix == ".svg":
        return {"icon_svg": path.read_text("utf-8")}
    return {"icon_png": base64.b64encode(path.read_bytes()).decode()} if path.suffix == ".png" else {}


def page_fields(project):
    """What the game's page shows besides its updates. The banner's address is added when it's uploaded."""
    fields = {"description": project_setting(project, "config/description"), **icon_fields(project)}
    about = project / "store/description.txt"
    if about.is_file():
        fields["about"] = about.read_text("utf-8").strip()
    banner = project / "store/banner.jpg"
    if banner.is_file():
        if banner.stat().st_size > 4_000_000:
            fail("store/banner.jpg is over 4 MB. Save it smaller; about 1920 x 720 is plenty.")
        fields["banner"] = {"sha256": hashlib.sha256(banner.read_bytes()).hexdigest()}
    return fields


def banner_name(entry):
    return f'banners/{entry["id"]}-{entry["banner"]["sha256"][:12]}.jpg'


def merge(catalog, entry):
    if entry["id"] == LAUNCHER_ID:
        catalog["launcher"] = entry
    else:
        games = catalog.get("games", [])
        old = next((g for g in games if g["id"] == entry["id"]), {})
        history = old.get("updates") or ([{k: old.get(k, "") for k in ("version", "notes", "published")}] if old else [])
        this = {k: entry[k] for k in ("version", "notes", "published")}
        entry["updates"] = ([this] + [u for u in history if u["version"] != entry["version"]])[:MAX_UPDATES]
        catalog["games"] = [g for g in games if g["id"] != entry["id"]] + [entry]
        catalog["games"].sort(key=lambda g: g["name"].lower())
    catalog.setdefault("games", [])
    return catalog


def with_page(catalog, id, fields):
    """The catalog with one game's page replaced, or None when that changes nothing."""
    games = catalog.get("games", [])
    old = next((g for g in games if g["id"] == id), None)
    if old is None:
        return None
    new = {k: v for k, v in old.items() if k not in PAGE_KEYS} | fields
    return None if new == old else {**catalog, "games": [new if g is old else g for g in games]}


def publish_local(folder, base_url, project, files, entry):
    folder.mkdir(parents=True, exist_ok=True)
    if "banner" in entry:
        (folder / "banners").mkdir(exist_ok=True)
        shutil.copy(project / "store/banner.jpg", folder / banner_name(entry))
        entry["banner"]["url"] = f"{base_url}/{banner_name(entry)}"
    for system, file in files.items():
        shutil.copy(file, folder / file.name)
        entry["builds"][system]["url"] = f"{base_url}/{quote(file.name)}"
    path = folder / "catalog.json"
    catalog = json.loads(path.read_text("utf-8")) if path.exists() else {}
    path.write_text(json.dumps(merge(catalog, entry), indent=1), "utf-8")


def gh(*args, body=None):
    return run(["gh", *args], input=json.dumps(body) if body is not None else None)


def ensure_catalog_branch(repo):
    if gh("api", f"repos/{repo}/git/ref/heads/catalog").returncode == 0:
        return
    head = gh("api", f"repos/{repo}/commits/HEAD", "--jq", ".sha")
    if head.returncode:
        fail(f"can't read {repo}. Does it exist, with at least one commit?\n{head.stderr}")
    made = gh("api", f"repos/{repo}/git/refs", "--input", "-",
              body={"ref": "refs/heads/catalog", "sha": head.stdout.strip()})
    if made.returncode:
        fail(f"couldn't create the catalog branch.\n{made.stderr}")


def read_catalog(repo):
    """Returns (catalog, sha). Both are empty when nothing has been published yet."""
    current = gh("api", f"repos/{repo}/contents/catalog.json?ref=catalog")
    if current.returncode:
        if "404" not in current.stderr:
            fail(f"the catalog couldn't be read.\n{current.stderr}")
        return {}, None
    data = json.loads(current.stdout)
    return json.loads(base64.b64decode(data["content"])), data["sha"]


def publish_github(repo, files_repo, project, files, entry):
    ensure_catalog_branch(repo)
    home = files_repo
    if entry["id"] == LAUNCHER_ID:
        home = repo
        tag, title, notes = f'{entry["id"]}-{entry["version"]}', f'{entry["name"]} {entry["version"]}', entry["notes"] or entry["name"]
    else:
        files = {s: f.rename(f.with_name(entry["builds"][s]["sha256"][:16] + f.suffix)) for s, f in files.items()}
        tag = title = next(iter(files.values())).stem
        notes = ""
    paths = [str(f) for f in files.values()]
    for attempt in range(3):  # the connection can drop during a big upload
        if gh("release", "view", tag, "--repo", home).returncode == 0:
            # Left over from a publish that stopped halfway.
            made = gh("release", "upload", tag, *paths, "--repo", home, "--clobber")
        else:
            made = gh("release", "create", tag, *paths, "--repo", home, "--title", title,
                      "--notes", notes, f'--latest={str(entry["id"] == LAUNCHER_ID).lower()}')
        if made.returncode == 0:
            break
        print(f"Upload attempt {attempt + 1} failed: {made.stderr.strip()}", flush=True)
        time.sleep(5)
    else:
        fail(f"couldn't create release {tag}.\n{made.stderr}")
    for system, file in files.items():
        entry["builds"][system]["url"] = f"https://github.com/{home}/releases/download/{tag}/{quote(file.name)}"
    # The catalog changes last, so players never see a build that isn't there yet.
    upload_banner(repo, project, entry)
    save_catalog(repo, f'{entry["name"]} {entry["version"]}', lambda catalog: merge(catalog, dict(entry)))


def upload_banner(repo, project, entry):
    """Banners live next to the catalog. A changed picture gets a new name, so nobody sees a stale copy."""
    if "banner" not in entry:
        return
    name = banner_name(entry)
    entry["banner"]["url"] = f"https://raw.githubusercontent.com/{repo}/catalog/{name}"
    if gh("api", f"repos/{repo}/contents/{name}?ref=catalog", "--jq", ".sha").returncode == 0:
        return
    body = {"message": f'Banner for {entry["id"]}', "branch": "catalog",
            "content": base64.b64encode((project / "store/banner.jpg").read_bytes()).decode()}
    for attempt in range(5):
        saved = gh("api", "-X", "PUT", f"repos/{repo}/contents/{name}", "--input", "-", body=body)
        if saved.returncode == 0:
            return
        time.sleep(1 + attempt)  # another game published at the same moment
    fail(f"the banner couldn't be uploaded.\n{saved.stderr}")


def save_catalog(repo, message, change):
    """Applies `change` to the newest catalog. Returns False when there was nothing to change."""
    for attempt in range(5):
        catalog, sha = read_catalog(repo)
        changed = change(catalog)
        if changed is None:
            return False
        body = {"message": message, "branch": "catalog",
                "content": base64.b64encode(json.dumps(changed, indent=1).encode()).decode()}
        if sha:
            body["sha"] = sha
        saved = gh("api", "-X", "PUT", f"repos/{repo}/contents/catalog.json", "--input", "-", body=body)
        if saved.returncode == 0:
            return True
        time.sleep(1 + attempt)  # another game published at the same moment
    fail(f"the catalog couldn't be updated.\n{saved.stderr}")


def files_repo():
    """Where games' files go. Leave it out of launcher_config.json to keep them with the launcher."""
    return json.loads((LAUNCHER / "launcher_config.json").read_text("utf-8")).get("files_repo") or hub_repo()


def hub_repo():
    repo = json.loads((LAUNCHER / "launcher_config.json").read_text("utf-8")).get("hub_repo", "")
    return repo or fail("set hub_repo in launcher_config.json first, like \"yourname/arctic-launcher\".")


def game_id(project):
    return LAUNCHER_ID if project == LAUNCHER else slug(project_setting(project, "config/name", project.name))


def setup(args):
    project = args.project
    if add_presets(project):
        print("Added export_presets.cfg")
    if not project_setting(project, "config/version"):
        path = project / "project.godot"
        text = path.read_bytes().decode("utf-8")
        text, count = re.subn(r"^(config/name=.*?)(\r?\n)", r'\1\2config/version="0.1.0"\2', text, count=1, flags=re.M)
        if not count:
            fail("project.godot has no config/name.")
        path.write_bytes(text.encode("utf-8"))
        print("Set the version to 0.1.0")
    ignore = project / ".gitignore"
    lines = ignore.read_text("utf-8").splitlines() if ignore.exists() else []
    wanted = [line for line in (".godot/", "/export/") if line not in lines]
    if wanted:
        ignore.write_text("\n".join(lines + wanted) + "\n", "utf-8", newline="\n")
        print("Updated .gitignore")
    if project == LAUNCHER:
        return
    store = project / "store"
    if not store.exists():
        store.mkdir()
        (store / ".gdignore").touch()  # keeps Godot from importing it into the game
        (store / "description.txt").write_text(project_setting(project, "config/description") + "\n", "utf-8")
        print("Added store/description.txt. Put a picture about 1920 x 720 next to it as banner.jpg.")
    workflow = project / ".github/workflows/release.yml"
    if not workflow.exists():
        workflow.parent.mkdir(parents=True, exist_ok=True)
        workflow.write_text((HERE / "release-game.yml").read_text("utf-8").replace("HUB_REPO", hub_repo()), "utf-8", newline="\n")
        print("Added .github/workflows/release.yml")
    repos = " and ".join(dict.fromkeys((hub_repo(), files_repo())))
    print(f"In the game's GitHub repo, add a secret named HUB_TOKEN that can write to {repos}.")


def require_write_access(repo):
    """Asks to create a branch that already exists. GitHub refuses, but how it refuses shows whether we may write."""
    branch = gh("api", f"repos/{repo}/git/ref/heads/main", "--jq", ".object.sha")
    if branch.returncode:
        fail(f"can't read the main branch of {repo}.\n{branch.stderr}")
    probe = gh("api", f"repos/{repo}/git/refs", "--input", "-",
               body={"ref": "refs/heads/main", "sha": branch.stdout.strip()})
    if "already exists" not in probe.stdout + probe.stderr:
        fail(f"the token can't write to {repo}. Edit the HUB_TOKEN token on GitHub: add {repo.split('/')[-1]} under "
             f"Repository access, with Contents set to Read and write.\n{probe.stderr}")
    print(f"The token can write to {repo}.")


def check(args):
    version = version_of(args.project)
    require_write_access(hub_repo())
    catalog, _ = read_catalog(hub_repo())
    entries = [catalog.get("launcher") or {}] + catalog.get("games", [])
    current = next((e["version"] for e in entries if e.get("id") == game_id(args.project)), None)
    is_new = version != current
    if is_new and args.project != LAUNCHER:
        require_write_access(files_repo())
    print(f"Version {version} is {'new' if is_new else 'already out'}. Released: {current or 'nothing yet'}.")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(f"new={str(is_new).lower()}\n")


def page(args):
    """Shows a new banner, description or icon without releasing a new version."""
    repo, id = hub_repo(), game_id(args.project)
    if not any(g["id"] == id for g in read_catalog(repo)[0].get("games", [])):
        print("The game isn't out yet. Its page goes up with the first release.")
        return
    entry = {"id": id, **page_fields(args.project)}
    upload_banner(repo, args.project, entry)
    del entry["id"]
    changed = save_catalog(repo, f"Page for {id}", lambda catalog: with_page(catalog, id, entry))
    print("Updated the game's page." if changed else "The game's page is already up to date.")


def build_command(args):
    out = args.out.resolve() if args.out else args.project / "export"
    out.mkdir(parents=True, exist_ok=True)
    (out / ".gdignore").touch()
    build(args.project, find_godot(args.godot), out, [args.only] if args.only else list(PRESETS))


def publish(args):
    project = args.project
    is_launcher = project == LAUNCHER
    name = project_setting(project, "config/name", project.name)
    version = version_of(project)
    if not args.local:
        require_committed(project)
    with tempfile.TemporaryDirectory() as temp:
        out = args.build_dir.resolve() if args.build_dir else Path(temp) / "build"
        if not args.build_dir:
            build(project, find_godot(args.godot), out, list(PRESETS))
        files, builds = {}, {}
        for system in PRESETS:
            program = program_name(project, system)
            if not (out / system / program).is_file():
                continue
            file = out / system / program
            if not is_launcher:
                file = Path(temp) / f"{Path(program).stem}-{version}-{system}.zip"
                zip_build(out / system, program, file)
            with file.open("rb") as f:
                digest = hashlib.file_digest(f, "sha256").hexdigest()
            files[system] = file
            builds[system] = {"exe": program, "sha256": digest, "size": file.stat().st_size}
        if not files:
            fail(f"there are no builds in {out}.")
        notes = args.notes
        if notes is None:
            notes = run(["git", "-C", project, "log", "-1", "--format=%B"]).stdout.strip()
            notes = re.sub(r"^(Co-Authored-By|Signed-off-by):.*\n?", "", notes, flags=re.M | re.I).strip()
        entry = {"id": game_id(project), "name": name, "version": version, "notes": notes, "builds": builds,
                 "published": datetime.now(timezone.utc).isoformat(timespec="seconds"), **page_fields(project)}
        print(f"Uploading {sum(b['size'] for b in builds.values()) / 1048576:.0f} MB...")
        if args.local:
            publish_local(args.local.resolve(), args.base_url, project, files, entry)
        else:
            publish_github(hub_repo(), files_repo(), project, files, entry)
    print(f"Released {name} {version} for {' and '.join(files)}.")


def project_path(text):
    path = Path(text).resolve()
    if not (path / "project.godot").is_file():
        raise argparse.ArgumentTypeError(f"{path} isn't a Godot project")
    return path


parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
commands = parser.add_subparsers(required=True)
for command, action in (("setup", setup), ("check", check), ("page", page), ("build", build_command), ("publish", publish)):
    p = commands.add_parser(command)
    p.add_argument("project", type=project_path)
    p.set_defaults(run=action)
    if command in ("build", "publish"):
        p.add_argument("--godot", help="path to the Godot console program")
    if command == "build":
        p.add_argument("--out", type=Path, help="where to put the builds; defaults to the game's export folder")
        p.add_argument("--only", choices=list(PRESETS), help="build for one system")
    if command == "publish":
        p.add_argument("--notes", help="what's new; defaults to the last commit message")
        p.add_argument("--build-dir", type=Path, help="use builds from the build command instead of building again")
        p.add_argument("--local", type=Path, help="publish into this folder instead of GitHub, to try it out")
        p.add_argument("--base-url", default="http://127.0.0.1:8060", help="address the --local folder is served from")
if __name__ == "__main__":
    args = parser.parse_args()
    args.run(args)
