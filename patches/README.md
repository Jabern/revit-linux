# Wine patches

These patches target **Wine 12.0-rc1** and are applied in filename order by
`install.sh`, with `patch -p1 -N`, the same way Rhino on Linux's CI applies its
own. They are compatibility work for Revit 2027, not upstream submissions.

The series has two parts:

- **02-33: shared with [rhino-linux](https://github.com/Jabern/rhino-linux).**
  Each file is an identical copy of Rhino on Linux's patch of the same name,
  so the two runtimes carry the same generic Wine fixes. Their full
  description, the problem each solves and how it was checked are in Rhino on
  Linux's
  [`docs/patches.md`](https://github.com/Jabern/rhino-linux/blob/main/docs/patches.md).
  The numbers are Rhino's; the gaps are Rhino patches Revit doesn't take.
- **40-54: Revit only.** Fixes found while running Revit 2027, rebased onto
  12.0-rc1 and the shared patches. The field notes in
  [`revit-2027-wine`](https://github.com/Jabern/revit-2027-wine/blob/main/docs/GUIDE.md)
  have the evidence for each.

| Patch | Fixes |
|---|---|
| `02-win32u-menu-alpha-bitmaps` | Menu bitmaps with an alpha channel. |
| `03-dcomp-dxgi-gpu-composition` | DirectComposition composed on the GPU: WebView2 (Home, Project Browser, web dialogs). |
| `04-msvcp-throw-cpp-error` | `_Throw_Cpp_error` instead of a stub. |
| `05-wbemprox-iwbemservices-marshal` | `IWbemServices` across apartments. |
| `06-ncrypt-ecdsa-p256` | Signature length of ECDSA P-256 keys (Revit's DataIntegrity check; upstream imports the keys). |
| `07-x11-child-window-composition` | Child, layered and other-process child windows composed into their top-level window (WPF panes, the DXVK viewport, WebView2 surfaces, the Accelerated Graphics bar). |
| `08-gdiplus-flatten-s-curve-beziers` | S-shaped Bezier curves flattened correctly. |
| `10-x11-follow-wm-frame` | Title bar height and placement from the window manager's frame. |
| `12-x11-pointer-warps-while-dragging` | Pointer warps that Xwayland refuses while a button is held are made up for, so dragging the ViewCube past the screen edge (Revit moves the pointer back) keeps orbiting instead of jumping; `WINE_DISABLE_CLIP_CURSOR` turns cursor clipping off. |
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
| `47-ntdll-getprocaddress-without-loader-lock` | `GetProcAddress` finds a plain export without waiting for the loader lock when another thread holds it, as Windows does. Fixes a hang when a model opens: Revit's UI thread, inside native `msftedit`, waited for the loader lock while an exiting thread held it and waited for `msftedit`'s own lock. |
| `48-ntdll-actctx-config-probing-path` | Assemblies found in the folders an application's `.exe.config` names (`<probing privatePath>`), as Windows does: the inner `Setup.exe` of Autodesk's web installer keeps its DLLs there. |
| `49-wintrust-blob-signatures-rfc3161-time` | `WinVerifyTrust` on a signature passed as a memory block, and RFC 3161 timestamps: Autodesk's packages are signed by certificates that have since expired, and are valid by their timestamp. |
| `50-kernelbase-regloadappkey-regf-hives` | `RegLoadAppKey` on the registry hive files inside Autodesk's packages, also while another process has them open. |
| `51-msxml3-xmllite-utf8-chunk-boundary` | A UTF-8 character split across two reads of an XML file is kept whole (non-English names in package indexes). |
| `52-winex11-native-child-windows` | X windows of child windows are clipped away, for drawing and for input, while they or an ancestor are hidden, and shown and hidden with them. That includes a child hidden while its parent was already hidden (only `WS_VISIBLE` changes, no `SWP_HIDEWINDOW`) and containers without an X window of their own. Without this, Revit's hidden Home page caught every click once a model was open. Win32 painting doesn't cover a window marked `__wine_x11_native_child`, and the toplevel keeps the Win32 focus when X focus moves into an embedded window (`NotifyInferior`), so typing reaches the Project Browser. For the native WebView2 (see the WebView2 hand-off), whose own winex11 patches create those windows; harmless without them. |
| `53-ntdll-loader-lock-thread-exit` | A thread that exits while another thread runs thread-detach notifications no longer waits forever for the loader lock: after a second it exits without its own notifications. Also, like Windows, `GetModuleHandle` of a loaded DLL, forwarded exports, `RtlPcToFileHeader` and a `FreeLibrary` that isn't the last one don't wait for the loader lock. Fixes Revit staying in memory after closing with a model open: `TextEngine.dll`'s thread detach released a D3D11 device, and DXVK waited for its worker thread, whose own exit waited for the loader lock. |
| `54-win32u-gpu-memory-size-dword` | The 32-bit `HardwareInformation.MemorySize` registry value is capped at 4 GiB - 1, as on Windows, instead of wrapping: `ULONG_MAX` is 64-bit in Wine's Unix code, so an 8 GiB GPU got 0. WPF reads that value and, seeing no video memory, reported rendering Tier 0 on such GPUs; it now reports Tier 2. Not Revit-specific: any WPF app that checks `RenderCapability.Tier` benefits. Upstream Wine has the same bug. |

## Moving to Wine 12.0-rc1

Until this update the series was 28 patches on Wine 11.18, numbered 01-34.
Most of them were copies of Rhino on Linux's patches from October 2026;
Rhino has since merged, replaced or removed them. Each old patch went as
follows.

| Old patch | Now | Why |
|---|---|---|
| `01-vcomp-dynamic-init-next-i8` | removed | Wine 12.0-rc1 implements `_vcomp_for_dynamic_init_i8`/`_next_i8`. |
| `02-ntdll-threadpool-worker-leak` | removed | Capped thread pools; Windows has no such cap, and Rhino removed it (upstream ends idle workers after 5 s). |
| `03-set-thread-ideal-processor-ex` | `40` | Kept for .NET's server GC. |
| `04-wine-x11-layered-and-depth-match` | `07` | Rhino's newer version. |
| `05-wine-menu-alpha-blend` | `02` | Rhino's newer version, which only blends bitmaps with real alpha. |
| `06-wine-dcomp-webview2-visual-hosting` | `03` | Replaced: frames are composed on the GPU instead of copied through a DIB. |
| `07-wine-dcomp-hidden-target-guards` | `03` | Guarded the DIB copies of old 06, which are gone. |
| `08-wine-layered-child-windows` | `07` | Merged there. |
| `09-wine-msvcp-throw-cpp-error` | `04` | Same patch. |
| `10-wine-user32-dialog-dpi-behavior` | `41` | Still stubs upstream. |
| `11-wine-dxgi-unknown-swapchain-format` | `42` | Kept. |
| `12-wbemprox-iwbemservices-marshal` | `05` | Same patch. |
| `13-wine-services-session0` | `43` | Rebased (upstream moved `add_process_view`). |
| `14-wine-comctl32-taskdialog` | removed | Revit gets Wine's full `TaskDialog` from comctl32 v6; v5 has none on Windows either. |
| `15-wine-ncrypt-ecdsa-p256` | `06` | Upstream imports P-256 keys; only the signature length is left. |
| `16-wine-faster-startup` | `15` | Same patch. |
| `17-rhino-greet-x11-startup` | removed | Rhino start-screen behaviour; nothing in Revit needs it. |
| `18-x11-client-surface-repaint` | `18` | Rhino's newer version. |
| `19-wine-multimonitor-child-maximize` | `21` | Merged there. |
| `20-wine-xrandr-primary-anchor` | `21` | Merged there. |
| `21-gdiplus-flatten-s-curve-beziers` | `08` | Same patch. |
| `22-win32u-kbd-layout-without-custom-lcid` | `23` | Same patch. |
| `23-ntdll-srw-release-without-waiters` | `25` | Same patch. |
| `24-msvcrt-qsort-word-swap` | `26` | Same patch. |
| `30-riched20-tom-textrange` | `44` | Kept. |
| `31-win32u-cross-process-cursor` | `45` | Kept. |
| `33-ole32-revokedragdrop-other-process` | `46` | Kept. |
| `34-winex11-dcomp-target-onscreen` | removed | Worked around old 04 and 06; patch 07 gives layered child windows X windows of their own. |

Rhino patches Revit doesn't take: `09` (RhinoScript's `HtmlBox`), `11`
(per-version taskbar class), `12` (Rhino's pointer warps), `13` (Flatpak PID
namespaces), `19` (dark-mode theme setting), `20` (Rhino's command history)
and `22` (Rhino's material previews).

## Applying

```sh
cd wine-12.0-rc1
for p in ../revit-linux/patches/*.patch; do patch -p1 -N < "$p"; done
```

`tests/verify.sh <clean wine-12.0-rc1 tree>` applies the whole series to a
copy of the tree, as above.
`install.sh` records the patch-set hash in `.revit-linux-patchset` in the
source tree and skips re-applying a matching set.
