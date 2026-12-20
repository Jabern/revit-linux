# Revit on Linux

Runs Autodesk Revit 2027 on Linux with a patched [Wine](https://www.winehq.org).
It installs Revit from your own Autodesk download and starts it with the right
settings.

This is experimental. Work on copies of your projects. Not affiliated with
Autodesk.

## Requirements

- Revit 2027 installation files from your Autodesk account, extracted (the
  folder with `Setup.exe`, `x64/` and `Content/`). You sign in with your
  Autodesk account the first time Revit starts.
- A 64-bit PC with a Vulkan graphics driver (NVIDIA, AMD or Intel).
- About 25 GB of free space.
- X11 or XWayland. Tested on KDE Plasma (Wayland).

## Install

There is no release yet. Until there is, install from a terminal:

```bash
git clone https://github.com/Jabern/revit-linux.git
cd revit-linux
./install.sh --media ~/Downloads/Revit_2027
```

`--media` is the extracted folder, not the downloaded `.exe`. The script
builds the patched Wine (no pre-built runtime is published yet, so this takes a
while; see [docs/development.md](docs/development.md) for the build
dependencies), creates a Wine prefix in `~/.wine-revit`, installs Revit into
it, and adds a `revit-2027` command, a menu entry and `.rvt` file
associations.

Options:

- `--prefix DIR`: put the prefix somewhere else.
- `--content ENUI`: another content pack (the default is `ENUM`, English metric).
- `--no-materials`: skip the 2.9 GB material library.

It also needs `curl`, `python3`, `cabextract`, `tar` and `xz`.

There is also a setup app (`python3 tools/revit-on-linux.py`, needs GTK 4 and
libadwaita 1.5) and a Flatpak of it. Both are new and have not been tested with
a full Revit install yet.

## Usage

```bash
revit-2027                 # start Revit
revit-2027 model.rvt       # open a model
revit-2027 --template      # new project from the metric template
revit-2027 --stop          # end every Revit process
revit-2027 --logs          # show the latest journal
revit-2027 --winecfg       # Wine configuration for the prefix
```

Settings are in `~/.config/revit-linux/config`. `REVIT_PREFIX`, `REVIT_WINE`
and `REVIT_WEBVIEW` in the environment override them.

Revit's web panes (Home, Project Browser, Dynamo, Account Details, sign-in) use
[WebView2-Linux](https://github.com/Jabern/WebView2-Linux), which the runtime
includes. `REVIT_WEBVIEW=edge` uses the Edge WebView2 runtime that Revit installs
instead; a runtime without WebView2-Linux always uses Edge.

To update, `git pull` and run `./install.sh` again. Your prefix, Revit and
sign-in are kept.

## Known issues

- Revit keeps running after you exit it. `revit-2027 --stop` ends it. When
  you start Revit again, the launcher offers to end the old one if it can see
  that it has no window; that needs `xprop` (in the `xorg-xprop` or
  `x11-utils` package) and `zenity` or `kdialog` for the question. Without
  them, or in the Flatpak, which has no `xprop`, a running Revit always counts
  as open: use `revit-2027 --stop` or "Revit is stuck" in the setup app.
- The Project Browser sometimes stays white until you move the mouse over it.
- With Edge, the WebView2 runtime is version 103, the one Revit ships.
- Dragging in the 3D view shows a single preview frame.

If something else breaks, [open an issue](https://github.com/Jabern/revit-linux/issues)
with your distribution, desktop and graphics card.

## Patches

Stock Wine shows blank panes, misplaces windows or hangs with Revit.
[`patches/`](patches) holds 41 patches for Wine 12.0-rc1;
[patches/README.md](patches/README.md) describes each one. Patches 02-33 are
shared with [Rhino on Linux](https://github.com/Jabern/rhino-linux), 40-54 are
for Revit. DXVK's `d3d9.dll` is also rebuilt with one fix
([`patches/dxvk`](patches/dxvk)).

Building, CI and publishing are described in
[docs/development.md](docs/development.md).

## Credits

- [Rhino on Linux](https://github.com/Jabern/rhino-linux): shared Wine patches,
  the setup app and the Flatpak.
- [DXVK](https://github.com/doitsujin/dxvk) by Philip Rebohle and contributors.
- [WebView2-Linux](https://github.com/Jabern/WebView2-Linux).
- [regipy](https://github.com/mkorman90/regipy) and
  [pefile](https://github.com/erocarrera/pefile).

## License

The patches are LGPL 2.1 or later, like Wine. Everything else is MIT. Autodesk
and Revit are trademarks of Autodesk, Inc. No Autodesk files are included.
