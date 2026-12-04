#!/usr/bin/env bash
# Local checks for the installer and launcher. Run from anywhere:
#   tests/verify.sh
set -euo pipefail
REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
cd "$REPO"

echo "== shell syntax =="
bash -n install.sh tools/deploy-revit.sh tools/revit tools/revit-signin-handler

echo "== python syntax =="
python3 -m py_compile tools/extract-icon.py tools/install-revit-media.py \
    tools/patch-webview2-sdk.py tools/revit-webview-watchd.py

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
if [ "${1:-}" != "" ]; then
    src="$1"
    [ -d "$src/dlls" ] || { echo "not a Wine tree: $src" >&2; exit 1; }
    for p in patches/*.patch; do
        printf '%-58s ' "$(basename "$p")"
        patch -p1 -N --dry-run -s -d "$src" < "$p"
        echo OK
    done
else
    echo "skipped (pass a clean Wine 11.18 tree to check the stack)"
fi
