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

# Revits started some other way: as revit.exe, without WINEPREFIX. Wine's rule
# puts such a process in $HOME/.wine; only a Wine process (one that maps
# ntdll.so) is taken for one, so the stand-ins preload a library named ntdll.so.
zlib="$(ldconfig -p 2>/dev/null | awk '/libz[.]so[.]1 .*x86-64/ {print $NF; exit}')"
mkdir -p "$work/other/lib" "$work/other/bin" "$work/other/here/home" "$work/other/elsewhere/home" \
    "$work/other/elsewhere/pfx"
cp "$zlib" "$work/other/lib/ntdll.so"
cp "$(command -v sleep)" "$work/other/bin/revit.exe"
ln -s "$work/pfx" "$work/other/here/home/.wine"
ln -s "$work/other/elsewhere/pfx" "$work/other/elsewhere/home/.wine"
# plain_revit HOME [wine]: start a stand-in; with "wine" it maps ntdll.so
plain_revit() {
    local pre=""; [ "${2:-}" = wine ] && pre="$work/other/lib/ntdll.so"
    env -u WINEPREFIX HOME="$1" LD_PRELOAD="$pre" setsid "$work/other/bin/revit.exe" 600 \
        < /dev/null > /dev/null 2>&1 &
    sleep 0.5
}
plain_pids() { pgrep -f "$work/other/bin/revit[.]exe"; }
installers_see() {   # status 0 when every installer copy counts a Revit in PREFIX
    local f
    for f in install.sh tools/deploy-revit.sh; do
        { sed -n '/^process_prefix() {/,/^}/p' "$REPO/$f"
          sed -n '/^revit_running() {/,/^}/p' "$REPO/$f"; } > "$work/running.sh"
        bash -c 'set -euo pipefail; . "$0"; revit_running "$1"' "$work/running.sh" "$1" || return 1
    done
    for f in tools/revit-on-linux.py tools/install-revit-media.py; do
        python3 -I -c '
import ast, os, sys
src = open(sys.argv[1]).read()
fn = next(n for n in ast.parse(src).body if isinstance(n, ast.FunctionDef) and n.name == "revit_running")
ns = {"os": os}; exec(compile(ast.Module([fn], []), sys.argv[1], "exec"), ns)
sys.exit(0 if ns["revit_running"](sys.argv[2]) else 1)' "$REPO/$f" "$1" || return 1
    done
}
installers_miss() {  # status 0 when no installer copy counts a Revit in PREFIX
    local f
    for f in install.sh tools/deploy-revit.sh; do
        { sed -n '/^process_prefix() {/,/^}/p' "$REPO/$f"
          sed -n '/^revit_running() {/,/^}/p' "$REPO/$f"; } > "$work/running.sh"
        ! bash -c 'set -euo pipefail; . "$0"; revit_running "$1"' "$work/running.sh" "$1" || return 1
    done
    for f in tools/revit-on-linux.py tools/install-revit-media.py; do
        ! python3 -I -c '
import ast, os, sys
src = open(sys.argv[1]).read()
fn = next(n for n in ast.parse(src).body if isinstance(n, ast.FunctionDef) and n.name == "revit_running")
ns = {"os": os}; exec(compile(ast.Module([fn], []), sys.argv[1], "exec"), ns)
sys.exit(0 if ns["revit_running"](sys.argv[2]) else 1)' "$REPO/$f" "$1" || return 1
    done
}

if [ -z "$zlib" ]; then
    bad "no libz.so.1 to stand in for ntdll.so"
else
    plain_revit "$work/other/here/home" wine
    plain="$(plain_pids)"
    : > "$work/log"
    DISPLAY=:99 XPROP_MODE=revit run; rc=$?
    check "a Wine revit.exe from ~/.wine counts as running" bash -c "! grep -q 'wine Revit.exe' '$work/log'"
    check "  and the launch exits 0" [ "$rc" = 0 ]
    check "  every installer copy sees it" installers_see "$work/pfx"
    check "  none counts it for another prefix" installers_miss "$work/other/elsewhere/pfx"
    kill "$plain"; sleep 0.5
    check "  none counts it once it ends" installers_miss "$work/pfx"

    plain_revit "$work/other/here/home"
    check "a revit.exe that isn't Wine is not taken for ~/.wine's" installers_miss "$work/pfx"
    pkill -f "$work/other/bin/revit[.]exe"; sleep 0.5

    # a stale Revit here, then a Wine revit.exe of another prefix with a higher pid
    orphan; sleep 0.5
    old="$(revit_pids)"
    plain_revit "$work/other/elsewhere/home" wine
    other="$(plain_pids)"
    : > "$work/log"
    DISPLAY=:99 XPROP_MODE=none REVIT_STALE_AFTER=0 ZENITY_ANSWER=yes \
        setsid "$launcher" < /dev/null > "$work/out" 2>&1 & la=$!
    for _ in $(seq 150); do grep -q 'wine Revit.exe' "$work/log" && break; sleep 0.1; done
    check "a stale Revit is ended while another prefix runs one" bash -c "! kill -0 $old 2>/dev/null"
    check "  the other prefix's is kept" kill -0 "$other"
    check "  and Revit starts again" grep -q 'wine Revit.exe' "$work/log"
    kill "$la" 2>/dev/null
    pkill -f "$work/other/bin/revit[.]exe"; pkill -f "$work/bin/Revit.exe"; pkill -f "$work/launcher-a"; sleep 1
fi
for f in install.sh tools/deploy-revit.sh tools/revit; do
    sed -n '/^process_prefix() {/,/^}/p' "$REPO/$f" > "$work/pp.sh"
    sleep 30 & me=$!
    got="$(env -i LD_PRELOAD="$work/other/lib/ntdll.so" bash -c 'exec -a revit.exe sleep 30' & p=$!; sleep 0.3
           bash -c '. "$0"; process_prefix "$1"' "$work/pp.sh" "$p"; kill "$p")"
    kill "$me"
    check "$f: without HOME, the passwd home's .wine" [ "$got" = "$(getent passwd "$(id -u)" | cut -d: -f6)/.wine" ]
done

# install.sh and deploy-revit.sh hold .revit-maintenance.lock exclusive
bash -c 'exec 7>>"$0"; flock -x 7; exec sleep 30' "$work/pfx/.revit-maintenance.lock" & maint=$!
sleep 0.3
printf 0 > "$work/pfx/.update-timestamp"
run; rc=$?
check "no start while an install changes the prefix" [ "$rc" = 1 ]
check "  (no Revit)" [ -z "$(revit_pids)" ]
check "  and the prefix isn't touched" [ "$(cat "$work/pfx/.update-timestamp")" = 0 ]
check "  but --stop still runs" bash -c '"$0" --stop < /dev/null > /dev/null 2>&1' "$launcher"
kill "$maint"; wait "$maint" 2>/dev/null

# the installers themselves, run only where they refuse (before changing anything)
held() {
    bash -c 'exec 7>>"$0"; flock -x 7; exec sleep 30' "$work/pfx/.revit-maintenance.lock" & maint=$!
    sleep 0.3
}
inst() { timeout 60 "$REPO/install.sh" --prefix "$work/pfx" --wine "$work/bin/wine" < /dev/null > "$work/iout" 2>&1; }
dep() { timeout 60 "$REPO/tools/deploy-revit.sh" --prefix "$work/pfx" --wine "$work/bin/wine" < /dev/null > "$work/iout" 2>&1; }
held
inst; check "install.sh: no install while another one runs" grep -q "another install or repair" "$work/iout"
dep; check "deploy-revit.sh: no repair while an install runs" grep -q "another install or repair" "$work/iout"
REVIT_MAINTENANCE=$maint dep
check "  also with a REVIT_MAINTENANCE that isn't its parent's" grep -q "another install or repair" "$work/iout"
kill "$maint"; wait "$maint" 2>/dev/null
start_a
inst; check "install.sh: no install while a launcher runs Revit" grep -q "Revit is running in" "$work/iout"
dep; check "deploy-revit.sh: no repair while a launcher runs Revit" grep -q "Revit is running in" "$work/iout"
pkill -f "$work/launcher-a"; pkill -f "$work/bin/Revit.exe"; sleep 1.5

for f in install.sh tools/deploy-revit.sh tools/revit; do
    sed -n '/^hold_lock() {/,/^}/p' "$REPO/$f" > "$work/hold.sh"
    lock="$work/pfx/.revit-maintenance.lock"
    # what a script leaves running (a wineserver, say) doesn't keep the lock
    check "$f: hold_lock takes a free lock" bash -c \
        '. "$0"; hold_lock -x "$1" || exit 1; setsid sleep 30 < /dev/null > /dev/null 2>&1 & echo $! > "$2"' \
        "$work/hold.sh" "$lock" "$work/left"
    freed=no
    for _ in $(seq 30); do flock -n -x "$lock" true && { freed=yes; break; }; sleep 0.1; done
    check "  and a process its script leaves behind doesn't keep it" [ "$freed" = yes ]
    kill "$(cat "$work/left")" 2>/dev/null
    # one script right after another: the helper of the first lets go in time
    bash -c '. "$0"; hold_lock -x "$1" && sleep 0.3' "$work/hold.sh" "$lock"
    check "  the next script gets it right after" bash -c '. "$0"; hold_lock -s "$1"' "$work/hold.sh" "$lock"
    sleep 1.2
done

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
