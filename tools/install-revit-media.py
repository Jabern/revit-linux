#!/usr/bin/env python3
"""Install Autodesk Revit into a Wine prefix from the official installation media.

Autodesk's ODIS installer cannot complete under Wine (its AdIX/MSIX steps and its
rollback logic fail), so this script performs the same steps itself:

  1. prerequisites shipped on the media (VC++ 2022, .NET Desktop, WebView2)
  2. Autodesk licensing service and Identity Manager (official sign-in)
  3. AdIX payload extraction (`.adix` files are ZIP archives with a VFS tree)
  4. the registry hives (`Registry.dat`) carried by those packages
  5. the configuration files the product's MSI custom action would write

Every step is idempotent: re-running the script skips work that is already done.
No licensing component is modified or bypassed; you sign in with your own
Autodesk account on first launch.

Usage:
    install-revit-media.py --media <DIR> --prefix <PREFIX> --wine <WINE> [options]

<DIR> is the extracted Autodesk download (the folder containing Setup.exe,
x64/, x86/, Content/ and 3rdParty/).
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import zipfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

# Per-release product data (public values Autodesk uses for the product's licensing).
RELEASES = {
    "2027": {
        "prod_key": "829S1",
        "prod_ver": "2027.0.0.F",
        "feature": "Revit_2027",
        "app_dir": "Revit 2027",
        "data_dir": "RVT 2027",
    },
}

# AdIX VFS roots and where they live in a Windows installation.
VFS_ROOTS = {
    "ProgramFilesX64": "Program Files",
    "ProgramFilesCommonX64": "Program Files/Common Files",
    "ProgramFilesX86": "Program Files (x86)",
    "ProgramFilesCommonX86": "Program Files (x86)/Common Files",
    "Common AppData": "ProgramData",
    "CommonAppData": "ProgramData",
}

# Core packages, relative to <media>/x64. Content packages are added per language.
CORE_PACKAGES = [
    "RCPCOM/RCPCOM.adix",              # the application
    "RCPCOMEXT/RCPCOMEXT.adix",        # MFC/UI extras
    "RCPCOMSH/RCPCOMSH.adix",          # shared components and fonts
    "RCPCOMSHRNDR/RCPCOMSHRNDR.adix",  # renderer
    "RS/RevitUnitSchemas.adix",        # unit schemas
    "RSL/UnitSchemasRevitLocale.adix",
    "dwgshared/realdwgshared260.adix", # DWG support
]

# Add-ins whose packages are not part of this install; their manifests make Revit
# show failing dialogs on every start, so they are disabled (renamed).
DISABLED_ADDINS = [
    "FormaAnalysisUI/Autodesk.FormaAnalysisUI.addin",
    "FormaOpenIn/Autodesk.FormaOpenIn.addin",
    "OrderData/Autodesk.OrderData.addin",
]


def file_crc(path):
    crc = 0
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            crc = zlib.crc32(chunk, crc)
    return crc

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


class Installer:
    def __init__(self, args):
        self.media = os.path.abspath(args.media)
        self.prefix = os.path.abspath(args.prefix)
        self.wine = args.wine
        self.release = RELEASES[args.release]
        self.content = [c.upper() for c in args.content.split(",") if c]
        self.materials = not args.no_materials
        self.drive_c = os.path.join(self.prefix, "drive_c")
        self.state_dir = os.path.join(self.prefix, ".revit-linux")
        self.env = dict(os.environ, WINEPREFIX=self.prefix, WINEDEBUG="-all")
        self.env.pop("WINEDLLOVERRIDES", None)
        os.makedirs(self.state_dir, exist_ok=True)

    # -- helpers -----------------------------------------------------------

    def log(self, msg):
        print(f"==> {msg}", flush=True)

    def done(self, step):
        return os.path.exists(os.path.join(self.state_dir, step + ".done"))

    def mark(self, step):
        open(os.path.join(self.state_dir, step + ".done"), "w").close()

    def wineserver_wait(self, timeout=600):
        """Wait for the prefix's processes to end; past TIMEOUT seconds (an installer
        that hangs, a dialog no one can see) end them, so the install doesn't wait forever."""
        server = os.path.join(os.path.dirname(self.wine), "wineserver")
        try:
            subprocess.run([server, "-w"], env=self.env, check=False, timeout=timeout)
        except subprocess.TimeoutExpired:
            if revit_running(self.prefix):
                self.log("Revit was started during the install; leaving the prefix's processes running")
                return
            self.log(f"Wine processes still running after {max(timeout // 60, 1)} minute(s); ending them")
            subprocess.run([server, "-k"], env=self.env, check=False)

    def run_wine(self, *args, ok=(0,), cwd=None, timeout=1800):
        try:
            r = subprocess.run([self.wine, *args], env=self.env, cwd=cwd, timeout=timeout,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            self.wineserver_wait(timeout=1)
            raise SystemExit(f"error: '{os.path.basename(args[0])}' did not finish within "
                             f"{timeout // 60} minutes")
        self.wineserver_wait()
        if r.returncode not in ok:
            raise SystemExit(f"error: '{os.path.basename(args[0])}' failed with exit code {r.returncode}")
        return r.returncode

    def media_path(self, *parts):
        path = os.path.join(self.media, *parts)
        if not os.path.exists(path):
            raise SystemExit(f"error: {path} not found; is --media the extracted Revit download?")
        return path

    def win_path(self, unix_path):
        """Path under drive_c -> C:\\..., anything else -> Z:\\..."""
        unix_path = os.path.abspath(unix_path)
        if unix_path.startswith(self.drive_c + os.sep):
            return "C:\\" + os.path.relpath(unix_path, self.drive_c).replace("/", "\\")
        return "Z:" + unix_path.replace("/", "\\")

    def c(self, *parts):
        return os.path.join(self.drive_c, *parts)

    # -- steps -------------------------------------------------------------

    def check_media(self):
        self.media_path("x64", "RCPCOM", "RCPCOM.adix")
        self.media_path("x86", "Licensing", "AdskLicensing-installer.exe")

    def prerequisites(self):
        if self.done("prerequisites"):
            return
        self.log("Installing prerequisites from the media (VC++ 2022, .NET Desktop, WebView2)")
        third = self.media_path("3rdParty")
        # 1638: a newer version is already installed; 3010: reboot required
        for arch in ("x64", "x86"):
            vc = os.path.join(third, arch, "VCRedist", "2022", f"VC_redist.{arch}.exe")
            if os.path.exists(vc):
                self.run_wine(vc, "/install", "/quiet", "/norestart", ok=(0, 1638, 3010))
        dotnet_dir = os.path.join(third, "x64", "dotNet")
        for root, _, files in os.walk(dotnet_dir):
            for f in sorted(files):
                if f.startswith("windowsdesktop-runtime") and f.endswith(".exe"):
                    self.run_wine(os.path.join(root, f), "/install", "/quiet", "/norestart", ok=(0, 1638, 3010))
        wv2 = os.path.join(third, "x64", "WebView2", "MicrosoftEdgeWebView2RuntimeInstallerX64.exe")
        if os.path.exists(wv2) and not self.webview2_installed():
            self.run_wine(wv2, "/silent", "/install", ok=(0, 3010))
        self.mark("prerequisites")

    def webview2_installed(self):
        base = self.c("Program Files (x86)", "Microsoft", "EdgeWebView", "Application")
        return os.path.isdir(base) and any(
            os.path.exists(os.path.join(base, d, "msedgewebview2.exe")) for d in os.listdir(base))

    def link_current(self, base):
        """Point <base>/Current at the newest version directory (Wine's mklink
        cannot create junctions on every filesystem)."""
        versions = sorted(d for d in os.listdir(base)
                          if d[0].isdigit() and os.path.isdir(os.path.join(base, d)))
        if not versions:
            return None
        current = os.path.join(base, "Current")
        if os.path.islink(current) or not os.path.exists(current):
            if os.path.islink(current):
                os.unlink(current)
            os.symlink(versions[-1], current)
        return versions[-1]

    def licensing(self):
        if self.done("licensing"):
            return
        self.log("Installing the Autodesk licensing service and Identity Manager")
        lic_installer = self.media_path("x86", "Licensing", "AdskLicensing-installer.exe")
        self.run_wine(lic_installer, "--mode", "unattended", "--unattendedmodeui", "none", ok=(0, 3010))

        lic_base = self.c("Program Files (x86)", "Common Files", "Autodesk Shared", "AdskLicensing")
        if not os.path.isdir(lic_base):
            raise SystemExit("error: the licensing service did not install")
        version = self.link_current(lic_base)
        with open(os.path.join(lic_base, "version.ini"), "w") as f:
            f.write(f"[General]\nversion={version}\n")

        # The licensing installer unpacks the Identity Manager bundle into %TEMP%;
        # its outer installer rolls itself back under Wine, the inner one works.
        idm_base = self.c("Program Files", "Autodesk", "AdskIdentityManager")
        if not os.path.isdir(idm_base) or not self.link_current(idm_base):
            inner = self.find_file(self.c("users"), "AdskIdentityManager-Installer.exe")
            if not inner:
                raise SystemExit("error: Identity Manager installer not found after the licensing install")
            self.run_wine(inner, "--mode", "unattended", ok=(0, 3010))
            if not self.link_current(idm_base):
                raise SystemExit("error: the Identity Manager did not install")
        self.mark("licensing")

    @staticmethod
    def find_file(top, name):
        for root, _, files in os.walk(top):
            if name in files:
                return os.path.join(root, name)
        return None

    def register_product(self):
        if self.done("register"):
            return
        self.log("Registering the product with the licensing service")
        helper = self.find_file(self.c("Program Files (x86)", "Common Files", "Autodesk Shared", "AdskLicensing", "Current"),
                                "AdskLicensingInstHelper.exe")
        if not helper:
            raise SystemExit("error: AdskLicensingInstHelper.exe not found")
        config = self.media_path("x64", "RVT", "RevitConfig.pit")
        r = self.release
        self.run_wine(helper, "register", "--prod_key", r["prod_key"], "--prod_ver", r["prod_ver"],
                      "--config_file", self.win_path(config), "--eula_locale", "US", "--lic_method", "USER")
        self.mark("register")

    def packages(self):
        pkgs = [self.media_path("x64", p) for p in CORE_PACKAGES]
        for lang in self.content:
            pkgs.append(self.media_path("x64", f"RCLE{lang}", f"RCLE{lang}.adix"))
        if self.materials:
            mat_dir = self.media_path("Content", "ADSKMaterials")
            for root, _, files in os.walk(mat_dir):
                pkgs += [os.path.join(root, f) for f in sorted(files) if f.endswith(".adix")]
        return pkgs

    def extract_adix(self, path, hives):
        with zipfile.ZipFile(path) as z:
            for info in z.infolist():
                name = info.filename
                if name == "Registry.dat":
                    # numbered so that they sort, and are applied, in package order
                    hive = os.path.join(hives, f"{len(os.listdir(hives)):05d}.dat")
                    with z.open(info) as src, open(hive, "wb") as dst:
                        shutil.copyfileobj(src, dst)
                    continue
                parts = name.split("/")
                if len(parts) < 3 or parts[0] != "VFS" or name.endswith("/"):
                    continue
                root = VFS_ROOTS.get(urllib.parse.unquote(parts[1]))
                if not root:
                    continue
                rel = [urllib.parse.unquote(p) for p in parts[2:]]
                # A part that decodes to a separator, "..", or an absolute path would
                # write outside the prefix: a damaged or doctored package.
                if any(not p or p in (".", "..") or "/" in p or "\\" in p or "\0" in p for p in rel):
                    raise SystemExit(f"error: {os.path.basename(path)}: unsafe path in the package: {name}")
                dest = os.path.normpath(os.path.join(self.drive_c, root, *rel))
                if os.path.commonpath([dest, os.path.normpath(self.drive_c)]) != os.path.normpath(self.drive_c):
                    raise SystemExit(f"error: {os.path.basename(path)}: path outside the prefix: {name}")
                if os.path.exists(dest + ".disabled"):
                    continue  # an add-in configuration() disabled stays disabled
                if os.path.exists(dest) and os.path.getsize(dest) == info.file_size and file_crc(dest) == info.CRC:
                    continue  # already in place (newer media can keep a file's size)
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                with z.open(info) as src, open(dest + ".part", "wb") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
                os.replace(dest + ".part", dest)

    def payload(self):
        # The marker names the packages it covers: other content languages, the
        # materials or newer media are installed on a later run. Each file that is
        # already in place with its size is skipped, so a repeated run is quick.
        pkgs = self.packages()
        key = hashlib.sha256("\n".join(f"{os.path.relpath(p, self.media)} {os.path.getsize(p)}"
                                       for p in pkgs).encode()).hexdigest()[:16]
        step = "payload-" + key
        if self.done(step):
            return
        import adix_registry_to_reg
        with tempfile.TemporaryDirectory() as tmp:
            hives = os.path.join(tmp, "hives")
            os.makedirs(hives)
            for pkg in pkgs:
                self.log(f"Extracting {os.path.relpath(pkg, self.media)}")
                self.extract_adix(pkg, hives)
            hive_files = sorted(os.path.join(hives, h) for h in os.listdir(hives))
            if hive_files:
                self.log(f"Applying {len(hive_files)} package registry hives")
                reg = os.path.join(tmp, "adix.reg")
                with open(reg, "w", encoding="utf-8") as f:
                    f.write(adix_registry_to_reg.convert(hive_files))
                self.run_wine("reg", "import", self.win_path(reg))
        self.mark(step)

    def write_ini(self, path, text, utf16=False):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        data = text.replace("\n", "\r\n")
        if utf16:
            with open(path, "wb") as f:
                f.write(b"\xff\xfe" + data.encode("utf-16-le"))
        else:
            with open(path, "w", newline="") as f:
                f.write(data)

    def configuration(self):
        if self.done("configuration"):
            return
        self.log("Writing product configuration")
        r = self.release
        app = self.c("Program Files", "Autodesk", r["app_dir"])
        data = self.c("ProgramData", "Autodesk", r["data_dir"])
        win_data = f"C:\\ProgramData\\Autodesk\\{r['data_dir']}"

        # Files the product MSI's custom action writes (License.ini is required: the
        # bootstrap aborts with "invalid ProductKey in *.ini file" without it).
        self.write_ini(os.path.join(app, "License.ini"),
                       "[Assignments]\nProductLineID=RVT\n"
                       f"MajorRelease={r['prod_ver'].split('.')[0]}\nSubRelease=0\nMinorRelease=0\n"
                       f"ReleaseType=F\nFeatureId=\nProductKey={r['prod_key']}\n"
                       f"DefaultProductKey={r['prod_key']}\nFeatureName={r['feature']}\n")
        self.write_ini(os.path.join(app, "Identity.ini"), f"[Folders]\nCommonAppData={win_data}\n")
        self.write_ini(os.path.join(data, "LicConfig.ini"), "[LicenseConfig]\nSerialNumber=000-00000000\nType=User\n")

        for addin in DISABLED_ADDINS:
            path = os.path.join(app, "AddIns", addin)
            if os.path.exists(path):
                os.replace(path, path + ".disabled")
        self.mark("configuration")

    def user_settings(self):
        """Seed the per-user Revit.ini with the content locations of the installed
        language packs; Revit adds everything else on first start."""
        r = self.release
        users = self.c("users")
        for user in os.listdir(users):
            roaming = os.path.join(users, user, "AppData", "Roaming")
            if user in ("Public",) or not os.path.isdir(roaming):
                continue
            ini = os.path.join(roaming, "Autodesk", "Revit", f"Autodesk {r['app_dir']}", "Revit.ini")
            if os.path.exists(ini):
                continue
            base = f"C:\\ProgramData\\Autodesk\\{r['data_dir']}"
            lang = "English"
            text = ("[DirectoriesENU]\n"
                    f"FamilyTemplatePath={base}\\Family Templates\\{lang}\\\n"
                    f"DataLibraryLocations=Library={base}\\Libraries\\{lang}\\\n"
                    f"DefaultTemplate=Multi-discipline={base}\\Templates\\{lang}\\Default-Multi-Discipline_Metric.rte\n"
                    "[Directories]\n"
                    f"IESFileLocation={base}\\IES\\\n"
                    f"LookupTableLocation={base}\\Lookup Tables\\\n"
                    f"ColorbooksLocation={base}\\Colorbooks\\\n")
            self.log(f"Writing default Revit.ini for {user}")
            self.write_ini(ini, text, utf16=True)

    def install(self):
        self.check_media()
        self.prerequisites()
        self.licensing()
        self.payload()
        self.register_product()
        self.configuration()
        self.user_settings()
        self.log("Revit files installed")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--media", required=True, help="extracted Autodesk Revit download")
    ap.add_argument("--prefix", required=True, help="Wine prefix")
    ap.add_argument("--wine", required=True, help="wine binary of the patched runtime")
    ap.add_argument("--release", default="2027", choices=sorted(RELEASES))
    ap.add_argument("--content", default="ENUM",
                    help="content packs, comma separated (ENUM = English metric, ENUI = English imperial, ...)")
    ap.add_argument("--no-materials", action="store_true", help="skip the 2.9 GB material library")
    Installer(ap.parse_args()).install()


if __name__ == "__main__":
    main()
