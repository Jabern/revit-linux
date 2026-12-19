# Revit on Linux

Run Autodesk **Revit 2027** on Linux, with its WPF interface, WebView2 panes and
a DXVK 3D view. Revit on Linux sets up a patched [Wine](https://www.winehq.org)
for Revit, installs Revit from the official Autodesk download and looks after it
for you.

Experimental: use it on copies of your projects and keep a backup. Not
affiliated with Autodesk, Inc. The field notes and the original Wine
investigation are in the companion repository
[`revit-2027-wine`](https://github.com/Jabern/revit-2027-wine).

## What you need

- **Revit 2027 and a license** from your Autodesk account. Download Revit's
  installation files and extract them: the folder holds `Setup.exe`, `x64/`,
  `Content/` and the other media folders. No licensing component is modified
  or bypassed; Revit asks you to sign in when it first starts.
- **A 64-bit Intel or AMD computer** with a graphics card and driver that support
  Vulkan (NVIDIA, AMD or Intel).
- **About 25 GB of free space.**
- **A desktop with X11 or XWayland.** Tested on KDE Plasma (Wayland).

## Install

### The easy way: the app

1. Download [**RevitOnLinux.flatpak**](https://github.com/Jabern/revit-linux/releases/latest/download/RevitOnLinux.flatpak).
2. Double-click it. Your software center (GNOME Software, Discover, …) installs it.
3. Open **Revit on Linux** from your applications menu, click **Get Started**,
   and choose the extracted Revit download. The app checks your computer,
   installs Revit and shows its progress. You never need a terminal.

If double-clicking the file opens nothing, install it from a terminal instead,
either from the download or straight from the signed Flatpak repository:

```bash
flatpak install --user ~/Downloads/RevitOnLinux.flatpak
# or
flatpak install --user https://jabern.github.io/revit-linux/revit-on-linux.flatpakref
```

The Flatpak brings everything it needs and works the same on every
distribution. It keeps Revit and its Windows environment in
`~/.var/app/io.github.jabern.RevitOnLinux/`. If you already installed Revit
from a terminal, the app offers to use that installation instead.

### From a terminal

```bash
git clone https://github.com/Jabern/revit-linux.git
cd revit-linux
./install.sh --media ~/Downloads/Revit_2027
```

`--media` is the extracted download, not the downloaded `.exe`. `install.sh`:

1. downloads the pre-built Wine runtime from GitHub Releases, so nothing is
   compiled (`--build-wine` builds it from `patches/` instead);
2. creates the prefix (`~/.wine-revit`, or `--prefix DIR`) and installs
   Microsoft core fonts and DXVK;
3. installs the prerequisites from the Revit media, the Autodesk licensing
   service and Identity Manager;
4. extracts Revit's packages and applies their registry hives;
5. installs the `revit-2027` launcher, the menu entry, the Revit file types and
   the `adskidmgr://` sign-in handler.

`--content ENUI` picks another content pack (English imperial here; the default
is `ENUM`, English metric), and `--no-materials` skips the 2.9 GB material
library. Run `./install.sh` without `--media` to prepare or repair the runtime
and prefix only.

It needs `curl`, `python3`, `cabextract`, `tar` and `xz`. The pre-built runtime
needs glibc 2.38 or newer (Ubuntu 24.04, Fedora 39, Debian 13, current Arch);
on older systems use the Flatpak.

You can also run the app without Flatpak, from this folder, with
`python3 tools/revit-on-linux.py`. It needs Python with GTK 4 and libadwaita 1.5
or newer:
- **Arch / Manjaro**: `sudo pacman -S --needed python-gobject gtk4 libadwaita`
- **Ubuntu / Debian / Mint**: `sudo apt install python3-gi gir1.2-gtk-4.0 gir1.2-adw-1`
- **Fedora**: `sudo dnf install python3-gobject gtk4 libadwaita`

## Using Revit

Open **Revit 2027** from your applications menu, or double-click a `.rvt` file.
From a terminal:

```bash
revit-2027                 # open Revit (Home)
revit-2027 model.rvt       # open a project (Linux paths are converted)
revit-2027 --template      # a new project from the default metric template
revit-2027 --stop          # close every part of Revit that is still running
revit-2027 --logs          # print the newest Revit journal
revit-2027 --winecfg       # Wine's configuration for this prefix
```

In the Flatpak, the same commands are
`flatpak run --command=revit-2027 io.github.jabern.RevitOnLinux …`.

The launcher reads `~/.config/revit-linux/config`, written by the installer;
`REVIT_PREFIX`, `REVIT_WINE` and `REVIT_WEBVIEW` in the environment override it.

Revit's web panes (Home, the Project Browser, Dynamo, the Autodesk sign-in) use
the Edge WebView2 runtime that Revit's installer puts in the prefix. The runtime
also carries [WebView2-Linux](https://github.com/Jabern/WebView2-Linux), a Linux
Chromium that Wine embeds in Revit's windows: set `REVIT_WEBVIEW=native` (in the
config file or the environment) to use it. It isn't the default yet because the
account menu's **Account Details** dialog stays empty with it, and the Autodesk
sign-in uses the same kind of window. A runtime without WebView2-Linux always
uses Edge.

## Updating and uninstalling

**Check for updates** in the app, your software center or `flatpak update`
brings new versions, signed by this project. Without Flatpak, run `git pull`
and `./install.sh` again: it replaces the Wine runtime when this version comes
with a newer one, and keeps the prefix, Revit and your sign-in.

**Uninstall** in the app removes Revit and everything it installed.
`flatpak uninstall --delete-data io.github.jabern.RevitOnLinux` removes the app
too.

## Troubleshooting

- **Something broke after an update or a crash**: **Repair** in the app (or
  `./install.sh` again) sets up Revit's Windows environment again, without losing
  your files, settings or sign-in.
- **Revit is stuck, or won't open again**: **Revit is stuck** in the app, or
  `revit-2027 --stop`. Revit keeps running after **Exit**; this ends it.
- **The Project Browser stays white**: move the mouse over it. WebView2 panes
  sometimes show their first frame only once they repaint.
- **Revit hangs while a model opens**: the runtime is older than patch 47;
  update it (**Check for updates**, or `./install.sh`).
- **Still stuck?** [Open an issue](https://github.com/Jabern/revit-linux/issues)
  with your distribution, desktop, graphics card and the problem report from the
  app's menu.

## Status

Tested on 2026-12-15 with the Wine 12.0-rc1 runtime, on the reference machine
(NVIDIA, KDE Plasma on Wayland with XWayland) and its existing prefix.

| Area | State |
|---|---|
| Wine runtime with the Revit patch stack | builds; all 31 patches apply to a clean Wine 12.0-rc1 tree |
| Prefix preparation, fonts, DXVK, DLL rules | works |
| Revit media extraction and licensing | works (tested on 11.18; license and sign-in carry over to 12.0-rc1) |
| Home (WebView2) | renders; redraws after returning from a model |
| Opening a model from Home or the command line | works; fixed a hang when a model opens (patch 47) |
| Ribbon, tooltips, drop-downs, File menu (WPF) | render |
| Project Browser (WebView2) | renders; select and double-click open views. In 1 of 4 opens it stayed white until the mouse moved over it |
| DXVK 3D and plan views, ViewCube orbit | render and redraw live |
| Drawing walls | live preview, temporary dimensions and snaps; undo works |
| WebView2 dialogs (Account, sign-in) | not tested on 12.0-rc1 |
| WebView2-Linux in place of Edge | v0.1.1 (2026-12-20): Home with thumbnails, the Project Browser (double-click, search) and Dynamo (splash, start page, New, library search) work; the account menu's **Account Details** dialog stays empty (its page load is aborted; Edge shows it). `REVIT_WEBVIEW=edge` still selects Edge |
| Exiting Revit | the journal records the exit, but `Revit.exe` keeps running; `revit-2027 --stop` ends it |
| The app and the Flatpak | new; CI builds them, not yet tested with a full Revit install |

Other known limitations:

- With `REVIT_WEBVIEW=edge`, the WebView2 runtime is the 103 that comes with
  Revit; Revit's newer SDK setting is patched locally by
  `tools/patch-webview2-sdk.py`.
- DXVK is 3.2.1 (Dynamo's 3D preview needs 3.1.1 or later). Its `d3d9.dll` is
  rebuilt in CI with `patches/dxvk`, which stops a crash when WPF creates a
  surface on its own memory, and ships in the runtime (`lib/wine-revit-dxvk`);
  a runtime you build yourself uses DXVK's release as it is.
- The DXVK drag preview is a single frame; builtin wined3d can ghost.
- `riched20` `ITextPara` list methods remain unimplemented.
- The Revit driver string is reported as "Unknown"; cosmetic.

## Prefix and runtime updates

These matter when changing the Wine runtime under an existing Revit prefix:

- **Don't run `wineboot -u` on an existing prefix.** On Wine 11.18 it
  rewrote registry state and left WebView2's Home surface white.
  `deploy-revit.sh` keeps the existing registry and only stamps the prefix with
  the new runtime's `wine.inf` time; the launcher does the same before each
  start, so the Flatpak and a terminal install can take turns on one prefix.
  `deploy-revit.sh --update-prefix` forces Wine's updater.
- **The X11 WebView2 watcher is off.** Wine 12's patches 03 and 07 compose
  WebView2's surfaces into Revit's window. `REVIT_WEBVIEW_WATCH=1` starts the
  old watcher for comparison.
- **WebView2 uses wined3d's Vulkan renderer**
  (`HKCU\Software\Wine\AppDefaults\msedgewebview2.exe\Direct3D`,
  `renderer=vulkan`), as in Rhino on Linux. `deploy-revit.sh` writes it.
- **Revit's prefix starts more reliably with `WINENTSYNC=0`.** The launcher
  reads it from `~/.config/revit-linux/config`; `deploy-revit.sh` writes `0`
  by default. `WINENTSYNC=1` tests the ntsync path.

## What the patches do

Stock Wine shows blank panes, misplaces windows or hangs with Revit. This
project keeps 31 patches for Wine 12.0-rc1 in [`patches/`](patches);
[patches/README.md](patches/README.md) lists them all.

- **Patches 02-31** are copies of [Rhino on Linux](https://github.com/Jabern/rhino-linux)'s
  patches of the same name, so both runtimes share the same generic fixes:
  DirectComposition on the GPU and child-window composition (WebView2 panes,
  the DXVK viewport, WPF popups and tooltips), client surfaces that follow
  resizes, monitor and DPI fixes, and faster startup.
- **Patches 40-47** are Revit only: services in session 0 (Autodesk
  licensing), dialog DPI behavior, an unknown swap-chain format, rich edit
  text ranges, cursors and drag and drop across processes, and
  `GetProcAddress` without the loader lock (the hang when a model opens).

### Building Wine yourself

`./install.sh --build-wine` compiles Wine with the patches instead of
downloading it. It needs `bison`, `flex`, `gcc`, `mingw-w64` with its C++
compilers (Wine 12 builds its ICU DLL with them) and the X11, Vulkan and
FreeType development headers; `ccache` makes rebuilds much faster.
`--wine-src DIR` uses a Wine 12.0-rc1 tree you already have. A runtime built
this way has no WebView2-Linux, so Revit uses Edge; to add it, unpack a
[WebView2-Linux release](https://github.com/Jabern/WebView2-Linux/releases)
and run its `install.sh ~/.local/share/wine-revit`.

To build the Flatpak from this repository:

```bash
flatpak install --user flathub org.flatpak.Builder
flatpak run org.flatpak.Builder --user --install --install-deps-from=flathub \
    --force-clean build-flatpak flatpak/io.github.jabern.RevitOnLinux.yml
```

### Continuous integration

- [`build-wine.yml`](.github/workflows/build-wine.yml) builds the Wine runtime
  from `patches/`, adds the WebView2-Linux release pinned in the workflow
  (`WEBVIEW2_LINUX_VERSION`, `WEBVIEW2_LINUX_SHA256`), checks it and installs it
  into a fresh home folder
  (`tests/setup-test.sh`). Run by hand with **Publish archive**, it attaches the
  runtime to a pre-release; pin its URL and checksum in `install.sh`
  (`WINE_RELEASE_URL`, `WINE_RELEASE_SHA256`).
- [`test-setup.yml`](.github/workflows/test-setup.yml) checks the scripts and
  applies the patch series to a clean Wine tree (`tests/verify.sh`).
- [`flatpak.yml`](.github/workflows/flatpak.yml) builds the Flatpak. On a
  release it publishes the signed Flatpak repository to GitHub Pages and attaches
  `RevitOnLinux.flatpak` to the release.

### Publishing the Flatpak

The Flatpak repository is signed with a GPG key kept for this project:

1. Create a signing key without a passphrase, only for this repository:
   `gpg --quick-gen-key "Revit on Linux Flatpak" ed25519 sign never`.
2. Save its public half as `flatpak/revit-on-linux.gpg`:
   `gpg --export <FINGERPRINT> > flatpak/revit-on-linux.gpg`, and commit it.
3. In the repository's settings, add the secret `FLATPAK_GPG_PRIVATE_KEY`
   (`gpg --armor --export-secret-keys <FINGERPRINT>`) and the variable
   `FLATPAK_GPG_KEY_ID` (the fingerprint).
4. Under **Pages**, serve the `gh-pages` branch. The first release creates it.

## Credits

- [Rhino on Linux](https://github.com/Jabern/rhino-linux): the shared Wine
  patches, the app and the Flatpak this project's are built from.
- [DXVK](https://github.com/doitsujin/dxvk) by Philip Rebohle and contributors
  runs Revit's Direct3D.
- [WebView2-Linux](https://github.com/Jabern/WebView2-Linux) runs Revit's web
  panes.
- [regipy](https://github.com/mkorman90/regipy) reads the registry hives in
  Revit's packages, and [pefile](https://github.com/erocarrera/pefile) reads its
  executables.

## License

- Patches in `patches/` follow Wine's LGPL 2.1+ license.
- Scripts, the app and configs are MIT.
- Autodesk and Revit are trademarks of Autodesk, Inc. This project ships none of
  Autodesk's files: Revit is installed from your own download.
