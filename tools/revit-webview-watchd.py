#!/usr/bin/env python3
"""revit-webview-watchd — keep WebView2 surfaces attached under Wine, always.

Spawns tools/webview-watch.exe inside the Revit Wine prefix and consumes its
event log. For every visible webview surface ("Intermediate D3D Window") it
ensures the surface's X11 window is a mapped child of its host window (the
nearest top-level win32 ancestor) at the correct offset. This is the same
attach that tools/revit-webview-fix.py performs manually — but continuous:
new surfaces (Revit Home, Project Browser, Account Details and any other
webview dialog) are attached within ~0.5 second of appearing.

Wine 12 no longer needs it: the launcher starts it only with
REVIT_WEBVIEW_WATCH=1, and it stops with the prefix (`--stop`). Manual use:

    tools/revit-webview-watchd.py &          # start
    pkill -f revit-webview-watchd            # stop

Logs: ~/.cache/revit-webview-watchd.log
"""
import fcntl
import os
import re
import signal
import subprocess
import sys
import time

TOOLS = os.path.dirname(os.path.abspath(__file__))
# The launcher passes its configured prefix and runtime; these are its defaults.
PREFIX = os.environ.get("REVIT_PREFIX", os.path.expanduser("~/.wine-revit"))
WINE_BUILD = os.environ.get("WINE_BUILD", os.path.expanduser("~/.local/share/wine-revit"))
WINE = os.environ.get("WINE") or (os.path.join(WINE_BUILD, "bin", "wine")
                                  if os.path.exists(os.path.join(WINE_BUILD, "bin", "wine"))
                                  else os.path.join(WINE_BUILD, "wine"))
EVENTS = os.path.join(TOOLS, "webview-events.log")
EVENTS_WIN = "Z:" + EVENTS.replace("/", "\\")
LOG = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")),
                   "revit-webview-watchd.log")
WATCHER = os.path.join(TOOLS, "webview-watch.exe")

_running = True


def log(msg):
    try:
        with open(LOG, "a") as f:
            f.write(f"{time.strftime('%H:%M:%S')} {msg}\n")
    except OSError:
        pass


def x11_tree(whole):
    r = subprocess.run([os.path.join(TOOLS, "x11_tree"), hex(whole)],
                       capture_output=True, text=True)
    m = re.search(r"x=(-?\d+), y=(-?\d+), w=\d+, h=\d+, map_state=(\d)", r.stdout)
    p = re.search(r"Parent=0x([0-9a-f]+)", r.stdout)
    if not m:
        return None
    return {"x": int(m.group(1)), "y": int(m.group(2)),
            "mapped": m.group(3) == "2",
            "parent": int(p.group(1), 16) if p else None}


def attach(surf, top, x, y, w, h):
    t = x11_tree(top)
    if not t or not t["mapped"]:
        return                                  # host not visible; nothing to do
    s = x11_tree(surf)
    rx, ry = x - t["x"], y - t["y"]
    if s and s["mapped"] and s["parent"] == top and (s["x"], s["y"]) == (rx, ry):
        return                                  # already attached correctly
    r = subprocess.run([os.path.join(TOOLS, "x11_reparent"), hex(surf), hex(top),
                        str(rx), str(ry)], capture_output=True, text=True)
    if r.returncode == 0:
        log(f"attached 0x{surf:x} -> host 0x{top:x} at {rx},{ry} ({w}x{h})")
    else:
        log(f"attach FAILED 0x{surf:x} -> 0x{top:x}: "
            f"{(r.stderr or r.stdout).strip()}")


def spawn_watcher():
    env = {**os.environ, "WINEPREFIX": PREFIX, "WINEDEBUG": "-all"}
    return subprocess.Popen([WINE, WATCHER, EVENTS_WIN], env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            start_new_session=True)


def stop(*_a):
    global _running
    _running = False


def main():
    lock = open(os.path.join(TOOLS, "webview-watchd.lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("revit-webview-watchd already running")
        return 1

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    log(f"watchd starting (prefix: {PREFIX})")
    watcher = spawn_watcher()
    last_spawn = time.time()

    pos = os.path.getsize(EVENTS) if os.path.exists(EVENTS) else 0

    while _running:
        if watcher.poll() is not None and time.time() - last_spawn > 5:
            log("watcher exited; respawning")
            watcher = spawn_watcher()
            last_spawn = time.time()
        try:
            size = os.path.getsize(EVENTS)
        except FileNotFoundError:
            time.sleep(0.4)
            continue
        if size < pos:
            pos = 0                             # rotated/truncated
        if size > pos:
            with open(EVENTS, "r", errors="replace") as f:
                f.seek(pos)
                for line in f:
                    parts = line.split()
                    if len(parts) == 7 and parts[0] == "attach":
                        try:
                            attach(int(parts[1], 16), int(parts[2], 16),
                                   *map(int, parts[3:7]))
                        except ValueError:
                            pass
                    else:
                        log(f"unparsed event: {line.strip()[:120]}")
                pos = f.tell()
        time.sleep(0.1)

    watcher.terminate()
    log("watchd stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
