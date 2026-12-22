# Development

## Building Wine

`./install.sh --build-wine` compiles Wine 12.0-rc1 with `patches/` instead of
downloading the runtime. It needs `bison`, `flex`, `gcc`, `mingw-w64` with its
C++ compilers, and the X11, Vulkan and FreeType headers. `ccache` speeds up
rebuilds. `--wine-src DIR` uses a Wine tree you already have.

A runtime built this way has no WebView2-Linux and uses DXVK's release
`d3d9.dll` as it is. To add WebView2-Linux, unpack a
[release](https://github.com/Jabern/WebView2-Linux/releases) and run its
`install.sh ~/.local/share/wine-revit`.

`tests/verify.sh WINE_SRC` checks that the series applies to a clean tree.

## Building the Flatpak

```bash
flatpak install --user flathub org.flatpak.Builder
flatpak run org.flatpak.Builder --user --install --install-deps-from=flathub \
    --force-clean build-flatpak flatpak/io.github.jabern.RevitOnLinux.yml
```

## CI

- `build-wine.yml` builds the runtime from `patches/`, builds DXVK's
  `d3d9.dll` with `patches/dxvk`, adds the pinned WebView2-Linux release
  (`WEBVIEW2_LINUX_VERSION`, `WEBVIEW2_LINUX_SHA256`) and runs
  `tests/setup-test.sh`. Run by hand with **Publish archive** to attach the
  runtime to a pre-release tagged `vX-runtime`, then pin its URL and checksum in `install.sh`
  (`WINE_RELEASE_URL`, `WINE_RELEASE_SHA256`).
- Release tags are `vX.Y.Z` for the app, the same version as in
  `flatpak/io.github.jabern.RevitOnLinux.metainfo.xml`, and `vX.Y.Z-runtime`
  for a runtime. No `-rc1` or `-beta`: the app compares the numbers. Publish
  the runtime first, push its pin in `install.sh`, then publish the app.
- `test-setup.yml` checks the scripts and runs `tests/verify.sh`.
- `flatpak.yml` builds the Flatpak. On a release it publishes the signed
  repository to GitHub Pages and attaches `RevitOnLinux.flatpak`. A
  pre-release only gets an unsigned bundle, which needs no key. Runtime
  releases (tags ending in `-runtime`) get none.

## Signing the Flatpak repository

Not set up yet. Steps:

1. `gpg --quick-gen-key "Revit on Linux Flatpak" ed25519 sign never` (no
   passphrase, only for this repository).
2. `gpg --export <FINGERPRINT> > flatpak/revit-on-linux.gpg` and commit it.
3. Add the secret `FLATPAK_GPG_PRIVATE_KEY`
   (`gpg --armor --export-secret-keys <FINGERPRINT>`) and the variable
   `FLATPAK_GPG_KEY_ID` (the fingerprint) to the repository settings.
4. Serve the `gh-pages` branch with GitHub Pages. The first release creates it.

## Prefix notes

- Don't run `wineboot -u` on an existing prefix: it rewrites registry state and
  can leave Home white. `deploy-revit.sh` and the launcher only update the
  prefix's timestamp to the runtime's `wine.inf`. `deploy-revit.sh
  --update-prefix` runs Wine's updater anyway.
- Edge WebView2 uses wined3d's Vulkan renderer
  (`HKCU\Software\Wine\AppDefaults\msedgewebview2.exe\Direct3D`), written by
  `deploy-revit.sh`.
- `WINENTSYNC=0` is the default in the config; Revit starts more reliably
  without ntsync.
- `REVIT_WEBVIEW_WATCH=1` starts the old X11 WebView2 window watcher. It isn't
  needed with patches 03 and 07.
- With Edge, Revit's WebView2 SDK setting is patched by
  `tools/patch-webview2-sdk.py`.
