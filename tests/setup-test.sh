#!/usr/bin/env bash
# setup-test.sh — run install.sh in a throwaway home folder, the way a new user
# does (release runtime, fresh prefix, no Revit media), and check the result.
# Revit itself is not installed; a stand-in Revit.exe covers the "Revit present"
# paths of deploy-revit.sh.
#
# Usage: tests/setup-test.sh [wine-archive]   (needs curl, tar, xz, cabextract, python3-venv)
# With an archive (CI's runtime build), the test uses it instead of downloading the
# release runtime. Leaves nothing behind; set KEEP=1 to keep the test home.
set -uo pipefail

SOURCE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ ! -f "$1" ]; }; then
    echo "Usage: $0 [wine-archive]" >&2
    exit 2
fi
T="$(mktemp -d "${TMPDIR:-/tmp}/revit-setup-test-XXXXXX")"
# Work on what a fresh clone contains: no local Wine build (build-wine/ is ignored).
REPO="$T/revit-linux"
mkdir -p "$REPO"
git -C "$SOURCE" ls-files -z --cached --others --exclude-standard -- install.sh patches tools tests |
    (cd "$SOURCE" && xargs -0 cp --parents -t "$REPO") || exit 1
FAILED=0
pass() { echo "PASS  $*"; }
fail() { echo "FAIL  $*"; FAILED=$((FAILED + 1)); }
check() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi; }
cleanup() { [ -n "${KEEP:-}" ] && { echo "Test home kept in $T"; return; }; rm -rf "$T"; }
trap cleanup EXIT

# Same environment a fresh user session has, without touching the real home folder.
in_home() { env -i PATH=/usr/bin:/bin HOME="$T" USER="${USER:-user}" TMPDIR="$T/tmp" "$@"; }
mkdir -p "$T/tmp"

# Downloads this computer already has (Wine Mono and Gecko, DXVK, the core fonts)
# are reused; the installer still checks each one's checksum.
mkdir -p "$T/.cache/wine" "$T/.cache/revit-linux/fonts"
for f in "$HOME"/.cache/wine/wine-*.msi "$HOME"/.cache/revit-linux/dxvk-*.tar.gz; do
    [ -f "$f" ] && cp --reflink=auto -- "$f" "$T/.cache/${f#"$HOME"/.cache/}"
done
for f in "$HOME"/.cache/revit-linux/fonts/*.exe; do
    [ -f "$f" ] && cp --reflink=auto -- "$f" "$T/.cache/revit-linux/fonts/"
done

# With an archive: seed the new home's download cache with it and give install.sh
# its checksum. The real installer still verifies and extracts it.
if [ "$#" -eq 1 ]; then
    url=$(sed -n 's/^WINE_RELEASE_URL="\(.*\)"$/\1/p' "$REPO/install.sh")
    [ -n "$url" ] || url="https://github.com/Jabern/revit-linux/releases/download/test/$(basename "$1")"
    checksum=$(sha256sum < "$1") || exit 1
    mkdir -p "$T/.cache/revit-linux" &&
        cp -- "$1" "$T/.cache/revit-linux/${url##*/}" &&
        sed -i -e "s|^WINE_RELEASE_URL=.*|WINE_RELEASE_URL=\"$url\"|" \
               -e "s/^WINE_RELEASE_SHA256=.*/WINE_RELEASE_SHA256=\"${checksum%% *}\"/" "$REPO/install.sh" || exit 1
elif ! grep -q '^WINE_RELEASE_URL="https://' "$REPO/install.sh"; then
    echo "install.sh names no release runtime: pass a runtime archive" >&2
    exit 2
fi

PREFIX="$T/.wine-revit"
RUNTIME="$T/.local/share/wine-revit"
WINE="$RUNTIME/bin/wine"
stop_prefix() { in_home WINEPREFIX="$PREFIX" "$RUNTIME/bin/wineserver" -k 2>/dev/null; sleep 2; }

echo "== Fresh install (install.sh, no Revit media)"
if in_home bash "$REPO/install.sh" > "$T/install.log" 2>&1; then pass "install.sh finishes"
else
    fail "install.sh finishes"
    echo "----- install.sh, last lines:"
    tail -25 "$T/install.log"
    echo "-----"
fi
stop_prefix

check "Wine runtime installed" test -x "$WINE"
check "runtime records the release it came from" test -s "$RUNTIME/.revit-linux-runtime"
check "runtime runs on any x86-64 CPU (no ISA level above baseline)" \
    bash -c "test -d '$RUNTIME/bin' && ! find '$RUNTIME/bin' '$RUNTIME/lib/wine/x86_64-unix' -type f -exec readelf -n {} + 2>/dev/null | grep -qE 'x86 ISA needed:.*x86-64-v[2-4]'"
check "prefix has 32-bit system files (WoW64)" test -f "$PREFIX/drive_c/windows/syswow64/kernel32.dll"
check "prefix is stamped for the runtime" \
    bash -c 'test -s "$1/.update-timestamp" && test "$(tr -d '\''\r\n'\'' < "$1/.update-timestamp")" = "$(stat -c %Y "$2/share/wine/wine.inf")"' _ "$PREFIX" "$RUNTIME"
check "DXVK is the native d3d11" bash -c 'test -s "$1" && ! grep -qa "Wine builtin DLL" "$1"' _ "$PREFIX/drive_c/windows/system32/d3d11.dll"
check "Arial is installed" test -f "$PREFIX/drive_c/windows/Fonts/arial.ttf"
check "Segoe UI maps to Tahoma" grep -q '"Segoe UI"="Tahoma"' "$PREFIX/user.reg"
check "Revit.exe gets DXVK" grep -qA3 'AppDefaults\\\\Revit.exe\\\\DllOverrides' "$PREFIX/user.reg"
check "WebView2 uses the Vulkan renderer" grep -qA2 'msedgewebview2.exe\\\\Direct3D' "$PREFIX/user.reg"
check "launcher config saved" grep -q "^REVIT_WINE=\"$WINE\"" "$T/.config/revit-linux/config"
check "ntsync default kept in the config" grep -q '^WINENTSYNC=' "$T/.config/revit-linux/config"
check "revit-2027 launcher installed" test -x "$T/.local/bin/revit-2027"
check "web links open through revit-open-url" grep -q "\"Browsers\"=\"$T/.local/bin/revit-open-url,xdg-open\"" "$PREFIX/user.reg"
check "revit-open-url installed" test -x "$T/.local/bin/revit-open-url"
check "sign-in handler registered" grep -q 'x-scheme-handler/adskidmgr' "$T/.local/share/applications/revit-signin-handler.desktop"
check "Revit menu entry written" grep -q "^Exec=$T/.local/bin/revit-2027 %F" "$T/.local/share/applications/revit-2027.desktop"
check "Revit file types defined" grep -q '\*.rvt' "$T/.local/share/mime/packages/revit-linux.xml"

echo "== Second run keeps the runtime and the prefix"
before="$(stat -c %Y "$WINE" 2>/dev/null)"
if in_home bash "$REPO/install.sh" > "$T/install2.log" 2>&1; then pass "install.sh runs again"
else fail "install.sh runs again"; tail -15 "$T/install2.log"; fi
stop_prefix
check "runtime not extracted again" test -n "$before" -a "$(stat -c %Y "$WINE" 2>/dev/null)" = "$before"
check "existing prefix registry kept" grep -q 'Wine prefix is up to date' "$T/install2.log"

echo "== Repair with Revit present (stand-in Revit.exe)"
REVIT_DIR="$PREFIX/drive_c/Program Files/Autodesk/Revit 2027"
mkdir -p "$REVIT_DIR/d3dcompiler_v2" && touch "$REVIT_DIR/Revit.exe"
printf 'stand-in' > "$REVIT_DIR/d3dcompiler_v2/d3dcompiler_47.dll"
if in_home bash "$REPO/tools/deploy-revit.sh" --prefix "$PREFIX" --wine "$WINE" > "$T/repair.log" 2>&1
then pass "deploy-revit.sh repair finishes"; else fail "deploy-revit.sh repair finishes"; tail -15 "$T/repair.log"; fi
stop_prefix
check "DXVK config placed next to Revit.exe" test -f "$REVIT_DIR/dxvk.conf"
check "Revit's own d3dcompiler_47 used" cmp "$REVIT_DIR/d3dcompiler_v2/d3dcompiler_47.dll" "$PREFIX/drive_c/windows/system32/d3dcompiler_47.dll"
if [ -f "$RUNTIME/lib/wine-revit-dxvk/SHA256SUMS" ]; then
    check "the runtime's fixed DXVK d3d9 (64-bit) installed" cmp "$RUNTIME/lib/wine-revit-dxvk/x64/d3d9.dll" "$PREFIX/drive_c/windows/system32/d3d9.dll"
    check "the runtime's fixed DXVK d3d9 (32-bit) installed" cmp "$RUNTIME/lib/wine-revit-dxvk/x32/d3d9.dll" "$PREFIX/drive_c/windows/syswow64/d3d9.dll"
fi

echo "== Launcher"
check "revit-2027 --help" in_home "$T/.local/bin/revit-2027" --help
check "revit-2027 --stop" in_home "$T/.local/bin/revit-2027" --stop

echo
if [ "$FAILED" -eq 0 ]; then echo "All checks passed."; else echo "$FAILED check(s) failed."; fi
exit $(( FAILED > 0 ))
