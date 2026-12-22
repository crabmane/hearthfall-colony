# Desktop builds

The game comes as four downloads. Each has the game, a short `READ ME FIRST.txt` for the player, and the licenses of the engine and the fonts.

| Download | For |
| --- | --- |
| `HearthfallColony-windows.zip` | 64-bit Windows 10 and later |
| `HearthfallColony-linux.tar.gz` | 64-bit Linux PCs |
| `HearthfallColony-linux-arm64.tar.gz` | ARM Linux, such as a Raspberry Pi 5 |
| `HearthfallColony-macos.zip` | Macs, with Apple silicon or Intel |

## Get them from GitHub

GitHub makes new builds for every pull request and every change to `main`, then plays each one on the system it is for. Open **Actions**, choose **Desktop builds** and the newest run, and look under **Artifacts**. Downloading needs a GitHub account, and GitHub keeps the files for 90 days. The steps are in `.github/workflows/desktop.yml`.

GitHub is short of Apple silicon Macs. A run whose Mac never got a machine is marked as failed, although nothing in the game failed. **Re-run failed jobs** asks for one again. The app is the same one that is played on the Intel Mac.

## Make them yourself

This needs a Linux machine with Node 18 or later, `zip`, and Godot 4.7.2 with its export templates.

```bash
GODOT=/path/to/godot tools/build_desktop.sh
```

The downloads land in `builds/release/`. The script first runs `tools/restore_assets.mjs`, which fetches the pictures and fonts that git leaves out from the published game and checks each one against `assets.lock.json`.

The version number comes from `config/version` in `project.godot`, and the icon is the project's own. The players' notes are in `docs/desktop/`.

## Check a build

```bash
node tools/desktop_check.mjs builds/release/HearthfallColony-linux.tar.gz pictures
```

This plays a finished build on the machine it runs on. It opens the build as it is, starts a colony, closes the window from outside, opens the game again, and checks that the same colony comes back. It also checks that the time in the game is the machine's own local time. Then it tries full screen and **Save and quit**. Pictures and logs go to the folder named last. The saves go to a folder of their own that is deleted afterwards, so nobody's colony is touched.

Add `--weather` to turn on the real weather too and see whether it arrives. That asks two services on the internet, so when they do not answer the check says so and still passes.

Add `--minds` to turn the AI colonists on as well and wait until one of them thinks. Ollama has to be running. The game downloads the small model through it, about 1.3 GB, unless it is there already. When the model cannot be downloaded the check says so and still passes. GitHub does this on Windows and Linux, but not on its Macs, which are slow or scarce.

On Linux it needs `wmctrl` and a window manager.

## The security warnings

The builds are not signed by a company that Windows and macOS know, so both warn players the first time. `READ ME FIRST.txt` tells them how to go on. Two things would take the warnings away, and both cost money: an Apple developer account to notarize the Mac app, and a code signing certificate for Windows.
