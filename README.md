<img src="icon.png" width="96" alt="">

# Arctic Launcher

Installs, updates and launches my games, and tracks playtime. For Windows and Linux.

## Download

- **Windows:** [ArcticLauncher.exe](https://github.com/SpearsSandbox/arctic-launcher/releases/latest/download/ArcticLauncher.exe).
  Windows may say it doesn't recognise the app, because it isn't signed. Choose More info, then Run anyway.
- **Linux:** [ArcticLauncher.AppImage](https://github.com/SpearsSandbox/arctic-launcher/releases/latest/download/ArcticLauncher.AppImage).
  Allow it to run as a program first (file properties, or `chmod +x`).

It's a single file. Put it in a folder of its own that you can write to, like one in Documents, so it can update itself.

## Your data

Games, stats and settings are in `%APPDATA%\Arctic` on Windows and `~/.local/share/Arctic` on Linux.
`sessions.jsonl` has one line per play session. Stats stay on your computer; nothing is sent anywhere.

---

## Releasing a new version of a game

1. In Godot, raise the version in Project Settings > Application > Config > Version (turn on Advanced Settings to see it).
2. Commit, and push to `main`. The commit message becomes "What's new" in the launcher.

GitHub builds the game for Windows and Linux, checks that the Linux build starts, and releases both. Pushing without
changing the version releases nothing. The launcher itself works the same way.

## Changing a game's page

Each game has a `store` folder:

- `banner.jpg` is the picture at the top, about 1920 x 720. The bottom edge is covered by the ridge, and wide or
  narrow windows trim the sides or the top, so keep the important part in the middle.
- `description.txt` is the text under the title. A blank line starts a new paragraph.
- `icon.png` is optional. Add a small copy, about 256 x 256, when the game's own icon is over 200 KB.

Push to `main` and the page updates. It doesn't need a new version.

## Adding another game

1. `python tools/publish.py setup "C:/path/to/Game"`, then commit what it added.
2. Put the game in its own GitHub repo. It can be private.
3. Add a secret named `HUB_TOKEN` to that repo: a fine-grained token owned by `SpearsSandbox`, limited to the `arctic-launcher` and
   `arctic-files` repos, with read and write access to Contents. The same token works for every game.

To release from your own computer instead, run `python tools/publish.py publish "C:/path/to/Game"`.

## How it fits together

- This repo holds the launcher and its [releases](https://github.com/SpearsSandbox/arctic-launcher/releases). Games' files are
  kept apart from it, in the repo named by `files_repo` in `launcher_config.json`.
- The list the launcher reads is `catalog.json` on the `catalog` branch. To take a game off the list, remove its entry there.
- `tools/publish.py` does the building and releasing, both on GitHub and on your computer. Building needs Godot 4.8 and
  its export templates.

## Tests

    python tests/run_tests.py
    python tools/publish.py build . --only windows
    python tests/self_update_test.py export/windows/ArcticLauncher.exe

Made with [Godot Engine](https://godotengine.org) ([licence](tools/godot_license.txt)).
