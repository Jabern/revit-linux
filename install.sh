#!/usr/bin/env bash
# ==============================================================================
# Autodesk Revit on Linux — installer
# ==============================================================================
# Usage:
#   ./install.sh --media <DIR>     prepare everything and install Revit from the
#                                  extracted Autodesk download in <DIR>
#   ./install.sh                   prepare the Wine runtime and prefix only
#
# Options:
#   --media <DIR>       extracted Revit download (folder with Setup.exe, x64/, Content/)
#   --prefix <DIR>      Wine prefix (default: the saved one, else ~/.wine-revit)
#   --content <LIST>    content packs to install (default: ENUM = English metric;
#                       e.g. ENUI = English imperial; comma separated)
#   --no-materials      skip the Autodesk material library (2.9 GB)
#   --wine <PATH>       use an existing patched wine binary
#   --build-wine        build the patched Wine runtime from source
#   --wine-src <DIR>    Wine 12.0-rc1 source tree to patch and build (implies --build-wine)
#   -y, --yes           accepted for scripts; the installer asks no questions
#   -h, --help          show this help
# ==============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/revit-linux"
CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/revit-linux/config"
RUNTIME_DIR="$DATA_DIR/wine-revit"
VENV_DIR="$DATA_DIR/revit-linux/venv"
WINE_VERSION=wine-12.0-rc1

# The Wine runtime this version of the installer comes with, built from patches/
# by .github/workflows/build-wine.yml and published as a release asset. With no
# release URL the runtime is built from source.
WINE_RELEASE_URL="https://github.com/Jabern/revit-linux/releases/download/v0.1.0-runtime/wine-revit-12.0-rc1-x86_64.tar.xz"
WINE_RELEASE_SHA256="6e27480ffad266e7a740d3e4efffab4e38ed2e3b62181ecc203c809144369e00"

PREFIX=""
MEDIA=""
CONTENT="ENUM"
NO_MATERIALS=0
WINE_BIN=""
BUILD_WINE=0
WINE_SRC=""

BOLD='\033[1m' RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[0;33m' BLUE='\033[0;34m' NC='\033[0m'
step() { echo -e "\n${BOLD}${BLUE}==> $*${NC}"; }
warn() { echo -e "${YELLOW}warning: $*${NC}" >&2; }
fail() { echo -e "${RED}error: $*${NC}" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --media) MEDIA="$2"; shift 2 ;;
        --prefix) PREFIX="$2"; shift 2 ;;
        --content) CONTENT="$2"; shift 2 ;;
        --no-materials) NO_MATERIALS=1; shift ;;
        --wine) WINE_BIN="$2"; shift 2 ;;
        --build-wine) BUILD_WINE=1; shift ;;
        --wine-src) WINE_SRC="$2"; BUILD_WINE=1; shift 2 ;;
        -y|--yes) shift ;;
        -h|--help) sed -n '5,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) fail "unknown option: $1 (see --help)" ;;
    esac
done
# Without --prefix: the prefix this setup already uses, so that an update or a
# repair never starts a second one.
if [ -z "$PREFIX" ]; then
    [ -f "$CONFIG_FILE" ] && PREFIX="$(sed -n 's/^REVIT_PREFIX="\(.*\)"$/\1/p' "$CONFIG_FILE" | tail -1 | sed 's/\\\(.\)/\1/g')"
    # in the Flatpak, the app's own data folder (~/.var/app/<id>/data)
    if [ -z "$PREFIX" ] && [ -n "${FLATPAK_ID:-}" ]; then PREFIX="$DATA_DIR/prefix"; fi
    PREFIX="${PREFIX:-$HOME/.wine-revit}"
fi
PREFIX="$(readlink -m "$PREFIX")"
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
revit_running "$PREFIX" &&
    fail "Revit is running in $PREFIX; close it (or run revit-2027 --stop), then try again"
[ -z "$MEDIA" ] || [ -f "$MEDIA/x64/RCPCOM/RCPCOM.adix" ] ||
    fail "$MEDIA does not look like an extracted Revit download (x64/RCPCOM/RCPCOM.adix missing)"
# Launchers hold .revit-maintenance.lock shared while their Revit runs; holding it
# exclusive keeps them from starting Revit until this run ends (tools/revit).
mkdir -p "$PREFIX"
rc=0; hold_lock -x "$PREFIX/.revit-maintenance.lock" || rc=$?
[ "$rc" -ne 1 ] ||
    fail "another install or repair is changing $PREFIX, or Revit is starting; try again when it has finished"
[ "$rc" -eq 0 ] ||
    fail "could not lock $PREFIX/.revit-maintenance.lock (is $PREFIX writable? GNU tail is needed)"
revit_running "$PREFIX" &&   # one started before the lock was taken
    fail "Revit is running in $PREFIX; close it (or run revit-2027 --stop), then try again"
# deploy-revit.sh, run by this script, is part of this run: it knows by its parent
export REVIT_MAINTENANCE=$$

# Identifies the patch set a runtime was built from.
patchset_id() {
    cat "$REPO_DIR"/patches/*.patch | sha256sum | cut -c1-16
}

# ------------------------------------------------------------------------------
step "[Step 1/4] Checking requirements"
for tool in curl python3 cabextract tar xz sha256sum flock; do
    command -v "$tool" >/dev/null || fail "'$tool' is required; install it with your package manager"
done
if ! { command -v vulkaninfo >/dev/null && vulkaninfo --summary >/dev/null 2>&1; } &&
   ! ldconfig -p 2>/dev/null | grep -q libvulkan.so.1; then
    warn "no Vulkan driver found; Revit's viewport needs Vulkan (DXVK)"
fi
if [ -n "$MEDIA" ]; then
    mkdir -p "$(dirname "$PREFIX")"
    free_gb=$(( $(df -Pk "$(dirname "$PREFIX")" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
    [ "$free_gb" -ge 25 ] || warn "$free_gb GB free next to $PREFIX; Revit needs about 25 GB"
fi
# The installer's tools read registry hives and Windows executables. The Flatpak
# ships those modules; elsewhere they go into a private virtual environment.
if ! python3 -c 'import regipy, pefile' 2>/dev/null &&
   { [ ! -x "$VENV_DIR/bin/python" ] || ! "$VENV_DIR/bin/python" -c 'import regipy, pefile' 2>/dev/null; }; then
    echo "Creating Python environment for the installer tools"
    python3 -m venv "$VENV_DIR" ||
        fail "could not create a Python environment; install python3-venv (Debian, Ubuntu) or your distribution's venv and pip packages"
    "$VENV_DIR/bin/pip" install --quiet regipy pefile
fi
PYTHON=python3
python3 -c 'import regipy, pefile' 2>/dev/null || PYTHON="$VENV_DIR/bin/python"

# ------------------------------------------------------------------------------
# The installed runtime records where it came from: the checksum of the release
# archive it was extracted from, or "local-build <patch set>" for a runtime built
# here. A release runtime is replaced by the one this installer comes with; a
# local build is kept until the patch set changes.
RUNTIME_STAMP="$RUNTIME_DIR/.revit-linux-runtime"
runtime_is_current() {
    local stamp
    [ -x "$RUNTIME_DIR/bin/wine" ] || return 1
    stamp="$(cat "$RUNTIME_STAMP" 2>/dev/null || true)"
    if [ -n "$WINE_RELEASE_SHA256" ] && [ "$stamp" = "$WINE_RELEASE_SHA256" ]; then
        return 0
    fi
    [ "$stamp" = "local-build $(patchset_id)" ] && return 0
    # runtimes built before the stamp existed record only their patch set
    [ -z "$stamp" ] && [ "$(cat "$RUNTIME_DIR/.revit-linux-patchset" 2>/dev/null)" = "$(patchset_id)" ]
}

build_runtime() {
    local src="${WINE_SRC:-$REPO_DIR/wine-src}" build="$REPO_DIR/build-wine" jobs cc=()
    local src_stamp="$src/.revit-linux-patchset" id
    [ -z "${FLATPAK_ID:-}" ] || fail "the Flatpak can't build Wine; it uses the runtime of a release"
    id="$(patchset_id)"
    jobs="$(nproc)"
    echo "Building the patched Wine runtime ($jobs jobs)"
    # A source tree of another Wine version (an older revit-linux) can't take
    # this patch set: the installer's own clone is replaced, --wine-src is not.
    if [ -d "$src" ] && [ "$(cat "$src/VERSION" 2>/dev/null)" != "Wine version ${WINE_VERSION#wine-}" ]; then
        [ -z "$WINE_SRC" ] || fail "$src is not a $WINE_VERSION source tree"
        echo "  replacing $src ($(cat "$src/VERSION" 2>/dev/null || echo unknown version))"
        rm -rf "$src" "$build"
    fi
    if [ ! -d "$src" ]; then
        git clone --depth 1 --branch "$WINE_VERSION" https://gitlab.winehq.org/wine/wine.git "$src"
    fi
    if [ -f "$src_stamp" ] && [ "$(cat "$src_stamp")" = "$id" ]; then
        echo "  source already carries this patch set"
    else
        (
            cd "$src"
            for p in "$REPO_DIR"/patches/*.patch; do
                if patch -p1 -R -N --dry-run -s < "$p" >/dev/null 2>&1; then
                    echo "  already applied: $(basename "$p")"
                elif patch -p1 -N --dry-run -s < "$p" >/dev/null 2>&1; then
                    patch -p1 -N -s < "$p"
                    echo "  applied: $(basename "$p")"
                else
                    fail "$(basename "$p") does not apply to $src; use a clean Wine tree or remove $src"
                fi
            done
            echo "$id" > "$src_stamp"
        )
    fi
    # The MinGW C++ compilers build icu.dll, which .NET uses for globalization.
    if command -v ccache >/dev/null; then
        cc=(CC="ccache gcc" CXX="ccache g++"
            i386_CC="ccache i686-w64-mingw32-gcc" i386_CXX="ccache i686-w64-mingw32-g++"
            x86_64_CC="ccache x86_64-w64-mingw32-gcc" x86_64_CXX="ccache x86_64-w64-mingw32-g++")
    else
        cc=(CXX="g++" i386_CXX="i686-w64-mingw32-g++" x86_64_CXX="x86_64-w64-mingw32-g++")
    fi
    mkdir -p "$build"
    (
        cd "$build"
        "$src/configure" --prefix="$RUNTIME_DIR" --enable-archs=i386,x86_64 \
            --disable-tests --without-capi --without-gstreamer "${cc[@]}" > configure.log
        grep -q '^#define SONAME_LIBXDAMAGE ' include/config.h ||
            fail "libXdamage development files are missing (viewport repaint support)"
        grep -q 'dlls/icu/x86_64-windows/icu.dll' Makefile ||
            fail "icu.dll would not be built: install the MinGW C++ compiler (g++-mingw-w64 or mingw64-gcc-c++)"
        make -j"$jobs" > make.log
        # Installed next to the runtime and swapped in: a failed install leaves the
        # installed runtime as it was.
        rm -rf "$build/stage"
        make install DESTDIR="$build/stage" > install.log
    )
    echo "$id" > "$build/stage$RUNTIME_DIR/.revit-linux-patchset"
    swap_runtime "$build/stage$RUNTIME_DIR"
    rm -rf "$build/stage"
    echo "local-build $id" > "$RUNTIME_STAMP"
}

# swap_runtime NEW: make NEW the installed runtime with two renames.
swap_runtime() {
    local old="$RUNTIME_DIR.old.$$"
    # checked again: a build takes long enough for someone to start Revit meanwhile
    revit_running "$PREFIX" &&
        fail "Revit was started in $PREFIX during the update; close it, then run the update again"
    # Revit's helpers (licensing, sign-in) may still run on the old runtime; end them
    # before it goes, so that the new runtime doesn't meet an older wineserver.
    if [ -x "$RUNTIME_DIR/bin/wineserver" ] && [ -d "$PREFIX/drive_c" ]; then
        WINEPREFIX="$PREFIX" "$RUNTIME_DIR/bin/wineserver" -k 2>/dev/null || true
        WINEPREFIX="$PREFIX" timeout 30 "$RUNTIME_DIR/bin/wineserver" -w 2>/dev/null || true
    fi
    mkdir -p "$(dirname "$RUNTIME_DIR")"
    [ ! -e "$RUNTIME_DIR" ] || mv "$RUNTIME_DIR" "$old"
    mv "$1" "$RUNTIME_DIR" || { [ ! -e "$old" ] || mv "$old" "$RUNTIME_DIR"; fail "could not install the Wine runtime"; }
    rm -rf "$old"
}

# the release runtime is built on Ubuntu 24.04
RUNTIME_GLIBC=2.38
download_runtime() {
    local tarball="$CACHE_DIR/${WINE_RELEASE_URL##*/}" new="$RUNTIME_DIR.new.$$" glibc
    glibc="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{ print $2 }')"
    if [ -n "$glibc" ] && [ "$(printf '%s\n' "$RUNTIME_GLIBC" "$glibc" | sort -V | head -n 1)" != "$RUNTIME_GLIBC" ]; then
        fail "the Wine runtime needs glibc $RUNTIME_GLIBC, this system has $glibc; use the Flatpak, or build Wine with --build-wine"
    fi
    mkdir -p "$CACHE_DIR"
    if [ -f "$tarball" ] && ! echo "$WINE_RELEASE_SHA256  $tarball" | sha256sum -c --status; then
        rm -f "$tarball"
    fi
    if [ ! -f "$tarball" ]; then
        echo "Downloading the patched Wine runtime"
        curl -fL --retry 3 --retry-delay 5 --retry-all-errors --progress-bar \
            -o "$tarball.part" "$WINE_RELEASE_URL" || { rm -f "$tarball.part"; return 1; }
        if ! echo "$WINE_RELEASE_SHA256  $tarball.part" | sha256sum -c --status; then
            rm -f "$tarball.part"
            fail "the downloaded Wine runtime does not match its checksum"
        fi
        mv -f "$tarball.part" "$tarball"
    else
        echo "Using the downloaded Wine runtime in $tarball"
    fi
    # Extracted next to the runtime and swapped in: a failed extraction leaves the
    # installed runtime as it was.
    rm -rf "$new" && mkdir -p "$new"
    tar -xf "$tarball" -C "$new" || { rm -rf "$new"; fail "could not extract $tarball"; }
    echo "$WINE_RELEASE_SHA256" > "$new/.revit-linux-runtime"
    swap_runtime "$new"
}

step "[Step 2/4] Wine runtime"
if [ -n "$WINE_BIN" ]; then
    [ -x "$WINE_BIN" ] || fail "$WINE_BIN is not executable"
else
    WINE_BIN="$RUNTIME_DIR/bin/wine"
    if [ "$BUILD_WINE" -eq 1 ]; then
        build_runtime
    elif runtime_is_current; then
        echo "Using the installed runtime"
    elif [ -n "$WINE_RELEASE_URL" ]; then
        download_runtime || fail "could not download $WINE_RELEASE_URL"
    else
        build_runtime
    fi
fi
"$WINE_BIN" --version >/dev/null 2>&1 || fail "$WINE_BIN does not run"
echo "Wine: $("$WINE_BIN" --version) ($WINE_BIN)"

# ------------------------------------------------------------------------------
step "[Step 3/4] Preparing the Wine prefix"
"$REPO_DIR/tools/deploy-revit.sh" --prefix "$PREFIX" --wine "$WINE_BIN"

if [ -n "$MEDIA" ]; then
    step "[Step 4/4] Installing Revit from $MEDIA"
    args=(--media "$MEDIA" --prefix "$PREFIX" --wine "$WINE_BIN" --content "$CONTENT")
    [ "$NO_MATERIALS" -eq 1 ] && args+=(--no-materials)
    "$PYTHON" "$REPO_DIR/tools/install-revit-media.py" "${args[@]}"
    step "Applying post-install configuration"
    "$REPO_DIR/tools/deploy-revit.sh" --prefix "$PREFIX" --wine "$WINE_BIN"
fi

echo -e "\n${BOLD}${GREEN}Done.${NC}"
echo "  Prefix : $PREFIX"
echo "  Wine   : $WINE_BIN"
if [ -f "$PREFIX/drive_c/Program Files/Autodesk/Revit 2027/Revit.exe" ]; then
    if [ -n "${FLATPAK_ID:-}" ]; then
        echo "  Launch : 'Revit 2027' in your application menu, or Open Revit in Revit on Linux"
    else
        echo "  Launch : revit-2027 (or 'Autodesk Revit 2027' in your application menu)"
    fi
    echo "  On first start, sign in with your Autodesk account."
else
    echo "  Revit is not installed yet: re-run with --media <extracted Revit download>."
fi
