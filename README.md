# Revit on Linux

An experimental installer for **Autodesk Revit 2027 on Wine**. It builds a
patched Wine 11.18 runtime, prepares a prefix for Revit's WPF UI, WebView2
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
  (`gcc`, `mingw-w64`, X11 headers, `bison`, `flex`). `ccache` is optional but
  makes rebuilds much faster.
- Your own Autodesk account and licence. No licensing component is modified or
  bypassed.

## Install

```bash
git clone https://github.com/Jabern/revit-linux.git
cd revit-linux
./install.sh --media ~/Downloads/Revit_2027 --prefix ~/.wine-revit
```

`--media` is the extracted download, not the downloaded `.exe`. The installer:

1. builds Wine 11.18 with the 28 patches in `patches/` (or reuses a runtime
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
tree must be clean or carry the matching `.revit-linux-patchset` marker.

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

| Area | State |
|---|---|
| Wine runtime with the Revit patch stack | builds; all 28 patches apply to a clean Wine 11.18 tree |
| Prefix preparation, fonts, DXVK, DLL rules | works |
| Revit media extraction and licensing | works (manual-tested) |
| WPF UI, viewport, WebView2 Home/Project Browser | works on the reference machine |
| Local prefix with the updated launcher | tested on 2026-12-04: Home renders, watcher attaches the WebView2 surface |
| 28-patch runtime on the live prefix | tested: new runtime, preserved 11.18 registry, Home renders |
| Model viewport and Project Browser | tested: `Project1.rvt` and `Penthouse-Farlova.rvt` render; Project Browser tree is populated |
| Flatpak / prebuilt runtime | not yet |

## Prefix and runtime updates

Two things matter when changing the Wine runtime under an existing Revit
prefix (both found on the reference NTFS prefix):

- **Do not re-run `wineboot -u` on an existing prefix.** Under the 28-patch
  runtime it rewrote registry state and left WebView2's Home surface white.
  `deploy-revit.sh` now keeps the existing registry and only stamps the
  prefix with the new runtime's `wine.inf` time. Use `--update-prefix` to force
  Wine's updater.
- **Revit's prefix starts more reliably with `WINENTSYNC=0`.** The launcher
  reads it from `~/.config/revit-linux/config`; `deploy-revit.sh` writes `0`
  by default. `WINENTSYNC=1` can be set explicitly to test the ntsync path.
- A **new** prefix is still initialised with `wineboot -i` normally.

Known limitations carried over from the investigation:

- The bundled WebView2 runtime is 103; Revit's newer SDK setting is patched
  locally by `tools/patch-webview2-sdk.py`.
- The DXVK drag preview is a single frame; builtin wined3d can ghost.
- `riched20` `ITextPara` list methods remain unimplemented.
- The Revit driver string is reported as "Unknown"; cosmetic.

## Patch stack

The patch stack is ordered; see [`patches/README.md`](patches/README.md). It
includes the original Revit fixes plus recent generic fixes ported from
[`rhino-linux`](https://github.com/Jabern/rhino-linux):

- faster startup (font mapping, link-local metadata, module lookups, COM waits);
- keyboard layouts for locales without their own LCID (`en_DK`, `en_SE`);
- shared SRW lock release without waiters;
- word-sized `qsort` swaps.

## License

The scripts and documentation are MIT. The files under `patches/` are diffs
against Wine and are provided under Wine's license, LGPL-2.1-or-later.
