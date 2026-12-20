#!/usr/bin/env bash
# Tests for the launcher's lock and running checks, and for the config file, with a
# stand-in Wine and Revit (no Wine needed). Run from anywhere: tests/launcher-test.sh
set -uo pipefail
REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
work="$(mktemp -d)"
fails=0
cleanup() {
    pkill -f "$work/bin/Revit.exe" 2>/dev/null
    pkill -f "$work/other/bin/revit[.]exe" 2>/dev/null
    pkill -f "$work/launcher-a" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

# --- a prefix with a stand-in Wine, Revit, xprop and zenity ---------------------
mkdir -p "$work/bin" "$work/stub" "$work/pfx/drive_c/Program Files/Autodesk/Revit 2027"
touch "$work/pfx/drive_c/Program Files/Autodesk/Revit 2027/Revit.exe"
mkdir -p "$work/share/wine"; touch "$work/share/wine/wine.inf"   # the runtime's stamp source
cp "$(command -v sleep)" "$work/bin/Revit.exe"   # a process named Revit.exe
cat > "$work/bin/wine" <<EOF
#!/bin/bash
echo "wine \$*" >> "$work/log"
case "\$1" in
    Revit.exe) exec "$work/bin/Revit.exe" 600 ;;
    winepath.exe) echo "Z:\$3" ;;
esac
EOF
printf '#!/bin/bash\necho "wineserver $*" >> "%s/log"\n' "$work" > "$work/bin/wineserver"
# xprop: XPROP_MODE=fail (no display), none (windows, none of them Revit's), revit (a Revit window)
cat > "$work/stub/xprop" <<'EOF'
#!/bin/bash
[ "${XPROP_MODE:-fail}" = fail ] && exit 1
if [ "$1" = -root ]; then echo "_NET_CLIENT_LIST(WINDOW): window id # 0x1"; exit 0; fi
if [ "$XPROP_MODE" = revit ]; then echo 'WM_CLASS(STRING) = "revit.exe", "Revit.exe"'
else echo 'WM_CLASS(STRING) = "firefox", "Firefox"'; fi
echo "_NET_WM_PID(CARDINAL) = 1"
EOF
# zenity: answers ZENITY_ANSWER, after running ZENITY_HOOK (things that change meanwhile)
printf '#!/bin/bash\n[ -z "${ZENITY_HOOK:-}" ] || bash -c "$ZENITY_HOOK"\n[ "${ZENITY_ANSWER:-no}" = yes ]\n' > "$work/stub/zenity"
chmod +x "$work/bin/"* "$work/stub/"*

export REVIT_PREFIX="$work/pfx" REVIT_WINE="$work/bin/wine" REVIT_WEBVIEW=edge
export XDG_CONFIG_HOME="$work/cfg" XDG_CACHE_HOME="$work/cache"
export PATH="$work/stub:$PATH"
unset WAYLAND_DISPLAY
launcher="$REPO/tools/revit"
revit_pids() { pgrep -f "$work/bin/Revit.exe"; }
# a Revit without a launcher (its launcher was closed or killed)
orphan() { WINEPREFIX="$work/pfx" setsid "$work/bin/Revit.exe" 600 < /dev/null > /dev/null 2>&1 & }
# a PATH without zenity and kdialog, but with the stub xprop: no one can be asked
mkdir -p "$work/nodialog"
ln -s "$work/stub/xprop" "$work/nodialog/xprop"
IFS=: read -r -a dirs <<< "${PATH#"$work/stub:"}"
for d in "${dirs[@]}"; do
    for f in "$d"/*; do
        n="${f##*/}"
        case "$n" in zenity|kdialog) continue ;; esac
        [ -e "$work/nodialog/$n" ] || ln -s "$f" "$work/nodialog/$n" 2>/dev/null
    done
done
run() { timeout 60 "$launcher" "$@" < /dev/null > "$work/out" 2>&1; }

start_a() {
    cp "$launcher" "$work/launcher-a"
    DISPLAY= setsid "$work/launcher-a" < /dev/null > "$work/a.out" 2>&1 &
    for _ in $(seq 50); do [ -n "$(revit_pids)" ] && return; sleep 0.1; done
}

echo "== launcher =="
start_a
first="$(revit_pids)"
check "Revit starts" [ -n "$first" ]

run; rc=$?
check "a second launch says Revit runs" grep -q "already running" "$work/out"
check "  and exits 0" [ "$rc" = 0 ]
check "  and leaves Revit alone" [ "$(revit_pids)" = "$first" ]

touch "$work/doc.rvt"
DISPLAY= run "$work/doc.rvt"
check "a document goes to the running Revit" grep -q "start.exe /ProgIDOpen Revit.Project Z:$work/doc.rvt" "$work/log"

DISPLAY=:99 XPROP_MODE=fail REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes run
check "an unreadable window list counts as live" [ "$(revit_pids)" = "$first" ]

DISPLAY=:99 XPROP_MODE=revit REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes run
check "a revit.exe window from another PID namespace counts as live" [ "$(revit_pids)" = "$first" ]

DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 ZENITY_ANSWER=no run
check "a windowless Revit is kept when the user says no" [ "$(revit_pids)" = "$first" ]

DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 PATH="$work/nodialog" run
check "a windowless Revit is kept when no one can be asked" [ "$(revit_pids)" = "$first" ]
check "  and the user is told how to stop it" grep -q "revit-2027 --stop" "$work/out"

DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=3600 ZENITY_ANSWER=yes run
check "a windowless Revit younger than REVIT_STALE_AFTER is not stuck" [ "$(revit_pids)" = "$first" ]

DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes \
    setsid "$launcher" < /dev/null > "$work/out" 2>&1 &
for _ in $(seq 150); do
    second="$(revit_pids)"
    [ -n "$second" ] && [ "$second" != "$first" ] && break
    sleep 0.1
done
check "a windowless Revit is ended after a yes" bash -c "! kill -0 $first 2>/dev/null"
check "  and a new one starts" [ -n "$second" ] && check "  (a different one)" [ "$second" != "$first" ]
check "no wineserver -k on the way" bash -c "! grep -q 'wineserver -k' '$work/log'"

pkill -f "$work/bin/Revit.exe"; pkill -f "$work/launcher-a"; sleep 1

# a yes that comes after the Revit it was about has gone: the new one is kept
orphan; sleep 0.5
old="$(revit_pids)"
DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes \
    ZENITY_HOOK="kill $old; sleep 0.3; WINEPREFIX='$work/pfx' setsid '$work/bin/Revit.exe' 600 </dev/null >/dev/null 2>&1 & sleep 0.3" run
newer="$(revit_pids)"
check "a late yes doesn't end the Revit started meanwhile" [ -n "$newer" ]
check "  (it is not the one asked about)" [ "$newer" != "$old" ]
check "  and the user is told" grep -q "nothing was ended" "$work/out"
pkill -f "$work/bin/Revit.exe"; sleep 0.5

# no launcher holds the lock: the lock-free branch
orphan; sleep 0.5
lone="$(revit_pids)"
DISPLAY=:99 XPROP_MODE=revit REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes run; rc=$?
check "a Revit without a launcher, with a window, is kept" [ "$(revit_pids)" = "$lone" ]
check "  and the launch exits 0" [ "$rc" = 0 ]
DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 ZENITY_ANSWER=no run
check "  without a window, kept on no" [ "$(revit_pids)" = "$lone" ]
DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 PATH="$work/nodialog" run
check "  without a window, kept when no one can be asked" [ "$(revit_pids)" = "$lone" ]
pkill -f "$work/bin/Revit.exe"; sleep 1

# a Revit started some other way: as revit.exe, no WINEPREFIX, the prefix at ~/.wine
mkdir -p "$work/other/home" "$work/other/bin"
ln -s "$work/pfx" "$work/other/home/.wine"
cp "$(command -v sleep)" "$work/other/bin/revit.exe"
(env -u WINEPREFIX HOME="$work/other/home" setsid "$work/other/bin/revit.exe" 600 \
    < /dev/null > /dev/null 2>&1 &)
sleep 0.5
plain="$(pgrep -f "$work/other/bin/revit[.]exe")"
: > "$work/log"
DISPLAY=:99 XPROP_MODE=revit run; rc=$?
check "a Revit run as revit.exe from ~/.wine counts as running" bash -c "! grep -q 'wine Revit.exe' '$work/log'"
check "  and is kept" kill -0 "$plain"
for f in install.sh tools/deploy-revit.sh; do
    { sed -n '/^process_prefix() {/,/^}/p' "$REPO/$f"
      sed -n '/^revit_running() {/,/^}/p' "$REPO/$f"; } > "$work/running.sh"
    check "  $f sees it" bash -c '. "$0"; revit_running "$1"' "$work/running.sh" "$work/pfx"
done
for f in tools/revit-on-linux.py tools/install-revit-media.py; do
    check "  $f sees it" python3 -I -c '
import ast, os, sys
src = open(sys.argv[1]).read()
fn = next(n for n in ast.parse(src).body if isinstance(n, ast.FunctionDef) and n.name == "revit_running")
ns = {"os": os}; exec(compile(ast.Module([fn], []), sys.argv[1], "exec"), ns)
sys.exit(0 if ns["revit_running"](sys.argv[2]) else 1)' "$REPO/$f" "$work/pfx"
done
kill "$plain"; sleep 0.5
for f in install.sh tools/deploy-revit.sh; do
    { sed -n '/^process_prefix() {/,/^}/p' "$REPO/$f"
      sed -n '/^revit_running() {/,/^}/p' "$REPO/$f"; } > "$work/running.sh"
    check "  $f: not running once it ends" bash -c '. "$0"; ! revit_running "$1"' "$work/running.sh" "$work/pfx"
done

bash -c 'exec -a install.sh sleep 30' & maint=$!
echo "$maint" > "$work/pfx/.revit-maintenance"
printf 0 > "$work/pfx/.update-timestamp"
run; rc=$?
check "no start while install.sh changes the prefix" [ "$rc" = 1 ]
check "  (no Revit)" [ -z "$(revit_pids)" ]
check "  and the prefix isn't touched" [ "$(cat "$work/pfx/.update-timestamp")" = 0 ]
kill "$maint"; rm -f "$work/pfx/.revit-maintenance"

REVIT_WINE="$work/none/bin/wine" run --stop; rc=$?
check "--stop without a runtime has nothing to stop" [ "$rc" = 0 ]

echo "== config =="
odd='/tmp/a "b" $HOME `id` \y  '
mkdir -p "$work/cfg/revit-linux"
conf="$work/cfg/revit-linux/config"
helpers="$work/helpers.sh"
{ sed -n '/^config_set() {/,/^}/p' "$REPO/tools/deploy-revit.sh"
  sed -n '/^read_config() {/,/^}/p' "$REPO/tools/revit"; } > "$helpers"
CONFIG_DIR="$work/cfg/revit-linux" CONFIG_FILE="$conf" bash -c '. "$0"; config_set REVIT_PREFIX "$1"' "$helpers" "$odd"
printf '%s\n' 'WINENTSYNC="${WINENTSYNC:-0}"' 'PATH="/evil"' 'REVIT_WINE="$(touch '"$work"'/ran)"' >> "$conf"
got="$(bash -c '. "$0"; read_config "$1"; printf "%s" "$REVIT_PREFIX"' "$helpers" "$conf")"
check "the launcher reads back what deploy wrote" [ "$got" = "$odd" ]
check "  without running anything" [ ! -e "$work/ran" ]
got="$(bash -c '. "$0"; read_config "$1"; printf "%s" "$PATH"' "$helpers" "$conf")"
check "  and only REVIT_* and WINENTSYNC" [ "$got" != /evil ]
got="$(WINENTSYNC=1 bash -c '. "$0"; read_config "$1"; printf "%s" "$WINENTSYNC"' "$helpers" "$conf")"
check "  the environment wins for \${WINENTSYNC:-0}" [ "$got" = 1 ]
got="$(sed -n 's/^REVIT_PREFIX="\(.*\)"$/\1/p' "$conf" | tail -1 | sed 's/\\\(.\)/\1/g')"
check "install.sh reads it back too" [ "$got" = "$odd" ]

echo
if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
