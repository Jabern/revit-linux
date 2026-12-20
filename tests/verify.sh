#!/usr/bin/env bash
# Local checks for the installer and launcher. Run from anywhere:
#   tests/verify.sh
set -euo pipefail
REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
cd "$REPO"

echo "== shell syntax =="
bash -n install.sh tools/deploy-revit.sh tools/revit tools/revit-signin-handler tools/revit-open-url \
    tests/setup-test.sh tests/launcher-test.sh flatpak/*.sh

echo "== python syntax =="
python3 -m py_compile tools/*.py

echo "== launcher, config, package extraction and Uninstall =="
tests/launcher-test.sh
python3 -I tests/python-test.py

echo "== Flatpak metadata =="
if command -v desktop-file-validate >/dev/null && command -v appstreamcli >/dev/null; then
    desktop-file-validate flatpak/*.desktop
    appstreamcli validate --no-net --pedantic flatpak/*.metainfo.xml
else
    echo "skipped (desktop-file-validate and appstreamcli are not installed)"
fi

echo "== atomic desktop entry writer =="
helper="$(mktemp)"
work="$(mktemp -d)"
trap 'rm -f "$helper"; rm -rf "$work"' EXIT
sed -n '/^revit_write_desktop_entry() {/,/^}/p' tools/deploy-revit.sh > "$helper"
# shellcheck source=/dev/null
. "$helper"
file="$work/revit.desktop"
text=$'[Desktop Entry]\nName=Revit\nExec=/usr/bin/true %F\nType=Application'
revit_write_desktop_entry "$file" "$text"
[ "$(<"$file")" = "$text" ]
[ "$(stat -c %a "$file")" = 644 ]
before="$(stat -c %Y "$file")"
sleep 1
set +e
revit_write_desktop_entry "$file" "$text"
rc=$?
set -e
[ "$rc" -eq 1 ]
[ "$(stat -c %Y "$file")" = "$before" ]
revit_write_desktop_entry "$file" "${text/Name=Revit/Name=Revit 2027}"
[ "$(<"$file")" = "${text/Name=Revit/Name=Revit 2027}" ]
[ -z "$(find "$work" -maxdepth 1 -name '.*.tmp' -print -quit)" ]
echo "ok: first write changes, identical write is a no-op, temp files cleaned"

echo "== patch stack =="
# Later patches build on earlier ones, so the series is applied for real, in
# order, to a copy of the tree (a reflink copy where the filesystem has them).
if [ "${1:-}" != "" ]; then
    src="$1"
    [ -d "$src/dlls" ] || { echo "not a Wine tree: $src" >&2; exit 1; }
    tree="$work/wine"
    cp -a --reflink=auto "$src" "$tree"
    rm -rf "$tree/.git"
    for p in patches/*.patch; do
        printf '%-58s ' "$(basename "$p")"
        patch -p1 -N -s -d "$tree" < "$p"
        echo OK
    done
else
    echo "skipped (pass a clean Wine 12.0-rc1 tree to check the stack)"
fi
