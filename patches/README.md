# Wine patches

These patches target Wine 11.18 and are applied in filename order by
`install.sh`. They are compatibility work for Revit 2027, not upstream-quality
submissions as-is. Several are snapshots of larger investigations; see
[`../docs/GUIDE.md`](https://github.com/Jabern/revit-2027-wine/blob/main/docs/GUIDE.md)
in the companion repository for the full evidence trail.

| Patch | Fixes |
|---|---|
| `01-vcomp-dynamic-init-next-i8` | 64-bit `_vcomp_for_dynamic_init_i8` / `_vcomp_for_dynamic_next_i8`, imported by Revit's rendering plug-in. |
| `02-ntdll-threadpool-worker-leak` | Worker threads left behind by the thread pool. |
| `03-set-thread-ideal-processor-ex` | `SetThreadIdealProcessorEx` for .NET and RevitWorker. |
| `04-wine-x11-layered-and-depth-match` | Layered/depth-matched X11 child windows, XDamage plumbing and offscreen presentation. |
| `05-wine-menu-alpha-blend` | Menu bitmaps with an alpha channel. |
| `06-wine-dcomp-webview2-visual-hosting` | DirectComposition visual hosting for WebView2 (`dcomp`, `dxgi`, `wined3d`, `winex11`). |
| `07-wine-dcomp-hidden-target-guards` | Stop DComp timer redraws and wined3d copies while an ancestor is hidden; fixes the white workspace/ribbon after leaving Home. |
| `08-wine-layered-child-windows` | Real X surfaces for `WS_EX_LAYERED` child windows (the Accelerated Graphics bar). |
| `09-wine-msvcp-throw-cpp-error` | `_Throw_Cpp_error` instead of a stub. |
| `10-wine-user32-dialog-dpi-behavior` | Dialog DPI change behaviour exports imported by Revit. |
| `11-wine-dxgi-unknown-swapchain-format` | Accept `DXGI_FORMAT_UNKNOWN` backbuffers from Autodesk OGS. |
| `12-wbemprox-iwbemservices-marshal` | Marshal `IWbemServices` across apartments. |
| `13-wine-services-session0` | Services run in session 0, so the Autodesk service reaches RUNNING. |
| `14-wine-comctl32-taskdialog` | Minimal v5 `TaskDialog`/`TaskDialogIndirect`. |
| `15-wine-ncrypt-ecdsa-p256` | ECDSA P-256 key import for Revit's DataIntegrity path. |
| `16-wine-faster-startup` | Font mapping, link-local metadata, module lookups, COM waits and environment lookups; ported from rhino-linux. |
| `17-rhino-greet-x11-startup` | Start-screen/X11 startup behaviour inherited from the Rhino workstream. |
| `18-x11-client-surface-repaint` | Repaint client surfaces after resize/first present. |
| `19-wine-multimonitor-child-maximize` | Keep maximized child windows in their parent's coordinate space. |
| `20-wine-xrandr-primary-anchor` | Keep the primary monitor anchored under Xwayland bridges. |
| `21-gdiplus-flatten-s-curve-beziers` | Flatten S-shaped Bezier wires (Grasshopper, and Revit curve previews). |
| `22-win32u-kbd-layout-without-custom-lcid` | Keyboard layouts for locales without their own LCID (`en_DK`, `en_SE`); ported from rhino-linux. |
| `23-ntdll-srw-release-without-waiters` | Don't wake threads when a shared SRW lock has no exclusive waiter; ported from rhino-linux. |
| `24-msvcrt-qsort-word-swap` | Swap aligned `qsort` elements 4/8 bytes at a time; ported from rhino-linux. |
| `30-riched20-tom-textrange` | TOM tab stops and `Expand`/`Move` range operations for text-heavy views. |
| `31-win32u-cross-process-cursor` | Forward cursor updates to the process that owns the cursor (WebView2). |
| `33-ole32-revokedragdrop-other-process` | Refuse `RevokeDragDrop` on another process's window. |
| `34-winex11-dcomp-target-onscreen` | Keep DirectComposition child targets on screen when layered. |

## Applying

```sh
for p in patches/*.patch; do patch -p1 < "$p"; done
```

The full stack was checked against a pristine `wine-11.18` checkout: all 28
patches apply in order. `install.sh` records the patch-set hash in
`.revit-linux-patchset` in the source tree and skips re-applying a matching
set.

## Upstream status

The generic fixes (`16`, `22`, `23`, `24`) are the most likely candidates for
Wine upstream; the Revit-specific DirectComposition, layered-window and
riched20 patches need review and tests before submission.
