#!/usr/bin/env bash
# deploy-revit.sh — prepare a Wine prefix for Autodesk Revit and install the
# desktop integration. Safe to re-run; every step checks what is already there.
#
#   1. prefix initialisation
#   2. fonts (Microsoft core fonts) and font substitutions
#   3. DXVK and per-application DLL rules
#   4. post-install fixes, once Revit is installed in the prefix
#   5. launcher, desktop entry and the Autodesk sign-in handler
#
# Usage: deploy-revit.sh --prefix <PREFIX> --wine <WINE> [--update-prefix]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/revit-linux"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/revit-linux"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_DIR="$HOME/.local/bin"
PYTHON="$DATA_DIR/revit-linux/venv/bin/python"
[ -x "$PYTHON" ] || PYTHON=python3

PREFIX=""
WINE_BIN=""
UPDATE_PREFIX=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --wine) WINE_BIN="$2"; shift 2 ;;
        --update-prefix) UPDATE_PREFIX=1; shift ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done
[ -n "$PREFIX" ] && [ -x "$WINE_BIN" ] || { echo "Usage: $0 --prefix <PREFIX> --wine <WINE> [--update-prefix]" >&2; exit 1; }

# process_prefix PID: the Wine prefix a process runs in, by Wine's rule: WINEPREFIX,
# else $HOME/.wine, else the user's home from passwd. The fallback applies only to
# a Wine process (one that maps ntdll.so). Status 1 when its environment can't be read.
process_prefix() {
    local env have home
    env="$(tr '\0' '\n' 2>/dev/null < "/proc/$1/environ")" || return 1
    have="$(sed -n '/^WINEPREFIX=/{s///p;q}' <<< "$env")"
    [ -n "$have" ] && { echo "$have"; return 0; }
    grep -q '/ntdll[.]so$' "/proc/$1/maps" 2>/dev/null || return 0
    home="$(sed -n '/^HOME=/{s///p;q}' <<< "$env")"
    [ -n "$home" ] || home="$(getent passwd "$(id -u)" | cut -d: -f6)"
    echo "$home/.wine"
}
# revit_running PREFIX: whether Revit runs in PREFIX. Its launcher (tools/revit)
# holds the prefix's lock while Revit runs, also from another Flatpak instance; a
# Revit started some other way shows as a process of the prefix.
revit_running() {
    local lock="$1/.revit-launcher.lock" want dir comm prefix
    if [ -f "$lock" ] && ! flock -n "$lock" true 2>/dev/null; then return 0; fi
    want="$(readlink -m "$1")"
    # Wine names the process as it was started, so revit.exe counts too.
    for dir in /proc/[0-9]*; do
        [ -O "$dir" ] || continue
        read -r comm 2>/dev/null < "$dir/comm" || continue
        [ "${comm,,}" = revit.exe ] || continue
        # an environment that can't be read may be this prefix's: count it
        prefix="$(process_prefix "${dir#/proc/}")" || { [ -e "$dir" ] || continue; return 0; }
        [ "$(readlink -m "$prefix")" = "$want" ] && return 0
    done
    return 1
}
# hold_lock -s|-x FILE: take FILE's flock, waiting up to 2 seconds (a holder that
# has just ended lets go within a second), and keep it until this script exits, in a
# helper process: nothing the script starts (a wineserver, say) can keep it
# afterwards. Works across Flatpak instances, unlike process ids. Status 1: held
# elsewhere; 2: FILE can't be opened, or no GNU tail to keep it.
hold_lock() {
    tail --pid=$$ --version > /dev/null 2>&1 || return 2
    exec 8<>"$2" || return 2
    flock -w 2 "$1" 8 || { exec 8>&-; return 1; }
    tail --pid=$$ -f /dev/null < /dev/null > /dev/null 2>&1 &
    exec 8>&-
}
if revit_running "$PREFIX"; then
    echo "error: Revit is running in $PREFIX; close it (or run revit-2027 --stop), then try again" >&2
    exit 1
fi
# A prefix this project makes: the folder didn't exist or was empty (install.sh's
# marker aside). Only such a prefix is marked .revit-linux-created, which lets the
# setup app's Uninstall remove it.
FRESH=0
if [ -z "$(ls -A "$PREFIX" 2>/dev/null | grep -vxE '[.]revit-maintenance([.]lock)?')" ]; then FRESH=1; fi
mkdir -p "$PREFIX"
# Run by install.sh, which holds the lock; else hold it here (see install.sh).
if [ "${REVIT_MAINTENANCE:-}" != "$PPID" ]; then
    rc=0; hold_lock -x "$PREFIX/.revit-maintenance.lock" || rc=$?
    if [ "$rc" -eq 1 ]; then
        echo "error: another install or repair is changing $PREFIX, or Revit is starting; try again when it has finished" >&2
        exit 1
    elif [ "$rc" -ne 0 ]; then
        echo "error: could not lock $PREFIX/.revit-maintenance.lock (is $PREFIX writable? GNU tail is needed)" >&2
        exit 1
    fi
    if revit_running "$PREFIX"; then
        echo "error: Revit is running in $PREFIX; close it (or run revit-2027 --stop), then try again" >&2
        exit 1
    fi
fi
REG=""
cleanup() {
    [ -z "$REG" ] || rm -f "$REG"
}
trap cleanup EXIT

WINESERVER_BIN="$(dirname "$WINE_BIN")/wineserver"
export WINEPREFIX="$PREFIX" WINEDEBUG=-all WINEARCH=win64
unset WINEDLLOVERRIDES
# Revit's helpers (licensing, sign-in) outlive Revit; end them before their files
# and settings change. Revit itself isn't running (checked above).
if [ -d "$PREFIX/drive_c" ]; then
    "$WINESERVER_BIN" -k 2>/dev/null || true
    timeout 30 "$WINESERVER_BIN" -w 2>/dev/null || true
fi
RELEASE=2027
REVIT_DIR="$PREFIX/drive_c/Program Files/Autodesk/Revit $RELEASE"

DXVK_VERSION=3.2.1
DXVK_SHA256=18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c

# Microsoft core fonts (redistributable installers), with their published checksums.
declare -A COREFONTS=(
    [andale32]=0524fe42951adc3a7eb870e32f0920313c71f170c859b5f770d82b4ee111e970
    [arial32]=85297a4d146e9c87ac6f74822734bdee5f4b2a722d7eaa584b7f2cbf76f478f6
    [arialb32]=a425f0ffb6a1a5ede5b979ed6177f4f4f4fdef6ae7c302a7b7720ef332fec0a8
    [comic32]=9c6df3feefde26d4e41d4a4fe5db2a89f9123a772594d7f59afd062625cd204e
    [courie32]=bb511d861655dde879ae552eb86b134d6fae67cb58502e6ff73ec5d9151f3384
    [georgi32]=2c2c7dcda6606ea5cf08918fb7cd3f3359e9e84338dc690013f20cd42e930301
    [impact32]=6061ef3b7401d9642f5dfdb5f2b376aa14663f6275e60a51207ad4facf2fccfb
    [times32]=db56595ec6ef5d3de5c24994f001f03b2a13e37cee27bc25c58f6f43e8f807ab
    [trebuc32]=5a690d9bb8510be1b8b4fe49f1f2319651fe51bbe54775ddddd8ef0bd07fdac9
    [verdan32]=c1cb61255e363166794e47664e2f21af8e3a26cb6346eb8d2ae2fa85dd5aad96
    [webdin32]=64595b5abc1080fba8610c5c34fab5863408e806aafe84653ca8575bed17d75a
)

step() { echo "==> $*"; }
# put SRC DST: replace DST in one step, so that nothing ever loads a half-written file.
put() { cp -f "$1" "$2.new.$$" && mv -f "$2.new.$$" "$2"; }

# Writes desktop entry $1 with the text $2, only when it differs and in one
# step: the entry is built next to it under a name menus ignore, then renamed
# over it. Menus that watch the folder never read an empty or half-written
# entry; gnome-menus, which Arc Menu uses, crashed GNOME Shell on one when
# rhino-linux rewrote its entries in place (rhino-linux issue #10). Returns
# non-zero when nothing changed.
revit_write_desktop_entry() {
    local file="$1" text="$2" tmp
    if [ -f "$file" ] && [ "$(< "$file")" = "$text" ]; then
        return 1
    fi
    tmp="${file%/*}/.${file##*/}.$$.tmp"
    if printf '%s\n' "$text" > "$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$file"; then
        return 0
    fi
    rm -f "$tmp"
    return 2
}

sha256_ok() {
    echo "$1  $2" | sha256sum -c --status 2>/dev/null
}

# download <url> <file> <sha256>: cached, verified, atomic
download() {
    local url="$1" file="$2" sum="$3"
    if [ -f "$file" ] && sha256_ok "$sum" "$file"; then return 0; fi
    mkdir -p "$(dirname "$file")"
    curl -fsSL --retry 3 --retry-delay 5 -o "$file.part" "$url"
    if ! sha256_ok "$sum" "$file.part"; then
        rm -f "$file.part"
        echo "error: checksum mismatch for $url" >&2
        return 1
    fi
    mv -f "$file.part" "$file"
}

# 1. Prefix ---------------------------------------------------------------------
# Wine writes .update-timestamp when the prefix matches its wine.inf. Re-running
# `wineboot -u` on an existing Revit prefix under a changed runtime rewrote
# registry state and left WebView2's Home surface white (tested 2026-12-04).
# Keep the existing registry by default; pass --update-prefix to force Wine's
# updater. New prefixes still initialise normally.
WINE_INF=""
for candidate in "$(dirname "$WINE_BIN")/../share/wine/wine.inf" \
                 "$(dirname "$WINE_BIN")/../loader/wine.inf"; do
    if [ -f "$candidate" ]; then WINE_INF="$candidate"; break; fi
done
stamp="$(tr -d '\r' < "$PREFIX/.update-timestamp" 2>/dev/null || true)"
# .revit-linux-creating is there while `wineboot -i` runs: a prefix whose creation
# was interrupted is created again. It then becomes .revit-linux-created, which also
# tells the setup app's Uninstall that this project made the prefix.
CREATING="$PREFIX/.revit-linux-creating"
if [ ! -d "$PREFIX/drive_c" ] || [ -f "$CREATING" ]; then
    step "Creating Wine prefix $PREFIX"
    # an interrupted creation goes on with what was known when it started
    if [ -f "$CREATING" ]; then FRESH="$(cat "$CREATING" 2>/dev/null)"; fi
    echo "${FRESH:-0}" > "$CREATING"
    # wineboot installs Wine Mono and Gecko into a new prefix (the tested prefix has
    # Mono). Staged in Wine's cache, they install without a download prompt, which
    # without a display would wait for an answer that never comes.
    ADDON_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/wine"
    while read -r addon sum; do
        download "https://dl.winehq.org/wine/$addon" "$ADDON_CACHE/${addon##*/}" "$sum" ||
            echo "warning: could not download ${addon##*/}; Wine will ask to install it" >&2
    done <<'ADDONS'
wine-mono/11.3.0/wine-mono-11.3.0-x86.msi df2dfc1665c2511882e7cabd56eafd0c0a3d94e5a7e86f969277f6c189d418d3
wine-gecko/2.47.4/wine-gecko-2.47.4-x86.msi 26cecc47706b091908f7f814bddb074c61beb8063318e9efc5a7f789857793d6
wine-gecko/2.47.4/wine-gecko-2.47.4-x86_64.msi e590b7d988a32d6aa4cf1d8aa3aa3d33766fdd4cf4c89c2dcc2095ecb28d066f
ADDONS
    timeout 900 "$WINE_BIN" wineboot -i ||
        { echo "error: creating the Wine prefix did not finish; run this again" >&2; exit 1; }
    timeout 600 "$WINESERVER_BIN" -w 2>/dev/null || true
    if [ "${FRESH:-0}" = 1 ]; then
        mv -f "$CREATING" "$PREFIX/.revit-linux-created"
    else
        rm -f "$CREATING"
    fi
elif [ -n "$WINE_INF" ] && [ "$stamp" = "$(stat -c %Y "$WINE_INF")" ]; then
    step "Wine prefix is up to date"
elif [ "$UPDATE_PREFIX" -eq 1 ]; then
    step "Updating Wine prefix $PREFIX (forced)"
    timeout 900 "$WINE_BIN" wineboot -u || echo "warning: the prefix update did not finish" >&2
else
    step "Keeping the existing prefix registry (use --update-prefix to force an update)"
    [ -n "$WINE_INF" ] && printf '%s' "$(stat -c %Y "$WINE_INF")" > "$PREFIX/.update-timestamp"
fi
timeout 30 "$WINESERVER_BIN" -w 2>/dev/null || true

# 2. Fonts ----------------------------------------------------------------------
FONTS_DIR="$PREFIX/drive_c/windows/Fonts"
if [ ! -f "$FONTS_DIR/arial.ttf" ]; then
    step "Installing Microsoft core fonts"
    command -v cabextract >/dev/null || { echo "error: cabextract is required" >&2; exit 1; }
    tmp="$(mktemp -d)"
    for font in "${!COREFONTS[@]}"; do
        download "https://downloads.sourceforge.net/corefonts/$font.exe" \
                 "$CACHE_DIR/fonts/$font.exe" "${COREFONTS[$font]}"
        cabextract -q -L -F '*.ttf' -d "$tmp" "$CACHE_DIR/fonts/$font.exe"
    done
    cp -f "$tmp"/*.ttf "$FONTS_DIR/"
    rm -rf "$tmp"
fi

# Wine opens web links with this (the Flatpak has it in its own bin folder).
if [ -n "${FLATPAK_ID:-}" ]; then OPEN_URL=/app/bin/revit-open-url; else OPEN_URL="$BIN_DIR/revit-open-url"; fi

REG="$(mktemp --suffix=.reg)"
{
    echo 'Windows Registry Editor Version 5.00'
    echo
    echo '[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts]'
    for ttf in "$FONTS_DIR"/*.ttf; do
        file="$(basename "$ttf")"
        name="$(fc-scan --format '%{fullname[0]}' "$ttf" 2>/dev/null || true)"
        echo "\"${name:-${file%.ttf}} (TrueType)\"=\"$file\""
    done
    echo
    # Segoe UI is not redistributable; Wine's Tahoma has matching metrics for UI text.
    echo '[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]'
    for face in "Segoe UI" "Segoe UI Semibold" "Segoe UI Light" "Segoe UI Semilight"; do
        echo "\"$face\"=\"Tahoma\""
    done
    echo
    # 3. DLL rules: DXVK for Revit's own processes only. WebView2 and the licensing
    # agent stay on Wine's builtin Direct3D/DirectComposition, which hosts web content.
    echo '[HKEY_CURRENT_USER\Software\Wine\DllOverrides]'
    echo '"d3dcompiler_47"="native,builtin"'
    echo
    for exe in Revit.exe RevitWorker.exe; do
        echo "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\$exe\\DllOverrides]"
        echo '"d3d9"="native"'
        echo '"d3d10core"="native"'
        echo '"d3d11"="native"'
        echo '"dxgi"="native"'
        echo '"vcomp140"="builtin"'
        echo
    done
    for exe in msedgewebview2.exe AdskLicensingAgent.exe AdskIdentityManager.exe; do
        echo "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\$exe\\DllOverrides]"
        echo '"d3d9"="builtin"'
        echo '"d3d10core"="builtin"'
        echo '"d3d11"="builtin"'
        echo '"dxgi"="builtin"'
        echo
    done
    # WebView2 on wined3d's Vulkan renderer, as Rhino on Linux does: Home
    # redraws when Revit returns to it from a model.
    echo '[HKEY_CURRENT_USER\Software\Wine\AppDefaults\msedgewebview2.exe\Direct3D]'
    echo '"renderer"="vulkan"'
    echo
    # Web links (Autodesk sign-in) open through revit-open-url, which gives the
    # browser its own environment back; see that script.
    echo '[HKEY_CURRENT_USER\Software\Wine\WineBrowser]'
    echo "\"Browsers\"=\"$OPEN_URL,xdg-open\""
    echo
} > "$REG"
step "Applying font and DLL configuration"
timeout 300 "$WINE_BIN" regedit /S "$REG" ||
    { echo "error: applying the registry settings did not finish; run this again" >&2; exit 1; }

step "Installing DXVK $DXVK_VERSION"
DXVK_TARBALL="$CACHE_DIR/dxvk-$DXVK_VERSION.tar.gz"
download "https://github.com/doitsujin/dxvk/releases/download/v$DXVK_VERSION/dxvk-$DXVK_VERSION.tar.gz" \
         "$DXVK_TARBALL" "$DXVK_SHA256"
tmp="$(mktemp -d)"
tar -xzf "$DXVK_TARBALL" -C "$tmp"
for dll in d3d9 d3d10core d3d11 dxgi; do
    put "$tmp/dxvk-$DXVK_VERSION/x64/$dll.dll" "$PREFIX/drive_c/windows/system32/$dll.dll"
    put "$tmp/dxvk-$DXVK_VERSION/x32/$dll.dll" "$PREFIX/drive_c/windows/syswow64/$dll.dll"
done
rm -rf "$tmp"
# The runtime's d3d9, built from the same DXVK with patches/dxvk (WPF's surfaces on
# its own memory), when the runtime has one for this DXVK version.
fixed="$(dirname "$(dirname "$WINE_BIN")")/lib/wine-revit-dxvk"
if [ "$(cat "$fixed/VERSION" 2>/dev/null)" = "$DXVK_VERSION" ]; then
    (cd "$fixed" && sha256sum --quiet -c SHA256SUMS) || { echo "error: the runtime's DXVK d3d9 does not match its checksums" >&2; exit 1; }
    put "$fixed/x64/d3d9.dll" "$PREFIX/drive_c/windows/system32/d3d9.dll"
    put "$fixed/x32/d3d9.dll" "$PREFIX/drive_c/windows/syswow64/d3d9.dll"
fi

# 4. Post-install fixes -----------------------------------------------------------
if [ -f "$REVIT_DIR/Revit.exe" ]; then
    step "Applying Revit post-install fixes"
    # Revit's graphics compile shaders at runtime; Wine's builtin compiler is not
    # sufficient, so use the compiler Revit ships with.
    if [ -f "$REVIT_DIR/d3dcompiler_v2/d3dcompiler_47.dll" ]; then
        put "$REVIT_DIR/d3dcompiler_v2/d3dcompiler_47.dll" "$PREFIX/drive_c/windows/system32/d3dcompiler_47.dll"
    fi
    put "$SCRIPT_DIR/dxvk-revit.conf" "$REVIT_DIR/dxvk.conf"
    # The bundled WebView2 runtime predates the SDK Revit ships; see docs/how-it-works.md.
    if [ -f "$REVIT_DIR/Microsoft.Web.WebView2.Core.dll" ]; then
        "$PYTHON" "$SCRIPT_DIR/patch-webview2-sdk.py" "$REVIT_DIR/Microsoft.Web.WebView2.Core.dll" >/dev/null ||
            echo "warning: the WebView2 SDK was not patched; with REVIT_WEBVIEW=edge, Revit's web panes may stay empty" >&2
    fi
fi
timeout 30 "$WINESERVER_BIN" -w 2>/dev/null || true

# 5. Configuration and desktop integration ----------------------------------------
# config_set KEY VALUE: set KEY="VALUE" and keep every other line (the setup app
# keeps its own settings in the same file).
CONFIG_FILE="$CONFIG_DIR/config"
config_set() {
    mkdir -p "$CONFIG_DIR"
    [ -f "$CONFIG_FILE" ] || echo "# revit-linux configuration (written by deploy-revit.sh)" > "$CONFIG_FILE"
    # \ " $ ` escaped: the launcher reads the value as written (read_config in tools/revit)
    { grep -v "^$1=" "$CONFIG_FILE" || true
      printf '%s="%s"\n' "$1" "$(printf '%s' "$2" | sed 's/[\\"$`]/\\&/g')"; } > "$CONFIG_FILE.tmp"
    mv -f "$CONFIG_FILE.tmp" "$CONFIG_FILE"
}
step "Saving the launcher configuration"
config_set REVIT_PREFIX "$PREFIX"
config_set REVIT_WINE "$WINE_BIN"
config_set REVIT_RELEASE "$RELEASE"
if ! grep -q '^WINENTSYNC=' "$CONFIG_FILE"; then
    # ${NAME:-DEFAULT}: the launcher keeps WINENTSYNC from the environment when it is set
    cat >> "$CONFIG_FILE" <<'EOF'
# Revit's prefix initialises more reliably without Wine's ntsync path.
WINENTSYNC="${WINENTSYNC:-0}"
EOF
fi

# Revit's icon, for the menu entry and the setup app. It comes from the user's own
# installation; it is not part of this repository.
ICON="$DATA_DIR/revit-linux/revit-$RELEASE.png"
if [ -f "$REVIT_DIR/Revit.exe" ] && [ ! -s "$ICON" ]; then
    mkdir -p "$(dirname "$ICON")"
    "$PYTHON" "$SCRIPT_DIR/extract-icon.py" "$REVIT_DIR/Revit.exe" IDI_APPICON_REVIT "$ICON" || true
fi

# The Flatpak exports its own menu entries (the setup app, Revit and the Autodesk
# sign-in handler) and has the launcher in its own bin folder.
if [ -n "${FLATPAK_ID:-}" ]; then
    step "Prefix ready: $PREFIX"
    exit 0
fi

step "Installing launcher and desktop entries"
mkdir -p "$BIN_DIR" "$DATA_DIR/applications" "$DATA_DIR/icons/hicolor/256x256/apps"
install -m 755 "$SCRIPT_DIR/revit" "$BIN_DIR/revit-$RELEASE"
install -m 755 "$SCRIPT_DIR/revit-signin-handler" "$BIN_DIR/revit-signin-handler"
install -m 755 "$SCRIPT_DIR/revit-open-url" "$BIN_DIR/revit-open-url"
# The X11 reparent watcher for WebView2 surfaces. Wine 12 doesn't need it; the
# launcher starts it only with REVIT_WEBVIEW_WATCH=1.
for f in revit-webview-watchd.py webview-watch.exe x11_tree x11_reparent; do
    install -m 755 "$SCRIPT_DIR/$f" "$BIN_DIR/$f"
done
[ -s "$ICON" ] && install -m 644 "$ICON" "$DATA_DIR/icons/hicolor/256x256/apps/revit-$RELEASE.png"
# .rvt, .rfa and .rte files open in Revit from the file manager.
mkdir -p "$DATA_DIR/mime/packages"
if ! cmp -s "$SCRIPT_DIR/revit-on-linux-mime.xml" "$DATA_DIR/mime/packages/revit-linux.xml"; then
    install -m 644 "$SCRIPT_DIR/revit-on-linux-mime.xml" "$DATA_DIR/mime/packages/revit-linux.xml"
    command -v update-mime-database >/dev/null && update-mime-database "$DATA_DIR/mime" || true
fi

changed=0
if revit_write_desktop_entry "$DATA_DIR/applications/revit-$RELEASE.desktop" "$(cat <<EOF
[Desktop Entry]
Type=Application
Name=Autodesk Revit $RELEASE
Comment=Autodesk Revit $RELEASE (Wine)
Exec=$BIN_DIR/revit-$RELEASE %F
Icon=revit-$RELEASE
Terminal=false
Categories=Graphics;Engineering;
MimeType=application/x-revit-project;application/x-revit-family;application/x-revit-template;
StartupWMClass=revit.exe
StartupNotify=true
EOF
)"; then
    changed=1
fi

# Autodesk sign-in returns to the application through an adskidmgr:// link opened
# by the browser; route it to the Identity Manager inside the prefix.
if revit_write_desktop_entry "$DATA_DIR/applications/revit-signin-handler.desktop" "$(cat <<EOF
[Desktop Entry]
Type=Application
Name=Autodesk sign-in (Revit)
Exec=$BIN_DIR/revit-signin-handler %u
NoDisplay=true
Terminal=false
MimeType=x-scheme-handler/adskidmgr;x-scheme-handler/adsk.idmgr;
EOF
)"; then
    changed=1
fi
if command -v xdg-mime >/dev/null; then
    # KDE's xdg-mime warns when qtpaths is absent but still writes the defaults.
    xdg-mime default revit-signin-handler.desktop x-scheme-handler/adskidmgr 2>/dev/null || true
    xdg-mime default revit-signin-handler.desktop x-scheme-handler/adsk.idmgr 2>/dev/null || true
fi
if [ "$changed" -eq 1 ] && command -v update-desktop-database >/dev/null; then
    update-desktop-database "$DATA_DIR/applications" || true
fi

step "Prefix ready: $PREFIX"
