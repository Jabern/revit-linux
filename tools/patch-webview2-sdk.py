#!/usr/bin/env python3
"""Make WebView2 SDK 1.0.2478.35 work with the bundled runtime 103.

Autodesk's WebBrowserControl (Revit Project Browser pane) calls
`CoreWebView2Settings.IsReputationCheckingRequired = false`. In SDK 1.0.2478.35
that property is backed by `ICoreWebView2Settings8`, which only exists in
runtime 116+. The bundled runtime is 103.0.1264.77, so the cast throws
NotImplementedException and the Project Browser pane stays blank
("Unable to cast to Microsoft.Web.WebView2.Core.Raw.ICoreWebView2Settings8").

This patch rewrites `CoreWebView2Settings.set_IsReputationCheckingRequired`
into an empty method body (tiny header, single `ret` IL instruction), so the
SDK never queries ICoreWebView2Settings8. The only behavioural change is that
SmartScreen download reputation checking keeps its default in this SDK copy.

Note: naively replacing the first IL byte with `ret` inside the original
try/catch body makes the JIT throw System.InvalidProgramException
("Common Language Runtime detected an invalid program"), because `ret` is not
legal inside a protected region. Rewriting the body as a tiny method (which
has no exception clauses) avoids that.

Usage:
    patch-webview2-sdk-103.py <Microsoft.Web.WebView2.Core.dll> [--revert]
"""

import os
import shutil
import sys

DEFAULT_OFFSET = 0x109E0  # SDK 1.0.2478.35, verified fat header below
FAT_HEADER_PREFIX = bytes.fromhex("1b 30 03 00 4a 00 00 00")
TINY_RET = bytes.fromhex("06 2a")  # tiny header (1 byte of IL) + ret


def find_body_offset(data: bytes) -> int:
    """Return the file offset of the setter's method body.

    Uses dnfile when available; otherwise falls back to the offset verified
    for SDK 1.0.2478.35.
    """
    try:
        import dnfile  # type: ignore
    except ImportError:
        print("dnfile not importable; using known offset for SDK 1.0.2478.35")
        return DEFAULT_OFFSET

    pe = dnfile.dnPE(data=data)
    for typedef in pe.net.mdtables.TypeDef:
        if str(typedef.TypeName) != "CoreWebView2Settings":
            continue
        for method in typedef.MethodList:
            if str(method.row.Name) == "set_IsReputationCheckingRequired":
                return pe.get_offset_from_rva(method.row.Rva)
    raise SystemExit("error: set_IsReputationCheckingRequired not found "
                     "(unexpected SDK layout)")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    dll = sys.argv[1]
    revert = "--revert" in sys.argv
    backup = dll + ".orig-sdk103"

    if revert:
        shutil.copyfile(backup, dll)
        print("reverted", dll, "from", backup)
        return 0

    with open(dll, "rb") as fh:
        data = bytearray(fh.read())

    off = find_body_offset(bytes(data))
    body = bytes(data[off:off + 8])
    print("method body at file offset 0x%x: %s" % (off, body.hex(" ")))

    if body[0] & 3 == 2 and body[1:2] == b"\x2a":
        print("already patched (tiny ret body); nothing to do")
        return 0

    if body[:len(FAT_HEADER_PREFIX)] != FAT_HEADER_PREFIX:
        print("error: %s is not the WebView2 SDK this patch knows (unexpected method header); "
              "left unchanged" % dll, file=sys.stderr)
        return 1

    try:
        with open(backup, "xb") as fh:
            fh.write(data)
        print("backup written to", backup)
    except FileExistsError:
        print("backup already exists:", backup)

    data[off:off + len(TINY_RET)] = TINY_RET
    # written next to it and renamed: Revit never loads a half-written DLL
    with open(dll + ".new", "wb") as fh:
        fh.write(data)
    os.replace(dll + ".new", dll)
    print("patched: setter is now an empty tiny method (ret only)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
