# Wine patches

Patches for Wine 12.0-rc1, applied in filename order with `patch -p1 -N`.

- **02-33** are copies of [Rhino on Linux](https://github.com/Jabern/rhino-linux)'s
  patches with the same names. Rhino's
  [`docs/patches.md`](https://github.com/Jabern/rhino-linux/blob/main/docs/patches.md)
  describes them in detail. Gaps in the numbering are Rhino patches Revit
  doesn't use: 09, 11, 19, 20, 22 and 32.
- **40-57** aren't in Rhino under the same number. 40-51 are for Revit only;
  52-57 are Rhino's 34, 37, 35, 44, 41 and 46.

| Patch | Fixes |
|---|---|
| `02-win32u-menu-alpha-bitmaps` | Menu bitmaps with an alpha channel. |
| `03-dcomp-dxgi-gpu-composition` | DirectComposition composed on the GPU: WebView2 (Home, Project Browser, web dialogs). |
| `04-msvcp-throw-cpp-error` | `_Throw_Cpp_error` instead of a stub. |
| `05-wbemprox-iwbemservices-marshal` | `IWbemServices` across apartments. |
| `06-ncrypt-ecdsa-p256` | Signature length of ECDSA P-256 keys (Revit's DataIntegrity check; upstream imports the keys). |
| `07-x11-child-window-composition` | Child, layered and other-process child windows composed into their top-level window (WPF panes, the DXVK viewport, WebView2 surfaces, the Accelerated Graphics bar). A child's X window follows it to a new parent when it is docked or floated, and is placed again after a restore. |
| `08-gdiplus-flatten-s-curve-beziers` | S-shaped Bezier curves flattened correctly. |
| `10-x11-follow-wm-frame` | Title bar height and placement from the window manager's frame. |
| `12-x11-pointer-warps-while-dragging` | Pointer warps that Xwayland refuses while dragging are made up for, so orbiting with the ViewCube doesn't jump. `WINE_DISABLE_CLIP_CURSOR` turns cursor clipping off. |
| `13-server-refuse-sibling-pid-namespaces` | The wineserver refuses processes from a sibling PID namespace (another Flatpak instance), whose ids it can't signal. |
| `14-opengl-alpha-window-formats` | OpenGL pixel formats with alpha (wined3d's GL renderer). |
| `15-faster-startup` | Font mapping, link-local metadata, module lookups, COM waits, environment lookups. |
| `16-x11-no-focus-steal-from-background` | Background windows don't take the focus. |
| `17-win32u-vulkan-acquire-stall` | Vulkan acquires with no time limit give up after 10 s (DXVK). |
| `18-client-surfaces-follow-resizes` | GL and Vulkan surfaces follow resizes; repaint after the first present at a new size. |
| `21-monitors` | Monitor offsets, work areas and DPI; child windows keep their placement. |
| `23-win32u-kbd-layout-without-custom-lcid` | Keyboard layouts for locales without their own LCID (`en_DK`, `en_SE`). |
| `24-faster-technical-display-mode` | Heap free-list search and a user-space `GetKeyState`. |
| `25-ntdll-srw-release-without-waiters` | Releasing a shared SRW lock nobody waits for. |
| `26-msvcrt-qsort-word-swap` | `qsort` swaps a word at a time. |
| `27-win32u-surface-switch-keeps-gl-vulkan-frames` | Dialogs with a DXVK surface drawn whole when they open. |
| `28-opengl32-ignore-sentinel-shader-names` | Deleting shader and program names 0 and ~0. |
| `29-vcomp-static-loop-wrap` | 32-bit static OpenMP loops with extreme bounds (`vcomp140` is builtin for Revit). |
| `30-winex11-unmanage-captionless-popups` | WPF popups that drop their caption before they are shown stay unmanaged. |
| `31-win32u-layered-window-client-surfaces` | WPF popups and tooltips drawn with `UpdateLayeredWindow` aren't black on Wine 12. |
| `33-ntdll-exact-name-finds-hidden-folders` | A lookup of an exact name finds the prefix's own folders (and `/dev`, `/proc`, `/sys`) that directory listings leave out, so `Z:` paths into them parse. |
| `40-kernelbase-set-thread-ideal-processor-ex` | `SetThreadIdealProcessorEx`, which .NET's server GC calls (the launcher sets `DOTNET_gcServer=1`). |
| `41-user32-dialog-dpi-behavior` | `Set/GetDialogDpiChangeBehavior` and `Set/GetDialogControlDpiChangeBehavior`, imported by Revit; the stubs aborted it. |
| `42-dxgi-unknown-swapchain-format` | `DXGI_FORMAT_UNKNOWN` back buffers from Autodesk OGS, when Revit runs on Wine's builtin dxgi instead of DXVK. |
| `43-server-services-session0` | Services run in session 0, so the Autodesk service reaches RUNNING. |
| `44-riched20-tom-textrange` | TOM tab stops and `Expand`/`Move` range operations, for Revit's text engine on Wine's builtin RichEdit. |
| `45-win32u-cross-process-cursor` | Cursor updates forwarded to the process that owns the cursor (WebView2). |
| `46-ole32-revokedragdrop-other-process` | `RevokeDragDrop` on another process's window is refused instead of crashing Revit when Home loads. |
| `47-ntdll-getprocaddress-without-loader-lock` | `GetProcAddress` doesn't wait for the loader lock for a plain export of a loaded module, as on Windows. Fixes a hang when a model opens. |
| `48-ntdll-actctx-config-probing-path` | Assemblies are also looked up in the folders named by the `.exe.config` `<probing privatePath>`. Needed by the web installer's inner `Setup.exe`. |
| `49-wintrust-blob-signatures-rfc3161-time` | `WinVerifyTrust` on in-memory signatures and RFC 3161 timestamps, so Autodesk packages signed with since-expired certificates verify. |
| `50-kernelbase-regloadappkey-regf-hives` | `RegLoadAppKey` on the registry hive files inside Autodesk's packages, also while another process has them open. |
| `51-msxml3-xmllite-utf8-chunk-boundary` | A UTF-8 character split across two reads of an XML file is kept whole (non-English names in package indexes). |
| `52-winex11-native-child-windows` | X windows of hidden child windows are hidden too, for drawing and input; the top-level window keeps focus when X focus moves into an embedded window. Child X windows are placed in screen pixels, which differ from a window's own above 100 % in programs that are not DPI aware. Without it, Revit's hidden Home page took every click once a model was open. Needed by WebView2-Linux. |
| `53-ntdll-loader-lock-thread-exit` | A thread exiting while another runs thread-detach notifications gives up waiting for the loader lock after 1 s and exits without its detach notifications, instead of waiting forever. More lookups of loaded modules skip the lock, as on Windows. Fixes a case of Revit staying in memory after closing with a model open. |
| `54-win32u-gpu-memory-size-dword` | The 32-bit GPU memory size in the registry is capped at 4 GiB - 1 instead of wrapping to 0 on 8 GiB cards, so WPF uses hardware rendering. |
| `55-server-terminate-process-in-job` | `wineboot -k` doesn't crash the wineserver, which left processes hanging and lost unsaved registry changes. (`revit-2027 --stop` uses `wineserver -k`, which was not affected.) |
| `56-winex11-other-processes-frames-after-restore` | Pages of the Edge WebView2 runtime (`REVIT_WEBVIEW=edge`) don't stay black after their window is minimized and restored. |
| `57-dwrite-natural-text` | WPF text without merged letters, and no crash when a window mixes aliased and antialiased text. |


## Applying

```sh
cd wine-12.0-rc1
for p in ../revit-linux/patches/*.patch; do patch -p1 -N < "$p"; done
```

`tests/verify.sh <wine-12.0-rc1 tree>` checks that the series applies to a
clean tree. `patches/dxvk` has one fix for DXVK's `d3d9.dll`, built by CI.
