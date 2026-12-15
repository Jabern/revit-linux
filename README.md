# Revit on Linux

An experimental installer for **Autodesk Revit 2027 on Wine**. It builds a
patched Wine 12.0-rc1 runtime, prepares a prefix for Revit's WPF UI, WebView2
panes and DXVK viewport, and installs the official Autodesk media from a local
extracted download.

This is the installable companion to
[`revit-2027-wine`](https://github.com/Jabern/revit-2027-wine), which contains
the field notes and the original Wine investigation. Everything here is
experimental; use it on a copy of your data and keep a backup of the prefix.

## Requirements

- An x86-64 Linux desktop with Vulkan (NVIDIA, AMD or Intel).
- An extracted Revit 2027 download containing `Setup.exe`, `x64/`, `Content/`
  and the other media folders.
- About 25 GB free for the prefix, plus build space for Wine.
- `curl`, `python3`, `cabextract`, `tar`, and the usual Wine build tools
  (`gcc`, `mingw-w64` with its C++ compilers, X11 headers, `bison`, `flex`).
  Wine 12 builds its ICU DLL with the MinGW C++ compiler; `install.sh` stops
  if it is missing. `ccache` is optional but makes rebuilds much faster.
- Your own Autodesk account and licence. No licensing component is modified or
  bypassed.

## Install

```bash
git clone https://github.com/Jabern/revit-linux.git
cd revit-linux
./install.sh --media ~/Downloads/Revit_2027 --prefix ~/.wine-revit
```

`--media` is the extracted download, not the downloaded `.exe`. The installer:

1. builds Wine 12.0-rc1 with the 31 patches in `patches/` (or reuses a runtime
   whose `.revit-linux-patchset` matches);
2. creates the prefix, installs Microsoft core fonts and DXVK; a prefix whose
   `.update-timestamp` already matches the runtime's `wine.inf` is not run
   through `wineboot -u` again;
3. installs the prerequisites from the Revit media, the Autodesk licensing
   service and Identity Manager;
4. extracts the AdIX packages and applies their registry hives;
5. installs the per-user launcher, the desktop entry and the `adskidmgr://`
   sign-in handler.

To prepare or repair the runtime and prefix without installing Revit:

```bash
./install.sh --prefix ~/.wine-revit
```

To use a Wine source tree you already prepared, pass `--wine-src <DIR>`. The
tree must be a Wine 12.0-rc1 tree, clean or carrying the matching
`.revit-linux-patchset` marker. A default source tree left from an older Wine
version is replaced.

## Use

```bash
revit-2027                 # open Revit (Home)
revit-2027 --template      # open the default multi-discipline metric template
revit-2027 model.rvt       # open a project (Linux paths are converted)
revit-2027 --stop          # stop this prefix
revit-2027 --logs          # print the newest Revit journal
revit-2027 --winecfg       # open winecfg for this prefix
```

The launcher reads `~/.config/revit-linux/config`, written by the installer.
`REVIT_PREFIX` and `REVIT_WINE` override it.

## Status

Tested on 2026-12-15 with the Wine 12.0-rc1 runtime, on the reference machine
(NVIDIA, KDE Plasma on Wayland with XWayland) and its existing NTFS prefix.

| Area | State |
|---|---|
| Wine runtime with the Revit patch stack | builds; all 31 patches apply to a clean Wine 12.0-rc1 tree |
| Prefix preparation, fonts, DXVK, DLL rules | works |
| Revit media extraction and licensing | works (manual-tested on 11.18; licence and sign-in carry over to 12.0-rc1) |
| Home (WebView2) | renders without the old X11 watcher; redraws after returning from a model |
| Opening a model from Home or the command line | works; fixed a hang when a model opens (patch 47) |
| Ribbon, tooltips, drop-downs, File menu (WPF) | render |
| Project Browser (WebView2) | renders; select and double-click open views. In 1 of 4 opens it stayed white until the mouse moved over it |
| DXVK 3D and plan views, ViewCube orbit | render and redraw live |
| Drawing walls | live preview, temporary dimensions and snaps; undo works |
| WebView2 dialogs (Account, sign-in) | not tested on 12.0-rc1 |
| Exiting Revit | the journal records the exit, but `Revit.exe` keeps running; `revit-2027 --stop` ends it (same on 11.18) |
| Flatpak / prebuilt runtime | not yet |

## Prefix and runtime updates

These matter when changing the Wine runtime under an existing Revit prefix
(found on the reference NTFS prefix):

- **Do not re-run `wineboot -u` on an existing prefix.** On Wine 11.18 it
  rewrote registry state and left WebView2's Home surface white.
  `deploy-revit.sh` keeps the existing registry and only stamps the prefix with
  the new runtime's `wine.inf` time. Use `--update-prefix` to force Wine's
  updater.
- **Re-stamp after reinstalling the runtime.** `make install` can refresh
  `share/wine/wine.inf`. If its time no longer matches the prefix's
  `.update-timestamp`, Wine runs `wineboot -u` on the next start. Run
  `deploy-revit.sh` again, or write the new time yourself:
  `stat -c %Y <runtime>/share/wine/wine.inf > <prefix>/.update-timestamp`.
- **The X11 WebView2 watcher is off.** Wine 12's patches 03 and 07 compose
  WebView2's surfaces into Revit's window. `REVIT_WEBVIEW_WATCH=1` starts the
  old watcher for comparison.
- **WebView2 uses wined3d's Vulkan renderer**
  (`HKCU\Software\Wine\AppDefaults\msedgewebview2.exe\Direct3D`,
  `renderer=vulkan`), as in Rhino on Linux. `deploy-revit.sh` writes it.
- **Revit's prefix starts more reliably with `WINENTSYNC=0`.** The launcher
  reads it from `~/.config/revit-linux/config`; `deploy-revit.sh` writes `0`
  by default. `WINENTSYNC=1` can be set explicitly to test the ntsync path.
- A **new** prefix is still initialised with `wineboot -i` normally.

Known limitations:

- `Revit.exe` doesn't exit after **Exit**; use `revit-2027 --stop`.
- WebView2 panes sometimes show their first frame only once they repaint:
  the Project Browser can stay white until the mouse moves over it.
- The bundled WebView2 runtime is 103; Revit's newer SDK setting is patched
  locally by `tools/patch-webview2-sdk.py`.
- The DXVK drag preview is a single frame; builtin wined3d can ghost.
- `riched20` `ITextPara` list methods remain unimplemented.
- The Revit driver string is reported as "Unknown"; cosmetic.

## Patch stack

The patch stack is ordered; see [`patches/README.md`](patches/README.md).
Patches 02-31 are copies of [`rhino-linux`](https://github.com/Jabern/rhino-linux)'s
patches of the same name, so both runtimes share the same generic Wine fixes:
DirectComposition on the GPU and child-window composition (WebView2 panes, the
DXVK viewport, WPF popups and tooltips), client surfaces that follow resizes,
monitor and DPI fixes, and faster startup. Patches 40-47 are Revit only.

## License

The scripts and documentation are MIT. The files under `patches/` are diffs
against Wine and are provided under Wine's license, LGPL-2.1-or-later.
