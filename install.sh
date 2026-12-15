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
#   --prefix <DIR>      Wine prefix (default: ~/.wine-revit)
#   --content <LIST>    content packs to install (default: ENUM = English metric;
#                       e.g. ENUI = English imperial; comma separated)
#   --no-materials      skip the Autodesk material library (2.9 GB)
#   --wine <PATH>       use an existing patched wine binary
#   --build-wine        build the patched Wine runtime from source
#   --wine-src <DIR>    Wine 12.0-rc1 source tree to patch and build (implies --build-wine)
#   -h, --help          show this help
# ==============================================================================
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
RUNTIME_DIR="$DATA_DIR/wine-revit"
VENV_DIR="$DATA_DIR/revit-linux/venv"
WINE_VERSION=wine-12.0-rc1

# Pre-built runtime published by this repository's CI (empty: build from source).
RUNTIME_URL=""
RUNTIME_SHA256=""

PREFIX="$HOME/.wine-revit"
MEDIA=""
CONTENT="ENUM"
NO_MATERIALS=0
WINE_BIN=""
BUILD_WINE=0
WINE_SRC=""

BOLD='\033[1m' RED='\033[0;31m' GREEN='\033[0;32m' BLUE='\033[0;34m' NC='\033[0m'
step() { echo -e "\n${BOLD}${BLUE}==> $*${NC}"; }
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
        -h|--help) sed -n '5,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) fail "unknown option: $1 (see --help)" ;;
    esac
done
PREFIX="$(readlink -m "$PREFIX")"
[ -z "$MEDIA" ] || [ -f "$MEDIA/x64/RCPCOM/RCPCOM.adix" ] ||
    fail "$MEDIA does not look like an extracted Revit download (x64/RCPCOM/RCPCOM.adix missing)"

# Identifies the patch set a runtime was built from.
patchset_id() {
    cat "$REPO_DIR"/patches/*.patch | sha256sum | cut -c1-16
}

# ------------------------------------------------------------------------------
step "Checking requirements"
for tool in curl python3 cabextract tar; do
    command -v "$tool" >/dev/null || fail "'$tool' is required; install it with your package manager"
done
if ! { command -v vulkaninfo >/dev/null && vulkaninfo --summary >/dev/null 2>&1; } &&
   ! ldconfig -p 2>/dev/null | grep -q libvulkan.so.1; then
    fail "no Vulkan driver found; Revit's viewport needs Vulkan (DXVK)"
fi
if [ ! -x "$VENV_DIR/bin/python" ] || ! "$VENV_DIR/bin/python" -c 'import regipy, pefile' 2>/dev/null; then
    echo "Creating Python environment for the installer tools"
    python3 -m venv "$VENV_DIR"
    "$VENV_DIR/bin/pip" install --quiet regipy pefile
fi

# ------------------------------------------------------------------------------
build_runtime() {
    local src="${WINE_SRC:-$REPO_DIR/wine-src}" build="$REPO_DIR/build-wine" jobs cc=()
    local src_stamp="$src/.revit-linux-patchset" id
    id="$(patchset_id)"
    jobs="$(nproc)"
    step "Building the patched Wine runtime ($jobs jobs)"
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
        rm -rf "$RUNTIME_DIR"
        make install > install.log
    )
}

download_runtime() {
    local tarball="${XDG_CACHE_HOME:-$HOME/.cache}/revit-linux/wine-revit.tar.xz"
    step "Downloading the patched Wine runtime"
    mkdir -p "$(dirname "$tarball")"
    curl -fL --progress-bar -o "$tarball.part" "$RUNTIME_URL" || return 1
    echo "$RUNTIME_SHA256  $tarball.part" | sha256sum -c --status || { rm -f "$tarball.part"; fail "runtime checksum mismatch"; }
    mv -f "$tarball.part" "$tarball"
    rm -rf "$RUNTIME_DIR" && mkdir -p "$RUNTIME_DIR"
    tar -xf "$tarball" -C "$RUNTIME_DIR"
}

if [ -n "$WINE_BIN" ]; then
    [ -x "$WINE_BIN" ] || fail "$WINE_BIN is not executable"
else
    WINE_BIN="$RUNTIME_DIR/bin/wine"
    stamp="$RUNTIME_DIR/.revit-linux-patchset"
    if [ "$BUILD_WINE" -eq 1 ] || [ "$(cat "$stamp" 2>/dev/null)" != "$(patchset_id)" ]; then
        if [ "$BUILD_WINE" -eq 0 ] && [ -n "$RUNTIME_URL" ] && download_runtime; then :; else build_runtime; fi
        patchset_id > "$stamp"
    else
        step "Using the installed Wine runtime ($("$WINE_BIN" --version))"
    fi
fi

# ------------------------------------------------------------------------------
step "Preparing the Wine prefix"
"$REPO_DIR/tools/deploy-revit.sh" --prefix "$PREFIX" --wine "$WINE_BIN"

if [ -n "$MEDIA" ]; then
    step "Installing Revit from $MEDIA"
    args=(--media "$MEDIA" --prefix "$PREFIX" --wine "$WINE_BIN" --content "$CONTENT")
    [ "$NO_MATERIALS" -eq 1 ] && args+=(--no-materials)
    "$VENV_DIR/bin/python" "$REPO_DIR/tools/install-revit-media.py" "${args[@]}"
    step "Applying post-install configuration"
    "$REPO_DIR/tools/deploy-revit.sh" --prefix "$PREFIX" --wine "$WINE_BIN"
fi

echo -e "\n${BOLD}${GREEN}Done.${NC}"
echo "  Prefix : $PREFIX"
echo "  Wine   : $WINE_BIN ($("$WINE_BIN" --version))"
if [ -f "$PREFIX/drive_c/Program Files/Autodesk/Revit 2027/Revit.exe" ]; then
    echo "  Launch : revit-2027 (or 'Autodesk Revit 2027' in your application menu)"
    echo "  On first start, sign in with your Autodesk account."
else
    echo "  Revit is not installed yet: re-run with --media <extracted Revit download>."
fi
