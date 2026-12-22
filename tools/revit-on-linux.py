#!/usr/bin/env python3
"""Revit on Linux — a small setup and launch app for people who prefer not to
use the terminal. It drives the repository's own scripts (install.sh,
deploy-revit.sh, the revit-2027 launcher), so the app and the command line
always do exactly the same thing.

Requires: Python 3, PyGObject, GTK 4, libadwaita 1.5+.
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import urllib.request

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gio, GLib, Gtk  # noqa: E402

APP_ID = "io.github.jabern.RevitOnLinux"
REPO_DIR = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
HOME = os.path.expanduser("~")
IN_FLATPAK = bool(os.environ.get("FLATPAK_ID"))
DATA_HOME = os.environ.get("XDG_DATA_HOME", os.path.join(HOME, ".local/share"))
CACHE_HOME = os.environ.get("XDG_CACHE_HOME", os.path.join(HOME, ".cache"))
CONFIG_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME", os.path.join(HOME, ".config")), "revit-linux")
CONFIG_FILE = os.path.join(CONFIG_DIR, "config")
# A terminal install's configuration; in the Flatpak, HOME is the real home folder.
HOST_CONFIG_FILE = os.path.join(HOME, ".config/revit-linux/config")
GUI_SETTINGS = os.path.join(CONFIG_DIR, "app.ini")
DOWNLOAD_URL = "https://manage.autodesk.com/products"
RELEASES_API = "https://api.github.com/repos/Jabern/revit-linux/releases?per_page=30"
APP_BUNDLE = "RevitOnLinux.flatpak"
DISK_NEEDED_GB = 25
ANSI = re.compile(r"\x1b\[[0-9;]*m")

# Script output -> (progress fraction, friendly description), in installation order.
MILESTONES = [
    (re.compile(r"\[Step 1/4\]"), 0.02, "Checking your computer"),
    (re.compile(r"\[Step 2/4\]"), 0.04, "Getting the Windows compatibility layer"),
    (re.compile(r"\[Step 3/4\]"), 0.10, "Preparing a private Windows environment"),
    (re.compile(r"Installing Microsoft core fonts"), 0.14, "Installing fonts"),
    (re.compile(r"Installing DXVK"), 0.18, "Setting up fast 3D graphics"),
    (re.compile(r"\[Step 4/4\]"), 0.20, "Installing Revit"),
    (re.compile(r"Installing prerequisites"), 0.22, "Installing Visual C++, .NET and WebView2 from the Revit download"),
    (re.compile(r"licensing service"), 0.32, "Installing Autodesk's licensing service"),
    (re.compile(r"Extracting x64"), 0.38, "Copying Revit — this takes a while"),
    (re.compile(r"Extracting Content"), 0.62, "Copying the material library"),
    (re.compile(r"package registry hives"), 0.84, "Registering Revit's components"),
    (re.compile(r"Registering the product"), 0.88, "Registering Revit with the licensing service"),
    (re.compile(r"Writing product configuration"), 0.91, "Writing Revit's settings"),
    (re.compile(r"post-install configuration"), 0.95, "Finishing"),
]

# Content packs (x64/RCLE<code> on the media) with a readable name.
CONTENT_NAMES = {
    "ENUM": "English, metric", "ENUI": "English, imperial", "ENG": "English (UK)",
    "DEU": "German", "FRA": "French", "ITA": "Italian", "ESP": "Spanish", "PTB": "Portuguese (Brazil)",
    "NLD": "Dutch", "PLK": "Polish", "CSY": "Czech", "RUS": "Russian", "HUN": "Hungarian",
    "JPN": "Japanese", "KOR": "Korean", "CHS": "Chinese (Simplified)", "CHT": "Chinese (Traditional)",
}


def read_config(path=CONFIG_FILE):
    cfg = {}
    try:
        with open(path) as f:
            for line in f:
                m = re.match(r'\s*(\w+)=(")?(.*?)(?(2)")\s*$', line)
                if m:
                    # deploy-revit.sh and write_config escape \ " $ ` with a backslash
                    cfg[m.group(1)] = re.sub(r'\\(.)', r'\1', m.group(3)) if m.group(2) else m.group(3)
    except OSError:
        pass
    return cfg


def write_config(key, value):
    """Set KEY="VALUE" in the launcher's config, keeping every other line, as
    deploy-revit.sh's config_set does; an empty value removes the key."""
    try:
        with open(CONFIG_FILE) as f:
            lines = [line for line in f if not line.startswith(key + "=")]
    except OSError:
        lines = ["# revit-linux configuration\n"]
    if value:
        escaped = re.sub(r'[\\"$`]', lambda m: "\\" + m.group(0), value)
        lines.append(f'{key}="{escaped}"\n')
    os.makedirs(CONFIG_DIR, exist_ok=True)
    with open(CONFIG_FILE + ".tmp", "w") as f:
        f.writelines(lines)
    os.replace(CONFIG_FILE + ".tmp", CONFIG_FILE)


def release():
    return read_config().get("REVIT_RELEASE", "2027")


def default_prefix():
    """install.sh's default: in the Flatpak, the app's own data folder."""
    return os.path.join(DATA_HOME, "prefix") if IN_FLATPAK else os.path.join(HOME, ".wine-revit")


def prefix():
    return read_config().get("REVIT_PREFIX") or default_prefix()


def revit_exe(prefix_, release_=None):
    return os.path.join(prefix_, "drive_c/Program Files/Autodesk", f"Revit {release_ or release()}", "Revit.exe")


def revit_installed():
    return os.path.isfile(revit_exe(prefix()))


def host_install():
    """In the Flatpak: the prefix of a Revit installed from a terminal, which the
    app can use instead of installing Revit again. None elsewhere."""
    if not IN_FLATPAK:
        return None
    cfg = read_config(HOST_CONFIG_FILE)
    p = cfg.get("REVIT_PREFIX")
    return p if p and os.path.isfile(revit_exe(p, cfg.get("REVIT_RELEASE", "2027"))) else None


def wine_path():
    return read_config().get("REVIT_WINE", os.path.join(DATA_HOME, "wine-revit/bin/wine"))


def revit_running(prefix):
    """Whether Revit runs in PREFIX: its launcher holds .revit-launcher.lock while
    Revit runs (also from another Flatpak instance), and a Revit started some other
    way shows as a Revit.exe process of the prefix."""
    import fcntl
    try:
        fd = os.open(os.path.join(prefix, ".revit-launcher.lock"), os.O_RDONLY)
    except OSError:
        fd = None
    if fd is not None:
        try:
            fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except OSError:
            return True
        finally:
            os.close(fd)
    want = os.path.realpath(prefix)
    # Wine's own rule: WINEPREFIX, else $HOME/.wine, else the user's home; the
    # fallback only for a Wine process (one that maps ntdll.so). Wine names the
    # process as it was started, so revit.exe counts too.
    import pwd
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            if os.stat(f"/proc/{pid}").st_uid != os.getuid():
                continue
            with open(f"/proc/{pid}/comm") as f:
                if f.read().strip().lower() != "revit.exe":
                    continue
        except OSError:
            continue
        try:
            with open(f"/proc/{pid}/environ", "rb") as f:
                env = {}
                for v in f.read().split(b"\0"):
                    if b"=" in v:
                        k, _, val = v.partition(b"=")
                        env.setdefault(k, val)
        except OSError:
            if os.path.exists(f"/proc/{pid}"):
                return True   # may be this prefix's
            continue
        have = env.get(b"WINEPREFIX")
        if not have:
            try:
                with open(f"/proc/{pid}/maps", "rb") as f:
                    if not any(l.rstrip().endswith(b"/ntdll.so") for l in f):
                        continue
            except OSError:
                continue
            home = env.get(b"HOME") or os.fsencode(pwd.getpwuid(os.getuid()).pw_dir)
            have = home + b"/.wine"
        if os.path.realpath(os.fsdecode(have)) == want:
            return True
    return False


def launcher():
    name = f"revit-{release()}"
    if IN_FLATPAK:
        return shutil.which(name) or name
    local = os.path.join(HOME, ".local/bin", name)
    return local if os.path.exists(local) else (shutil.which(name) or local)


def app_version():
    """This app's version, the newest release in its metainfo; None if unknown."""
    for path in (os.path.join(REPO_DIR, "..", "metainfo", f"{APP_ID}.metainfo.xml"),  # Flatpak
                 os.path.join(REPO_DIR, "flatpak", f"{APP_ID}.metainfo.xml")):         # checkout
        try:
            with open(path) as f:
                m = re.search(r'<release version="([\d.]+)"', f.read())
        except OSError:
            continue
        if m:
            return m.group(1)
    return None


def version_tuple(version):
    return tuple(int(n) for n in re.findall(r"\d+", version or ""))


def latest_release():
    """(version, Flatpak bundle URL) of the newest app release on GitHub, betas (pre-releases)
    included; None without one. The Wine runtime's own releases carry no Flatpak bundle.
    Blocks: call it in a thread."""
    request = urllib.request.Request(RELEASES_API, headers={"Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(request, timeout=15) as response:
        releases = json.load(response)
    found = [(info.get("tag_name", "").lstrip("v"), asset["browser_download_url"])
             for info in releases if not info.get("draft")
             for asset in info.get("assets", []) if asset.get("name") == APP_BUNDLE]
    return max(found, key=lambda release: version_tuple(release[0]), default=None)


def runtime_outdated():
    """The downloaded Wine runtime is not the one this version of the app comes with
    (install.sh's WINE_RELEASE_SHA256); a runtime built here is never outdated."""
    runtime = os.path.dirname(os.path.dirname(wine_path()))
    try:
        with open(os.path.join(runtime, ".revit-linux-runtime")) as f:
            stamp = f.read().strip()
        with open(os.path.join(REPO_DIR, "install.sh")) as f:
            m = re.search(r'^WINE_RELEASE_SHA256="([0-9a-f]+)"', f.read(), re.M)
    except OSError:
        return False
    return bool(m) and stamp != m.group(1) and not stamp.startswith("local-build")


def in_thread(work, done):
    """Run work() in a thread and done(result, error) in the main loop."""
    def run():
        try:
            result, error = work(), None
        except Exception as e:  # network, disk: reported to the user
            result, error = None, e
        GLib.idle_add(lambda: done(result, error) and False)
    threading.Thread(target=run, daemon=True).start()


def run_quiet(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def spawn(cmd, **kwargs):
    """Start a program the app does not wait for; GLib collects its exit
    status, so a closed Revit does not linger as a zombie process."""
    proc = subprocess.Popen(cmd, **kwargs)
    GLib.child_watch_add(GLib.PRIORITY_DEFAULT, proc.pid, lambda *_: None)
    return proc


def graphics_cards():
    """Vulkan devices as (kind, name), kind "gpu" or "cpu" (software); [] without
    Vulkan. tools/list-gpus.py runs apart, so a faulty driver cannot take the app down."""
    out = run_quiet(sys.executable, "-I", os.path.join(REPO_DIR, "tools", "list-gpus.py"))
    return [tuple(line.split("\t", 1)) for line in out.splitlines() if "\t" in line]


def content_packs(media):
    """Content packs on the media: the codes of x64/RCLE<code>/RCLE<code>.adix."""
    packs = []
    try:
        for name in sorted(os.listdir(os.path.join(media, "x64"))):
            code = name[4:]
            if name.startswith("RCLE") and os.path.isfile(os.path.join(media, "x64", name, name + ".adix")):
                packs.append(code)
    except OSError:
        pass
    return packs


def is_media(path):
    return bool(path) and os.path.isfile(os.path.join(path, "x64/RCPCOM/RCPCOM.adix"))


def find_media():
    """An extracted Revit download in Downloads, the newest first."""
    downloads = os.path.join(HOME, "Downloads")
    try:
        found = [os.path.join(downloads, d) for d in os.listdir(downloads)]
    except OSError:
        return None
    found = [d for d in found if "revit" in os.path.basename(d).lower() and is_media(d)]
    return max(found, key=os.path.getmtime) if found else None


# --- system checks -------------------------------------------------------------

def check_graphics():
    cards = graphics_cards()
    gpus = [name for kind, name in cards if kind == "gpu"]
    if gpus:
        return True, "3D graphics ready", ", ".join(gpus)
    if cards:
        return False, "No 3D graphics driver", "Only software rendering was found. Install the driver for your graphics card."
    return False, "3D graphics are not set up", "Install the Vulkan driver for your graphics card (your distribution's driver manager can do this)."


def check_disk():
    target = os.path.dirname(prefix())
    while target and not os.path.isdir(target):
        target = os.path.dirname(target)
    free_gb = shutil.disk_usage(target or HOME).free / 1e9
    if free_gb >= DISK_NEEDED_GB:
        return True, "Enough free space", f"{free_gb:.0f} GB free"
    return False, "Low disk space", f"{free_gb:.0f} GB free — Revit needs about {DISK_NEEDED_GB} GB"


def check_tools():
    missing = [t for t in ("curl", "tar", "xz", "cabextract", "python3") if not shutil.which(t)]
    if not missing:
        return True, "Everything needed is installed", "curl, tar, xz, cabextract and Python are present"
    return False, "A few small tools are missing", "Please install: " + ", ".join(missing)


def check_session():
    if os.environ.get("DISPLAY"):
        return True, "Windows can open", "Revit's windows use X11 (XWayland on Wayland desktops)"
    return False, "No X11 display", "Revit needs X11 or XWayland; log in to a desktop session that provides it"


CHECKS = [check_graphics, check_disk, check_tools, check_session]


def app_icon_path():
    """Revit's own icon, read from Revit.exe by deploy-revit.sh, else this app's."""
    for path in (os.path.join(DATA_HOME, "revit-linux", f"revit-{release()}.png"),
                 os.path.join(REPO_DIR, "flatpak", f"{APP_ID}.svg"),
                 os.path.join(REPO_DIR, "..", "icons/hicolor/256x256/apps", f"{APP_ID}.png")):
        if os.path.isfile(path):
            return path
    return None


def app_status_page(title, description):
    page = Adw.StatusPage(title=title, description=description)
    try:
        page.set_paintable(Gdk.Texture.new_from_filename(app_icon_path()))
    except (GLib.Error, TypeError):
        page.set_icon_name("applications-engineering-symbolic")
    return page


def app_header(title, description):
    """Compact icon and title for pages with more content below."""
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, margin_top=12)
    icon = app_icon_path()
    if icon:
        box.append(Gtk.Image(file=icon, pixel_size=96, margin_bottom=6))
    else:
        box.append(Gtk.Image(icon_name="applications-engineering-symbolic", pixel_size=96, margin_bottom=6))
    label = Gtk.Label(label=title)
    label.add_css_class("title-1")
    box.append(label)
    box.append(Gtk.Label(label=description, wrap=True, justify=Gtk.Justification.CENTER))
    return box


# --- user interface -----------------------------------------------------------

class Window(Adw.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Revit on Linux", default_width=640, default_height=720)
        self.expert = self.load_expert()
        self.media = find_media()
        self.content = "ENUM"
        self.materials = True
        self.log_lines = []
        self.proc = None
        self.exit_status = 0

        self.toasts = Adw.ToastOverlay()
        self.nav = Adw.NavigationView()
        self.toasts.set_child(self.nav)
        self.set_content(self.toasts)

        action = Gio.SimpleAction.new_stateful("expert", None, GLib.Variant.new_boolean(self.expert))
        action.connect("change-state", self.on_expert)
        self.add_action(action)
        for name, cb in (("about", self.on_about), ("report", self.on_report)):
            a = Gio.SimpleAction.new(name, None)
            a.connect("activate", cb)
            self.add_action(a)

        self.show_start()

    # settings
    def load_expert(self):
        try:
            with open(GUI_SETTINGS) as f:
                return "expert=1" in f.read()
        except OSError:
            return False

    def save_expert(self):
        os.makedirs(CONFIG_DIR, exist_ok=True)
        with open(GUI_SETTINGS, "w") as f:
            f.write(f"expert={int(self.expert)}\n")

    # common page scaffolding
    def page(self, title, child, tag):
        header = Adw.HeaderBar()
        menu = Gio.Menu()
        menu.append("Expert mode", "win.expert")
        menu.append("Create a problem report", "win.report")
        menu.append("About", "win.about")
        header.pack_end(Gtk.MenuButton(icon_name="open-menu-symbolic", menu_model=menu, tooltip_text="Menu"))
        view = Adw.ToolbarView()
        view.add_top_bar(header)
        scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, propagate_natural_height=True)
        clamp = Adw.Clamp(maximum_size=560, child=child, margin_top=12, margin_bottom=24, margin_start=12, margin_end=12)
        scroll.set_child(clamp)
        view.set_content(scroll)
        return Adw.NavigationPage(title=title, child=view, tag=tag)

    @staticmethod
    def pill(label, primary=True):
        b = Gtk.Button(label=label, halign=Gtk.Align.CENTER)
        b.add_css_class("pill")
        if primary:
            b.add_css_class("suggested-action")
        return b

    def toast(self, text):
        self.toasts.add_toast(Adw.Toast(title=text, timeout=4))

    def show_start(self):
        self.nav.replace([self.home_page() if revit_installed() else self.welcome_page()])

    # welcome -> checks -> media -> install -> done
    def welcome_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        box.append(app_status_page("Welcome", "Let's get Autodesk Revit running on Linux.\n"
                                              "You need the Revit download from your Autodesk account; "
                                              "the rest needs no terminal."))
        start = self.pill("Get Started")
        start.connect("clicked", lambda *_: self.nav.push(self.checks_page()))
        box.append(start)
        existing = host_install()
        if existing:
            group = Adw.PreferencesGroup(title="Already installed from a terminal?",
                                         description="Revit on Linux can use that Revit instead of installing it again. "
                                                     "Then run it from one place at a time: this app or the terminal "
                                                     "launcher, not both at once.")
            row = Adw.ActionRow(title="Use the installed Revit", subtitle=existing, activatable=True)
            row.add_prefix(Gtk.Image(icon_name="emblem-shared-symbolic"))
            row.add_suffix(Gtk.Image(icon_name="go-next-symbolic"))
            row.connect("activated", lambda *_: self.adopt(existing))
            group.add(row)
            box.append(group)
        return self.page("Revit on Linux", box, "welcome")

    def checks_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        group = Adw.PreferencesGroup(title="Your computer",
                                     description="Checking that everything Revit needs is in place.")
        ok_all = True
        for check in CHECKS:
            ok, title, detail = check()
            ok_all &= ok
            row = Adw.ActionRow(title=title, subtitle=detail)
            icon = Gtk.Image(icon_name="object-select-symbolic" if ok else "dialog-warning-symbolic")
            icon.add_css_class("success" if ok else "warning")
            row.add_prefix(icon)
            group.add(row)
        box.append(group)
        if not ok_all:
            box.append(Gtk.Label(label="You can continue, but fix the warnings above if Revit does not start.",
                                 wrap=True, css_classes=["dim-label"]))
        nxt = self.pill("Continue")
        nxt.connect("clicked", lambda *_: self.nav.push(self.media_page()))
        box.append(nxt)
        return self.page("Check", box, "checks")

    def media_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        group = Adw.PreferencesGroup(
            title="The Revit download",
            description="In your Autodesk account, download Revit 2027's installation files and extract them. "
                        "Then choose the extracted folder here: it holds Setup.exe, x64 and Content.")
        get = Adw.ActionRow(title="Autodesk account", subtitle="Opens Products and Services", activatable=True)
        get.add_suffix(Gtk.Image(icon_name="web-browser-symbolic"))
        get.connect("activated", lambda *_: Gtk.UriLauncher(uri=DOWNLOAD_URL).launch(self, None, None, None))
        group.add(get)
        self.media_row = Adw.ActionRow(title="Extracted download", activatable=True)
        self.media_row.add_suffix(Gtk.Image(icon_name="folder-open-symbolic"))
        self.media_row.connect("activated", self.on_choose_media)
        group.add(self.media_row)
        box.append(group)

        options = Adw.PreferencesGroup(title="Options")
        self.content_row = Adw.ComboRow(title="Content", subtitle="Templates and families")
        self.content_row.connect("notify::selected", self.on_content_selected)
        options.add(self.content_row)
        materials = Adw.SwitchRow(title="Material library", subtitle="Autodesk's materials for rendering, 2.9 GB",
                                  active=self.materials)
        materials.connect("notify::active", lambda row, _p: setattr(self, "materials", row.get_active()))
        options.add(materials)
        box.append(options)

        self.install_btn = self.pill("Install Revit")
        self.install_btn.connect("clicked", lambda *_: self.start_install())
        box.append(self.install_btn)
        box.append(Gtk.Label(label="Installing takes 15 to 40 minutes. Revit asks you to sign in with your "
                                   "Autodesk account when it first starts.",
                             wrap=True, justify=Gtk.Justification.CENTER, css_classes=["dim-label"]))
        self.update_media_row()
        return self.page("Revit download", box, "media")

    def update_media_row(self):
        packs = content_packs(self.media) if is_media(self.media) else []
        if is_media(self.media):
            self.media_row.set_subtitle(self.media)
        elif self.media:
            self.media_row.set_subtitle("This folder is not an extracted Revit download (x64/RCPCOM is missing)")
        else:
            self.media_row.set_subtitle("Choose the extracted folder")
        self.packs = packs or ["ENUM"]
        self.content_row.set_model(Gtk.StringList.new([f"{CONTENT_NAMES.get(p, p)} ({p})" for p in self.packs]))
        self.content_row.set_selected(self.packs.index(self.content) if self.content in self.packs else 0)
        self.content_row.set_sensitive(bool(packs))
        self.install_btn.set_sensitive(is_media(self.media))

    def on_content_selected(self, row, _pspec):
        if 0 <= row.get_selected() < len(getattr(self, "packs", [])):
            self.content = self.packs[row.get_selected()]

    def on_choose_media(self, *_):
        dialog = Gtk.FileDialog(title="Choose the extracted Revit download")
        if os.path.isdir(os.path.join(HOME, "Downloads")):
            dialog.set_initial_folder(Gio.File.new_for_path(os.path.join(HOME, "Downloads")))

        def done(dlg, res):
            try:
                folder = dlg.select_folder_finish(res)
            except GLib.Error:
                return
            self.media = folder.get_path()
            self.update_media_row()
        dialog.select_folder(self, None, done)

    # running the scripts
    def progress_page(self, title):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18, margin_top=24)
        if hasattr(Adw, "Spinner"):  # libadwaita 1.6+
            self.spinner = Adw.Spinner(height_request=48)
        else:
            self.spinner = Gtk.Spinner(spinning=True, height_request=48)
        box.append(self.spinner)
        self.step_label = Gtk.Label(label="Starting…", wrap=True, justify=Gtk.Justification.CENTER)
        self.step_label.add_css_class("title-3")
        box.append(self.step_label)
        self.bar = Gtk.ProgressBar(margin_start=24, margin_end=24)
        box.append(self.bar)
        self.log_view = Gtk.TextView(editable=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR,
                                     top_margin=8, bottom_margin=8, left_margin=8, right_margin=8)
        log_scroll = Gtk.ScrolledWindow(min_content_height=260, child=self.log_view)
        log_scroll.add_css_class("card")
        box.append(Gtk.Expander(label="Details", child=log_scroll, expanded=self.expert))
        self.cancel_button = Gtk.Button(label="Cancel", halign=Gtk.Align.CENTER)
        self.cancel_button.add_css_class("pill")
        self.cancel_button.connect("clicked", self.on_cancel)
        box.append(self.cancel_button)
        page = self.page(title, box, "progress")
        page.set_can_pop(False)
        return page

    def run_script(self, title, argv, on_done):
        self.log_lines = []
        self.cancelled = False
        # in a process group of its own, so that Cancel ends the script and what it started
        if shutil.which("setsid"):
            argv = ["setsid", *argv]
        self.nav.push(self.progress_page(title))
        launcher_ = Gio.SubprocessLauncher.new(Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_MERGE)
        launcher_.unsetenv("WINEDLLOVERRIDES")
        launcher_.set_cwd(REPO_DIR)
        try:
            self.proc = launcher_.spawnv(argv)
        except GLib.Error as e:
            self.finish(False, str(e), on_done)
            return
        stream = Gio.DataInputStream.new(self.proc.get_stdout_pipe())
        # The script's end is its exit, not the end of its output: Wine's background
        # processes (wineserver, services) inherit the pipe and can keep it open.
        self.reading = Gio.Cancellable()
        self.proc.wait_check_async(None, lambda p, r: self.on_exit(p, r, on_done))
        self.read_line(stream)

    def read_line(self, stream):
        cancellable = self.reading

        def got(src, res):
            # A line that is not UTF-8 (a Windows installer's output) raises; it is
            # consumed, so go on reading: stopping would fill the pipe and hang the setup.
            try:
                line, _ = src.read_line_finish_utf8(res)
            except GLib.Error as e:
                if e.matches(Gio.io_error_quark(), Gio.IOErrorEnum.CANCELLED):
                    return
                line = "�"
            if line is None:
                return
            self.on_output(ANSI.sub("", line))
            self.read_line(stream)
        stream.read_line_async(GLib.PRIORITY_DEFAULT, cancellable, got)

    def on_output(self, line):
        self.log_lines.append(line)
        buf = self.log_view.get_buffer()
        buf.insert(buf.get_end_iter(), line + "\n")
        self.log_view.scroll_to_mark(buf.get_insert(), 0, False, 0, 0)
        for pattern, fraction, text in MILESTONES:
            if pattern.search(line) and fraction >= self.bar.get_fraction():
                self.bar.set_fraction(fraction)
                self.step_label.set_label(text)

    def on_exit(self, proc, res, on_done):
        try:
            ok = proc.wait_check_finish(res)
        except GLib.Error:
            ok = False
        self.exit_status = proc.get_exit_status() if proc.get_if_exited() else -1

        # the script's last lines may still be in the pipe: give them a moment, then stop
        # reading (the pipe may never close, see run_script)
        def done():
            self.reading.cancel()
            tail = "\n".join(l for l in self.log_lines[-8:] if l.strip())
            if self.cancelled:
                tail = "Cancelled.\n" + tail
            self.finish(ok, tail, on_done)
            return False
        GLib.timeout_add(500, done)

    def on_cancel(self, *_):
        """End the running script and every process of its group, then whatever it
        left running in the prefix (an installer under Wine)."""
        if self.proc is None or self.cancelled:
            return
        self.cancelled = True
        self.cancel_button.set_sensitive(False)
        self.step_label.set_label("Cancelling…")
        pid = int(self.proc.get_identifier())
        try:
            os.killpg(pid, signal.SIGTERM)
        except OSError:
            self.proc.send_signal(signal.SIGTERM)

        # then what the step left in the prefix (an installer under Wine); a Revit the
        # user opened meanwhile is left alone
        def stop():
            if not revit_running(prefix()):
                subprocess.run([launcher(), "--stop"], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, timeout=60)
        in_thread(stop, lambda *_: None)

    def finish(self, ok, detail, on_done):
        self.proc = None
        if getattr(self, "cancel_button", None):
            self.cancel_button.set_visible(False)
        self.spinner.set_visible(False)
        self.bar.set_fraction(1.0 if ok else self.bar.get_fraction())
        on_done(ok, detail)

    def start_install(self):
        argv = [os.path.join(REPO_DIR, "install.sh"), "--media", self.media, "--content", self.content]
        if not self.materials:
            argv.append("--no-materials")
        self.run_script("Installing Revit", argv, self.install_done)

    def adopt(self, existing):
        """Use the prefix of a terminal install: install.sh prepares the runtime and
        the prefix's settings, keeping its registry and Revit as they are."""
        write_config("REVIT_PREFIX_SHARED", "1")
        self.run_script("Setting up", [os.path.join(REPO_DIR, "install.sh"), "--prefix", existing], self.install_done)

    def install_done(self, ok, detail):
        if ok and revit_installed():
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
            box.append(Adw.StatusPage(icon_name="object-select-symbolic", title=f"Revit {release()} is ready",
                                      description="You'll also find Revit in your applications menu. "
                                                  "The first start asks you to sign in with your Autodesk account."))
            open_btn = self.pill(f"Open Revit {release()}")
            open_btn.connect("clicked", self.on_open_revit)
            box.append(open_btn)
            self.nav.replace([self.home_page(), self.page("Done", box, "done")])
        else:
            self.show_failure("The installation did not finish", detail)

    def show_failure(self, title, detail):
        dialog = Adw.AlertDialog(heading=title,
                                 body="Nothing was lost. You can try again, or create a problem report "
                                      "(menu → Create a problem report) and share it with us.")
        if detail:
            label = Gtk.Label(label=detail, wrap=True, xalign=0, selectable=True)
            label.add_css_class("monospace")
            label.add_css_class("caption")
            dialog.set_extra_child(Gtk.Expander(label="Technical details", child=label, expanded=self.expert))
        dialog.add_response("ok", "OK")
        if self.nav.get_visible_page().get_tag() == "progress":
            self.nav.pop()
        dialog.present(self)

    # home screen for an existing installation
    def home_page(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=24)
        box.append(app_header(f"Revit {release()}", "Installed and ready."))
        open_btn = self.pill("Open Revit")
        open_btn.connect("clicked", self.on_open_revit)
        box.append(open_btn)
        if runtime_outdated():
            box.append(self.runtime_update_group())

        group = Adw.PreferencesGroup(title="Maintenance")
        for title, subtitle, icon, cb in (
            ("Check for updates", "Get the newest fixes for Revit on Linux", "software-update-available-symbolic", self.on_update),
            ("Repair", "Restore the settings Revit needs, keeping your files and sign-in", "applications-engineering-symbolic", self.on_repair),
            ("Revit is stuck", "Close every part of Revit that is still running", "process-stop-symbolic", self.on_stop),
            ("Uninstall", "Remove Revit and everything this app installed", "user-trash-symbolic", self.on_uninstall),
        ):
            row = Adw.ActionRow(title=title, subtitle=subtitle, activatable=True)
            row.add_prefix(Gtk.Image(icon_name=icon))
            row.connect("activated", cb)
            group.add(row)
        box.append(group)

        if self.expert:
            box.append(self.expert_group())
        return self.page("Revit on Linux", box, "home")

    def runtime_update_group(self):
        """After the app was updated: the Wine runtime it comes with isn't installed yet."""
        group = Adw.PreferencesGroup()
        row = Adw.ActionRow(title="Finish updating", subtitle="This version of Revit on Linux comes with a newer "
                                                              "Windows compatibility layer")
        row.add_prefix(Gtk.Image(icon_name="software-update-available-symbolic"))
        button = Gtk.Button(label="Update", valign=Gtk.Align.CENTER)
        button.add_css_class("suggested-action")
        button.connect("clicked", lambda *_: self.update_runtime())
        row.add_suffix(button)
        group.add(row)
        return group

    def expert_group(self):
        group = Adw.PreferencesGroup(title="Expert", description="Direct access to the Wine environment.")
        wine = wine_path()
        version = run_quiet(wine, "--version").strip() or "not found"
        group.add(Adw.ActionRow(title="Wine runtime", subtitle=f"{version} — {os.path.dirname(os.path.dirname(wine))}"))
        prefix_row = Adw.ActionRow(title="Wine prefix", subtitle=prefix(), activatable=True)
        prefix_row.add_suffix(Gtk.Image(icon_name="folder-open-symbolic"))
        prefix_row.connect("activated", lambda *_: self.open_path(prefix()))
        group.add(prefix_row)
        tools = [("Wine configuration", lambda *_: self.wine_tool("winecfg")),
                 ("Registry editor", lambda *_: self.wine_tool("regedit")),
                 ("Edit DXVK settings", lambda *_: self.open_path(self.dxvk_conf())),
                 ("Show Revit's journals", lambda *_: self.open_path(self.journals()))]
        if not IN_FLATPAK:  # the sandbox has no host terminal and no Wine toolchain
            tools += [("Open a terminal in the prefix", self.on_terminal),
                      ("Rebuild Wine from source", self.on_rebuild)]
        for title, cb in tools:
            row = Adw.ActionRow(title=title, activatable=True)
            row.add_suffix(Gtk.Image(icon_name="go-next-symbolic"))
            row.connect("activated", cb)
            group.add(row)
        return group

    def on_open_revit(self, *_):
        try:
            spawn([launcher()], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.toast(f"Opening Revit {release()}… the first start takes a minute or two")
        except OSError as e:
            self.show_failure("Revit could not be started", str(e))

    def on_update(self, *_):
        """A newer app release replaces the app itself, which brings its own Wine
        runtime; else install.sh refreshes the runtime this version comes with."""
        current = app_version()

        def checked(found, error):
            if error or not found or not current:
                self.update_runtime()
                return
            version, bundle = found
            if version_tuple(version) <= version_tuple(current):
                self.update_runtime()
            elif IN_FLATPAK:
                self.update_app(version, bundle, current)
            else:
                dialog = Adw.AlertDialog(heading=f"Revit on Linux {version} is available",
                                         body=f"You have {current}. In the folder you installed it from, run "
                                              "git pull, then ./install.sh")
                dialog.add_response("ok", "OK")
                dialog.present(self)

        self.toast("Checking for updates…")
        in_thread(latest_release, checked)

    def update_runtime(self):
        self.run_script("Updating", [os.path.join(REPO_DIR, "install.sh")],
                        lambda ok, d: self.after_maintenance(ok, d, "Revit on Linux is up to date"))

    def update_app(self, version, bundle, current):
        """Update the Flatpak in place through the Flatpak portal, from the repository
        it was installed from; installs from a bundle without one get the new bundle."""
        def progress(_proxy, _sender, signal, params):
            if signal == "Progress" and params.unpack()[0].get("status", 0) != 0:
                finish(params.unpack()[0])

        def finish(info):
            """status 2: done; 1: nothing to update; 3: failed (or no answer)."""
            if not pending:
                return
            pending.clear()
            monitor.disconnect(handler)
            monitor.call("Close", None, Gio.DBusCallFlags.NONE, -1, None, None)
            status = info.get("status")
            if status == 2:
                self.offer_restart(version)
            elif bundle:
                self.offer_app_update(version, bundle, current)
            else:
                self.show_failure("Revit on Linux was not updated", info.get("error_message", ""))

        try:
            bus = Gio.bus_get_sync(Gio.BusType.SESSION)
            portal = Gio.DBusProxy.new_sync(bus, Gio.DBusProxyFlags.NONE, None, "org.freedesktop.portal.Flatpak",
                                            "/org/freedesktop/portal/Flatpak", "org.freedesktop.portal.Flatpak", None)
            path = portal.call_sync("CreateUpdateMonitor", GLib.Variant("(a{sv})", ({},)),
                                    Gio.DBusCallFlags.NONE, -1, None).unpack()[0]
            monitor = Gio.DBusProxy.new_sync(bus, Gio.DBusProxyFlags.NONE, None, "org.freedesktop.portal.Flatpak",
                                             path, "org.freedesktop.portal.Flatpak.UpdateMonitor", None)
            handler = monitor.connect("g-signal", progress)
            pending = [True]
            monitor.call_sync("Update", GLib.Variant("(sa{sv})", ("", {})), Gio.DBusCallFlags.NONE, -1, None)
            # A portal that never answers counts as a failure: the bundle remains.
            GLib.timeout_add_seconds(120, lambda: finish({"status": 3}) and False)
        except GLib.Error:
            if bundle:
                self.offer_app_update(version, bundle, current)
            return
        self.toast(f"Updating Revit on Linux to {version}…")

    def offer_restart(self, version):
        """The portal installed the new version; this process still runs the old one."""
        dialog = Adw.AlertDialog(heading=f"Revit on Linux {version} is installed",
                                 body="Restart the app to use it. A Revit that is open keeps running "
                                      "the previous version until you close it.")
        dialog.add_response("later", "Later")
        dialog.add_response("restart", "Restart")
        dialog.set_response_appearance("restart", Adw.ResponseAppearance.SUGGESTED)

        def chosen(dlg, res):
            if dlg.choose_finish(res) != "restart":
                return
            # The portal starts the newest installed version; it waits for this
            # instance to leave, else it would only bring this window forward.
            try:
                bus = Gio.bus_get_sync(Gio.BusType.SESSION)
                bus.call_sync("org.freedesktop.portal.Flatpak", "/org/freedesktop/portal/Flatpak",
                              "org.freedesktop.portal.Flatpak", "Spawn",
                              GLib.Variant("(ayaaya{uh}a{ss}ua{sv})",
                                           (b"/\0", [b"sh\0", b"-c\0", b"sleep 1; exec revit-on-linux\0"],
                                            {}, {}, 2, {})),  # 2: FLATPAK_SPAWN_FLAGS_LATEST_VERSION
                              GLib.VariantType("(u)"), Gio.DBusCallFlags.NONE, -1, None)
            except GLib.Error as e:
                self.show_failure("Revit on Linux did not restart", e.message)
                return
            self.get_application().quit()
        dialog.choose(self, None, chosen)

    def offer_app_update(self, version, url, current):
        """Download the new Flatpak and hand it to the software center."""
        path = os.path.join(HOME, "Downloads", f"RevitOnLinux-{version}.flatpak")
        dialog = Adw.AlertDialog(heading=f"Revit on Linux {version} is available",
                                 body=f"You have {current}. The new version is downloaded to your Downloads folder "
                                      "and opens in your software center: install it there, then open Revit on "
                                      "Linux again. Your Revit and its settings stay.\n\n"
                                      "If no software center opens, run:\n"
                                      f"flatpak install --user {path.replace(HOME, '~', 1)}")
        dialog.add_response("cancel", "Later")
        dialog.add_response("download", "Download")
        dialog.set_response_appearance("download", Adw.ResponseAppearance.SUGGESTED)

        def download():
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with urllib.request.urlopen(url, timeout=60) as response, open(path + ".part", "wb") as f:
                shutil.copyfileobj(response, f)
            os.replace(path + ".part", path)

        def downloaded(_result, error):
            if error:
                self.show_failure("The new version was not downloaded", str(error))
            else:
                self.open_path(path)

        def chosen(dlg, res):
            if dlg.choose_finish(res) == "download":
                self.toast(f"Downloading Revit on Linux {version}…")
                in_thread(download, downloaded)
        dialog.choose(self, None, chosen)

    def on_repair(self, *_):
        argv = [os.path.join(REPO_DIR, "tools/deploy-revit.sh"), "--prefix", prefix(), "--wine", wine_path()]
        self.run_script("Repairing Revit", argv, lambda ok, d: self.after_maintenance(ok, d, "Repair finished"))

    def on_rebuild(self, *_):
        self.run_script("Building Wine", [os.path.join(REPO_DIR, "install.sh"), "--build-wine"],
                        lambda ok, d: self.after_maintenance(ok, d, "Wine was rebuilt"))

    def after_maintenance(self, ok, detail, message):
        if ok:
            self.nav.replace([self.home_page()])
            self.toast(message)
        else:
            self.show_failure("That did not work", detail)

    def on_stop(self, *_):
        # in a thread: stopping can take up to a minute, and the window must not freeze
        def stop():
            return subprocess.run([launcher(), "--stop"], stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL, timeout=60).returncode

        def done(rc, error):
            self.toast("Revit was closed" if error is None and rc == 0 else "Revit could not be stopped")

        if not revit_running(prefix()):
            in_thread(stop, done)
            return
        dialog = Adw.AlertDialog(heading="Close Revit?",
                                 body="Revit and everything it started are closed. "
                                      "Changes you haven't saved in Revit are lost.")
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("close", "Close Revit")
        dialog.set_response_appearance("close", Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_close_response("cancel")
        dialog.choose(self, None, lambda dlg, res: dlg.choose_finish(res) == "close" and in_thread(stop, done))

    def uninstall_targets(self):
        """Only paths this project created: its Wine prefix (marked by deploy-revit.sh
        when it made it; not a shared one from a terminal install, nor one that was
        there before), its runtime and its files. Returns (targets, kept): kept are
        the prefix and paths outside the home folder, which are left alone."""
        targets, kept = [], []
        pfx = prefix()
        if read_config().get("REVIT_PREFIX_SHARED") != "1" and os.path.isdir(os.path.join(pfx, "drive_c")):
            ours = os.path.exists(os.path.join(pfx, ".revit-linux-created")) or \
                (IN_FLATPAK and os.path.realpath(pfx) == os.path.realpath(default_prefix()))
            (targets if ours else kept).append(pfx)
        runtime = os.path.dirname(os.path.dirname(wine_path()))
        if os.path.exists(os.path.join(runtime, ".revit-linux-runtime")) or os.path.basename(runtime) == "wine-revit":
            targets.append(runtime)
        targets += [os.path.join(DATA_HOME, "revit-linux"), CONFIG_DIR, os.path.join(CACHE_HOME, "revit-linux"),
                    os.path.join(CACHE_HOME, "revit-webview2")]
        if IN_FLATPAK:
            # The sandbox's own cache: Wine Mono/Gecko and DXVK's state cache.
            # Nothing outside ~/.var/app: HOME is the real home folder here.
            targets += [os.path.join(CACHE_HOME, "wine"), os.path.join(CACHE_HOME, "dxvk")]
        else:
            apps = os.path.join(DATA_HOME, "applications")
            bins = os.path.join(HOME, ".local/bin")
            targets += [os.path.join(bins, n) for n in (f"revit-{release()}", "revit-signin-handler", "revit-open-url", "revit-webview-watchd.py",
                                                         "webview-watch.exe", "x11_tree", "x11_reparent")]
            targets += [os.path.join(apps, n) for n in (f"revit-{release()}.desktop", "revit-signin-handler.desktop")]
            targets += [os.path.join(DATA_HOME, "icons/hicolor/256x256/apps", f"revit-{release()}.png"),
                        os.path.join(DATA_HOME, "mime/packages/revit-linux.xml")]
        safe = self.safe_targets(targets)
        kept += [t for t in targets if t not in safe and os.path.lexists(t)]
        return safe, kept

    @staticmethod
    def safe_targets(targets):
        safe = []
        for t in targets:
            real = os.path.realpath(t)
            if os.path.lexists(t) and real.startswith(HOME + os.sep) and real != HOME and t not in safe:
                safe.append(t)
        return safe

    def on_uninstall(self, *_):
        targets, kept = self.uninstall_targets()
        shared = read_config().get("REVIT_PREFIX_SHARED") == "1"
        body = "This removes Revit, its settings and the Windows environment it runs in:\n\n" + "\n".join(targets)
        if shared:
            body = ("This app stops using the Revit installed from a terminal; that Revit stays. "
                    "It removes this app's own files:\n\n" + "\n".join(targets))
        if kept:
            body += ("\n\nNot made by this app, so left as they are; remove them yourself if you "
                     "no longer need them:\n\n" + "\n".join(kept))
        if revit_running(prefix()):
            body += "\n\nRevit is open: it is closed first, and changes you haven't saved are lost."
        dialog = Adw.AlertDialog(heading="Uninstall Revit?",
                                 body=body + "\n\nYour own projects in Documents are not touched.")
        dialog.add_response("cancel", "Cancel")
        dialog.add_response("remove", "Uninstall")
        dialog.set_response_appearance("remove", Adw.ResponseAppearance.DESTRUCTIVE)
        dialog.set_close_response("cancel")

        def chosen(dlg, res):
            if dlg.choose_finish(res) != "remove":
                return
            try:
                stopped = subprocess.run([launcher(), "--stop"], stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL, timeout=60).returncode == 0
            except (OSError, subprocess.SubprocessError):
                stopped = not os.path.exists(launcher())
            if not stopped:
                self.show_failure("Revit could not be stopped",
                                  "Close Revit, then uninstall again. Nothing was removed.")
                return
            self.remove_targets(targets)
            self.show_start()
            self.toast("Revit was uninstalled")
        dialog.choose(self, None, chosen)

    @staticmethod
    def remove_targets(targets):
        for t in targets:
            if os.path.isdir(t) and not os.path.islink(t):
                shutil.rmtree(t, ignore_errors=True)
            else:
                try:
                    os.unlink(t)
                except OSError:
                    pass
        if not IN_FLATPAK:
            run_quiet("update-mime-database", os.path.join(DATA_HOME, "mime"))
            run_quiet("update-desktop-database", os.path.join(DATA_HOME, "applications"))

    def dxvk_conf(self):
        return os.path.join(os.path.dirname(revit_exe(prefix())), "dxvk.conf")

    def journals(self):
        return os.path.join(prefix(), "drive_c/users", os.environ.get("USER", "user"),
                            "AppData/Local/Autodesk/Revit", f"Autodesk Revit {release()}", "Journals")

    def open_path(self, path):
        Gtk.FileLauncher(file=Gio.File.new_for_path(path)).launch(self, None, None, None)

    def wine_tool(self, tool):
        env = dict(os.environ, WINEPREFIX=prefix())
        env.pop("WINEDLLOVERRIDES", None)
        spawn([wine_path(), tool], env=env, start_new_session=True,
              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def on_terminal(self, *_):
        env = dict(os.environ, WINEPREFIX=prefix(),
                   PATH=os.path.dirname(wine_path()) + os.pathsep + os.environ.get("PATH", ""))
        for term in (os.environ.get("TERMINAL"), "kgx", "gnome-terminal", "konsole", "xfce4-terminal", "xterm"):
            if term and shutil.which(term):
                spawn([term], cwd=prefix(), env=env, start_new_session=True)
                return
        self.toast("No terminal application found")

    def on_report(self, *_):
        lines = ["Revit on Linux problem report", "", f"app: {app_version() or 'checkout'}"]
        lines += ["== System", run_quiet("uname", "-sr").strip(),
                  run_quiet("sh", "-c", ". /etc/os-release; echo $PRETTY_NAME").strip(),
                  "session: " + os.environ.get("XDG_SESSION_TYPE", "?") + " / " + os.environ.get("XDG_CURRENT_DESKTOP", "?")]
        lines += ["", "== Graphics"] + [f"{kind}: {name}" for kind, name in graphics_cards()]
        lines += ["", "== Wine", run_quiet(wine_path(), "--version").strip(),
                  f"Revit {release()}: " + ("installed" if revit_installed() else "not installed")]
        if self.log_lines:
            lines += ["", "== Last setup output"] + self.log_lines[-200:]
        path = os.path.join(HOME, "revit-on-linux-report.txt")
        with open(path, "w") as f:
            f.write("\n".join(lines) + "\n")
        self.toast("Report saved to your home folder")
        self.open_path(os.path.dirname(path))

    def on_expert(self, action, value):
        action.set_state(value)
        self.expert = value.get_boolean()
        self.save_expert()
        if self.proc is None:
            self.show_start()

    def on_about(self, *_):
        about = Adw.AboutDialog(application_name="Revit on Linux", developer_name="Revit on Linux contributors",
                                application_icon=APP_ID, version=app_version() or "",
                                website="https://github.com/Jabern/revit-linux",
                                issue_url="https://github.com/Jabern/revit-linux/issues",
                                license_type=Gtk.License.MIT_X11,
                                comments="Sets up and launches Autodesk Revit with Wine and DXVK. "
                                         "Not affiliated with Autodesk, Inc.")
        about.add_acknowledgement_section("Built on", [
            "Wine https://www.winehq.org",
            "DXVK by Philip Rebohle and contributors https://github.com/doitsujin/dxvk",
            "Rhino on Linux https://github.com/Jabern/rhino-linux",
        ])
        about.present(self)

    def do_close_request(self):
        if self.proc is not None:
            self.toast("Cancel this step first, or wait until it finishes")
            return True
        return False


class App(Adw.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.DEFAULT_FLAGS)

    def do_startup(self):
        Adw.Application.do_startup(self)
        # libadwaita's look is designed around the Adwaita icons; other themes
        # often lack the symbolic icons this app uses.
        if any(os.path.isdir(os.path.join(d, "icons/Adwaita")) for d in GLib.get_system_data_dirs()):
            Gtk.Settings.get_default().set_property("gtk-icon-theme-name", "Adwaita")

    def do_activate(self):
        win = self.props.active_window or Window(self)
        win.present()


if __name__ == "__main__":
    # The window class follows the program name; the app id makes it match the
    # app's menu entry, so the taskbar shows the app's icon.
    GLib.set_prgname(APP_ID)
    sys.exit(App().run(sys.argv))
