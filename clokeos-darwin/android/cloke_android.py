"""Android-Apps für cloke: F-Droid-Katalog, APK-Dateien, Laufzeit (docs/android-apps.md).

cloke lädt dieses Modul erst, wenn es um Android geht, und setzt C auf sich selbst (Laden, Cache, Meldungen).

Vertrauen: F-Droids entry.jar ist mit einem festen Schlüssel signiert (PIN) und nennt den Hash des Index, der Index nennt Hash und
Unterzeichner jeder APK; die Signatur der APK selbst wird immer geprüft. Eine installierte App wird nur durch eine desselben
Unterzeichners ersetzt.
"""
import fcntl
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import apkfile  # noqa: E402

C = None
REPO = os.environ.get("CLOKE_FDROID_REPO", "https://f-droid.org/repo")
# https://f-droid.org/docs/Release_Channels_and_Signing_Keys/
PIN = os.environ.get("CLOKE_FDROID_KEY", "43238d512c1e5eb2d6569f4a3afbf5523418b82e0a3ed1552770abb9a9c9ccab")
ROOT = os.environ.get("CLOKE_ANDROID_ROOT", "/TUX-android")
LIB = os.path.dirname(os.path.abspath(__file__))        # android-run, libclokeos-atl.so, probe.jar liegen daneben
APPS = os.environ.get("CLOKE_ANDROID_APPS", "/Applications")
MARK = "ClokeAndroidPackage"
PACKAGES = ["android-translation-layer", "mesa-dri-gallium", "mesa-gles", "mesa-egl", "mesa-vulkan-swrast", "alsa-plugins-pulse", "pulseaudio", "pulseaudio-utils",
            "gst-plugins-good", "font-roboto"]
SIZE_MB = 260        # Laden beim ersten Mal; auf der Platte rund 700 MB
ALPINE = "https://dl-cdn.alpinelinux.org/alpine/edge"


def arch():
    return "arm64-v8a" if C.ARCH in ("arm64", "aarch64") else "x86_64"


def tux():
    """Das passende tux: ART braucht Echtzeitsignale und auf arm64 Speicher unter 4 GiB (dort muss der Kern es auch zulassen)."""
    return shutil.which("tux-low")


# ---------------------------------------------------------------- Katalog
def _loc(d):
    if not isinstance(d, dict):
        return d or ""
    for k in ("en-US", "en", "en-GB"):
        if d.get(k):
            return d[k]
    return next(iter(d.values()), "")


def compact(index):
    """Aus dem Index (80 MB) das behalten, was Suche und Installation brauchen."""
    out = {}
    for pid, p in index["packages"].items():
        m = p["metadata"]
        vs = []
        for v in p["versions"].values():
            man = v["manifest"]
            if v.get("releaseChannels"):        # Beta
                continue
            if not v["file"]["name"].endswith(".apk") or not (man.get("signer") or {}).get("sha256"):
                continue
            vs.append({"code": man["versionCode"], "name": man.get("versionName", ""), "file": v["file"]["name"], "sha": v["file"]["sha256"],
                       "size": v["file"]["size"], "sdk": (man.get("usesSdk") or {}).get("minSdkVersion", 1), "abi": man.get("nativecode") or [],
                       "signer": sorted(man["signer"]["sha256"]), "anti": sorted(v.get("antiFeatures") or {})})
        pref = m.get("preferredSigner")
        if pref and any(pref in v["signer"] for v in vs):
            vs = [v for v in vs if pref in v["signer"]]
        vs.sort(key=lambda v: -v["code"])
        if not vs:
            continue
        ic = _loc(m.get("icon"))
        out[pid] = {"name": _loc(m.get("name")) or pid, "summary": _loc(m.get("summary")).strip(), "icon": [ic["name"], ic["sha256"]] if ic else None,
                    "versions": vs[:8]}
    return out


def _get(url, path, gz=False):
    # der Index ist unkomprimiert 80 MB groß; curl holt ihn gepackt, wenn es das kann
    if gz and shutil.which("curl"):
        if subprocess.call(["curl", "-fsSL", "--compressed", "-m", "600", "-o", path, url], stdin=subprocess.DEVNULL) == 0:
            return
    C.save_url(url, path, 600)


def index(fetch=True):
    """Der geprüfte Katalog {Paket: Angaben} oder None. Ohne fetch nur, was schon da ist."""
    data, ts = C.cache_read("fdroid-index")
    if data and data.get("pin") != PIN:
        data = None
    if not fetch or C.OFFLINE:
        if data and time.time() - ts > 14 * 86400:
            C.stale_note("F-Droid", ts)
        return data["apps"] if data else None
    if data and time.time() - ts < 86400:
        return data["apps"]
    os.makedirs(C.CACHE, exist_ok=True)
    jar, raw = (os.path.join(C.CACHE, f"fdroid-{n}.{os.getpid()}") for n in ("entry.jar", "index.json"))
    try:
        _get(REPO + "/entry.jar", jar)
        with zipfile.ZipFile(jar) as z:
            certs = apkfile.verify_jar(z, ["entry.json"])
            if [c.sha256 for c in certs] != [PIN]:
                raise apkfile.BadSignature("signed with an unknown key")
            entry = json.loads(z.read("entry.json"))
        if data and entry["timestamp"] < data["timestamp"]:
            raise apkfile.BadSignature("older than the catalog already seen")
        want = entry["index"]
        if data and data["sha"] == want["sha256"]:
            C.cache_write("fdroid-index", data)
            return data["apps"]
        C.note(f"loading the F-Droid catalog ({want.get('numPackages', '?')} apps, about 20 MB)")
        _get(REPO + want["name"], raw, gz=True)
        if C.sha256_file(raw) != want["sha256"]:
            raise apkfile.BadSignature("the catalog does not match its signed checksum")
        with open(raw, encoding="utf-8") as f:
            apps = compact(json.load(f))
        C.cache_write("fdroid-index", {"pin": PIN, "sha": want["sha256"], "timestamp": entry["timestamp"], "apps": apps})
        return apps
    except apkfile.BadSignature as e:
        raise RuntimeError(f"F-Droid: {e}; the catalog was not used") from e
    except (OSError, ValueError, KeyError, RuntimeError, zipfile.BadZipFile, subprocess.SubprocessError) as e:
        if data:
            C.stale_note("F-Droid", ts)
            return data["apps"]
        raise RuntimeError(f"F-Droid: catalog not available ({C.reason(e)})") from e
    finally:
        for p in (jar, raw):
            if os.path.exists(p):
                os.remove(p)


def pick(app):
    """Neueste Fassung für diesen Prozessor: mit passenden Bibliotheken oder ganz ohne."""
    return next((v for v in app["versions"] if not v["abi"] or arch() in v["abi"]), None)


def stale():
    """Katalog fehlt oder ist alt: mit Laufzeit nach einem Tag, ohne (niemand nutzt Android-Apps) nach einer Woche."""
    data, ts = C.cache_read("fdroid-index")
    return not data or data.get("pin") != PIN or time.time() - ts > (1 if installed() else 7) * 86400


def refresh():
    os.makedirs(C.CACHE, exist_ok=True)
    with open(os.path.join(C.CACHE, "fdroid.lock"), "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return          # lädt schon jemand
        if stale():
            index()


def search(q, explicit=False):
    """[(Paket, Name, Beschreibung, Fassung, Punkte, passt)]. Eine allgemeine Suche wartet nie auf den Katalog (20 MB): Sie nimmt, was
    da ist, und erneuert ihn im Hintergrund. Nur wer ausdrücklich nach F-Droid fragt, wartet."""
    if not explicit and not C.OFFLINE and stale():
        subprocess.Popen([sys.executable, C.__file__, "cache", "refresh"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    apps = index(fetch=explicit)
    out = []
    for pid, a in (apps or {}).items():
        s = 3 if pid.lower() == q.lower() else C.match_score(q, a["name"], pid.rsplit(".", 1)[-1])
        if s:
            v = pick(a)
            out.append((pid, a["name"], a["summary"], (v or a["versions"][0])["name"], s, bool(v)))
    return sorted(out, key=lambda r: (-r[4], len(r[1])))[:40]


# ---------------------------------------------------------------- Laufzeit
def installed():
    return os.path.exists(ROOT + "/usr/bin/android-translation-layer") and os.path.exists(ROOT + "/etc/clokeos-android.json")


def complete():
    """Laufzeit da und mit allen Paketen, die diese Fassung von cloke will (PACKAGES wächst mit ClokeOS-Updates)."""
    try:
        with open(ROOT + "/etc/clokeos-android.json") as f:
            return installed() and set(PACKAGES) <= set(json.load(f).get("want", [])) and not broken()
    except (OSError, ValueError):
        return False


def broken():
    """Fehlt eine Abhängigkeit? apk zählt die gewünschten Pakete auch dann als installiert, wenn eins, das sie brauchen, nicht
    ankam (etwa WebKit nach einem Netzfehler); ATL startet dann keine App. Der Probelauf rechnet nur und braucht kein Netz."""
    out = run_root(["/sbin/apk", "add", "--simulate", "--no-interactive"] + ([] if os.geteuid() == 0 else ["--usermode"]), shutil.which("tux"), timeout=120)[1]
    return "unable to select packages" in out or re.search(r"^\(\d+/\d+\) Installing", out, re.M) is not None


def clean_env():
    keep = {k: v for k, v in os.environ.items() if k in ("HOME", "USER", "LOGNAME", "TERM", "http_proxy", "https_proxy", "LANG")}
    return dict(keep, PATH="/usr/sbin:/usr/bin:/sbin:/bin")


def run_root(args, tool=None, timeout=None, quiet=True):
    """Befehl im Android-Baum; (Rückgabewert, Ausgabe)."""
    cmd = [tool or tux(), "-r", ROOT] + args
    try:
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if quiet else None, stderr=subprocess.STDOUT if quiet else None,
                           timeout=timeout, env=clean_env(), cwd="/")
        return r.returncode, (r.stdout or b"").decode(errors="replace")
    except subprocess.TimeoutExpired:
        return -1, "timed out"
    except OSError as e:
        return -1, e.strerror or str(e)


def probe():
    """(läuft, Begründung): führt die Schicht wirklich aus. Ohne Laufzeit wird geprüft, ob Kern und tux sie tragen können."""
    if not os.path.exists("/usr/bin/tux") and not os.environ.get("CLOKE_ANDROID_ROOT"):
        return False, "no Linux layer (tux)"
    t = tux()
    if not t:
        return False, "tux-low is missing (it carries Android's ART)"
    if not installed():
        rc, out = _probe_kernel(t)
        if rc != 0:
            return False, "this kernel does not let programs use memory below 4 GiB, which Android's ART needs on arm64" if arch() == "arm64-v8a" else out[-120:]
        if not writable():
            return False, f"the Android runtime is not installed and {ROOT} is not writable for you"
        return True, f"ready; the first app also loads the Android runtime (about {SIZE_MB} MB, 700 MB on disk)"
    if broken():
        return writable(), "the Android runtime is incomplete" + ("; installing an Android app loads the missing parts" if writable() else "")
    sync()
    rc, out = run_root(["/usr/bin/dalvikvm", "-Xnoimage-dex2oat", "-Xusejit:false", "-cp", "/usr/lib/clokeos/clokeos-probe.jar", "Probe"], timeout=180)
    if "clokeos-art-ok" in out:
        v = json.load(open(ROOT + "/etc/clokeos-android.json")).get("version", "")
        extra = "" if merge_api() else ", without ClokeOS's additions (made for another version)"
        return True, f"ART runs, Android Translation Layer {v}{extra}"
    last = [x for x in out.strip().splitlines() if x.strip()]
    return False, f"ART does not run (exit {rc}): {last[-1][:120] if last else 'no output'}"


def _probe_kernel(t):
    try:
        r = subprocess.run([t, "-r", "/TUX", "/bin/busybox", "true"], capture_output=True, timeout=30, stdin=subprocess.DEVNULL)
        return r.returncode, (r.stdout + r.stderr).decode(errors="replace").strip() or f"tux ended with {r.returncode}"
    except (OSError, subprocess.TimeoutExpired) as e:
        return -1, str(e)


def writable():
    return os.access(ROOT, os.W_OK) if os.path.isdir(ROOT) else os.access(os.path.dirname(ROOT) or "/", os.W_OK)


def _copy(src, dst, mode=0o644):
    """Nur schreiben, wenn sich etwas geändert hat, und nie in eine laufende Datei hinein."""
    try:
        with open(src, "rb") as a, open(dst, "rb") as b:
            if a.read() == b.read():
                return False
    except OSError:
        pass
    tmp = dst + f".neu{os.getpid()}"
    shutil.copyfile(src, tmp)
    os.chmod(tmp, mode)
    os.replace(tmp, dst)
    return True


API = "/usr/lib/java/dex/android_translation_layer/api-impl.jar"


def merge_api():
    """ClokeOS' Ergänzungen (clokeos-api.dex aus android/api: Aktionsleiste, Einstellungen, Dialoge ...) vor ATLs Klassen setzen: im
    Archiv steht dann unsere Datei als classes.dex und die von ATL als classes2.dex. True, wenn sie aktiv sind; False, wenn dieses
    ATL ein anderes ist als das, wofür sie gebaut wurden (dann bleibt alles, wie es ist)."""
    jar, ours = ROOT + API, os.path.join(LIB, "clokeos-api.dex")
    try:
        with open(ours, "rb") as f, open(ours + ".txt") as t:
            new, known = f.read(), t.read().split()
        with zipfile.ZipFile(jar) as z:
            names = z.namelist()
            merged = "clokeos-api" in names
            if merged and z.read("classes.dex") == new:
                return True
            atl = z.read("classes2.dex" if merged else "classes.dex")
            if hashlib.sha256(atl).hexdigest() not in known or (not merged and "classes2.dex" in names):
                return False
        tmp = jar + f".neu{os.getpid()}"
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("clokeos-api", "docs/android-apps.md\n")
            z.writestr("classes.dex", new)
            z.writestr("classes2.dex", atl)
        os.chmod(tmp, 0o644)
        os.replace(tmp, jar)
        return True
    except (OSError, KeyError, zipfile.BadZipFile):
        return False


def sync():
    """Teile aus dem Image in Laufzeit und App-Bundles bringen (nach einem ClokeOS-Update veraltet)."""
    try:
        d = ROOT + "/usr/lib/clokeos"
        os.makedirs(d, exist_ok=True)
        for n, mode in (("android-run", 0o755), ("libclokeos-atl.so", 0o755), ("clokeos-probe.jar", 0o644)):
            if os.path.exists(os.path.join(LIB, n)):
                _copy(os.path.join(LIB, n), os.path.join(d, n), mode)
        merge_api()
        for a in bundles().values():
            _copy(tux(), os.path.join(a["path"], "Contents/MacOS/androidapp"), 0o755)
    except OSError:
        pass        # gehört einem anderen Benutzer: der gleicht es selbst ab


def install_runtime():
    if complete():
        sync()
        return
    if not writable():
        raise C.NeedRoot(f"Installing the Android runtime into {ROOT} is not allowed for your user.")
    if C.OFFLINE:
        raise RuntimeError("the Android runtime is not installed yet and cloke is offline")
    st = os.statvfs(ROOT if os.path.isdir(ROOT) else "/")
    if st.f_bavail * st.f_frsize < 1200 << 20:
        raise RuntimeError("the Android runtime needs 1.2 GB of free disk space")
    T = os.environ.get("TUX_ROOT", "/TUX")
    os.makedirs(ROOT, exist_ok=True)
    with open(ROOT + "/.clokeos-lock", "w") as lock:       # zwei Installationen zugleich: die zweite wartet und findet alles fertig vor
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            C.note("another installation is loading the Android runtime, waiting for it")
            fcntl.flock(lock, fcntl.LOCK_EX)
        if not complete():
            _load_runtime(T)
    sync()


def _apk_add(packages):
    for _ in range(2):   # ein abgerissenes Paket holt der zweite Lauf nach
        rc, _out = run_root(["/sbin/apk", "add", "--no-interactive", "--no-cache", "--force-overwrite", "--initdb"] + ([] if os.geteuid() == 0 else ["--usermode"]) + packages,
                            shutil.which("tux"), quiet=False)
        # Ein Fehler allein (etwa ein Skript, das unter tux nichts tun kann) schadet nicht, wenn alle Pakete da sind
        if rc == 0 or run_root(["/sbin/apk", "info", "-e"] + packages, shutil.which("tux"))[0] == 0 and not broken():
            return
    raise RuntimeError(f"Alpine's package manager could not install the Android runtime (exit {rc}); run the command again to continue")


def _load_runtime(T):
    if installed():
        print("Adding new parts to the Android runtime")
    else:
        print(f"Installing the Android runtime (once, about {SIZE_MB} MB to load): Android Translation Layer and ART from Alpine Linux")
    for d in ("var/log", "var/cache/apk", "etc/apk", "etc/ssl/certs", "etc/gtk-4.0", "lib/apk/db", "tmp", "root", "dev", "proc", "sbin", "usr/lib", "bin"):
        os.makedirs(f"{ROOT}/{d}", exist_ok=True)
    # apk leiht sich zum Start seine Bibliotheken aus /TUX und installiert sich dann selbst neu
    # (apk selbst zuletzt: fehlt es, war der Anfang unvollständig und wird wiederholt)
    if not os.path.exists(ROOT + "/sbin/apk"):
        for sub in ("lib", "usr/lib"):
            for n in os.listdir(f"{T}/{sub}"):
                if re.match(r"(ld-musl-|libapk\.so|libcrypto\.so|libssl\.so|libz\.so|libzstd\.so)", n) and os.path.isfile(f"{T}/{sub}/{n}"):
                    shutil.copy(f"{T}/{sub}/{n}", f"{ROOT}/{sub}/{n}")
        shutil.copy(T + "/sbin/apk", ROOT + "/sbin/apk.neu")
        os.rename(ROOT + "/sbin/apk.neu", ROOT + "/sbin/apk")
    shutil.copytree(T + "/etc/apk/keys", ROOT + "/etc/apk/keys", dirs_exist_ok=True)
    for n in ("etc/resolv.conf", "etc/machine-id", "etc/gtk-4.0/settings.ini"):
        if os.path.exists(f"{T}/{n}"):
            shutil.copy(f"{T}/{n}", f"{ROOT}/{n}")
    ca = os.path.realpath(T + "/etc/ssl/certs/ca-certificates.crt")
    if os.path.exists(ca):
        shutil.copy(ca, ROOT + "/etc/ssl/certs/ca-certificates.crt")
        shutil.copy(ca, ROOT + "/etc/ssl/cert.pem")
    with open(ROOT + "/etc/apk/arch", "w") as f:
        f.write(("aarch64" if arch() == "arm64-v8a" else "x86_64") + "\n")
    with open(ROOT + "/etc/apk/repositories", "w") as f:
        f.write("".join(f"{ALPINE}/{r}\n" for r in ("main", "community", "testing")))
    for step in (["alpine-baselayout", "alpine-keys", "busybox", "musl-utils", "ca-certificates-bundle", "apk-tools"], PACKAGES):
        _apk_add(step)
    _finish()


def update_runtime():
    """Pakete der Laufzeit erneuern (cloke update); danach muss ART noch laufen."""
    if not installed():
        return 0
    if not writable():
        raise C.NeedRoot(f"Updating the Android runtime in {ROOT} is not allowed for your user.")
    with open(ROOT + "/.clokeos-lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        print("Updating the Android runtime")
        rc, _ = run_root(["/sbin/apk", "upgrade", "--no-interactive", "--no-cache"], shutil.which("tux"), quiet=False)
        if broken():
            _apk_add(PACKAGES)   # holt Fehlendes nach oder bricht mit einer Meldung ab
        _finish()
    ok, why = probe()
    if not ok:
        raise RuntimeError(f"after the update Android apps do not run any more: {why}")
    if rc != 0:
        raise RuntimeError(f"Alpine's package manager reported a problem with the Android runtime (exit {rc}); Android apps still run")
    return 0


def _finish():
    bwrap_shim()
    rc, out = run_root(["/sbin/apk", "list", "-I", "android-translation-layer", "art_standalone"], shutil.which("tux"))
    m = re.search(r"android-translation-layer-(\S+)", out)
    with open(ROOT + "/etc/clokeos-android.json", "w") as f:
        json.dump({"version": m.group(1) if m else "", "packages": out.split("\n")[:4], "want": PACKAGES, "time": int(time.time())}, f)


def bwrap_shim():
    """GTK lädt Bilder über bwrap; unter tux gibt es keine Namensräume, also dieselbe Hülle wie im normalen Linux-Baum (tux-app)."""
    import importlib.machinery
    import importlib.util
    path = shutil.which("tux-app")
    if not path:
        return
    old = os.environ.get("TUX_ROOT")
    os.environ["TUX_ROOT"] = ROOT
    try:
        ld = importlib.machinery.SourceFileLoader("tux_app", path)
        m = importlib.util.module_from_spec(importlib.util.spec_from_loader("tux_app", ld))
        ld.exec_module(m)
        m.bwrap_shim()
    finally:
        os.environ.pop("TUX_ROOT") if old is None else os.environ.__setitem__("TUX_ROOT", old)


# ---------------------------------------------------------------- Apps
def app_dirs():
    return [APPS, C.USER_APPS]


def bundles():
    """{Paket: Angaben} aller installierten Android-Apps."""
    out = {}
    for base in app_dirs():
        try:
            names = sorted(os.listdir(base))
        except OSError:
            continue
        for n in names:
            p = os.path.join(base, n)
            try:
                with open(os.path.join(p, "Contents/Info.plist"), "rb") as f:
                    i = plistlib.load(f)
            except Exception:  # noqa: BLE001 - fremde oder kaputte Bundles gehen uns nichts an
                continue
            if i.get(MARK):
                out.setdefault(i[MARK], {"path": p, "signer": i.get("ClokeAndroidSigner") or [], "code": i.get("ClokeAndroidVersionCode") or 0,
                                         "name": i.get("CFBundleDisplayName"), "source": i.get("ClokeAndroidSource")})
    return out


def _target(name, pid, old):
    if old:
        return old["path"]
    base = APPS if os.access(APPS, os.W_OK) else C.USER_APPS
    os.makedirs(base, exist_ok=True)
    name = re.sub(r"[/:\x00-\x1f]", "-", name).strip(". ")[:80] or pid
    p = os.path.join(base, name + ".app")
    return p if not os.path.exists(p) else os.path.join(base, f"{name} (Android).app")


def _png_size(b):
    return int.from_bytes(b[16:20], "big") if b and b[:8] == b"\x89PNG\r\n\x1a\n" else 0


def check(path, want=None):
    """Alles, was vor dem Installieren feststehen muss: (Schema, Unterzeichner, Angaben, installierte Fassung)."""
    try:
        scheme, signer = apkfile.verify_apk(path)
    except apkfile.BadSignature as e:
        raise RuntimeError(f"the APK signature is not valid: {e}; nothing was installed") from e
    try:
        info = apkfile.read_apk(path)
    except ValueError as e:
        raise RuntimeError(f"not a usable APK: {e}") from e
    pid = info["package"]
    if want and (pid != want["id"] or signer != want["signer"]):
        raise RuntimeError(f"the APK is not the one the catalog describes ({pid}, signer {signer[0][:12]}); nothing was installed")
    if not info["launchable"]:
        raise RuntimeError(f"{info['label']} has nothing to open (a plugin or service for other Android apps)")
    if info["abis"] and arch() not in info["abis"]:
        raise RuntimeError(f"{info['label']} only has native code for {', '.join(info['abis'])}; this system needs {arch()}")
    old = bundles().get(pid)
    if old:
        if old["signer"] != signer:
            raise RuntimeError(f"{pid} is installed with a different signing key ({old['path']}). Android would refuse this update, and so does cloke. "
                               "Remove the installed app first if you trust the new file.")
        if info["version_code"] < old["code"]:
            raise RuntimeError(f"a newer version of {info['label']} is already installed")
    return scheme, signer, info, old


def describe(path):
    """Angaben für die Rückfrage des App Stores (cloke info <datei.apk> --json)."""
    scheme, signer, info, old = check(path)
    note = ("Installs the same version again." if old["code"] == info["version_code"] else "Updates the installed app.") if old else \
        "Android apps run with your user's rights, without Android's permission system."
    if not installed():
        note += f" The first Android app also loads the Android runtime (about {SIZE_MB} MB)."
    icon = ""
    if _png_size(info["icon"]):
        icon = os.path.join(C.CACHE, "icons", info["package"] + ".png")
        os.makedirs(os.path.dirname(icon), exist_ok=True)
        with open(icon, "wb") as f:
            f.write(info["icon"])
    return {"id": info["package"], "name": info["label"], "icon": icon, "version": info["version"] or str(info["version_code"]), "signer": signer, "scheme": scheme, "note": note,
            "runtime": installed()}


def install_apk(path, want=None, icon=None, source="file"):
    """Geprüfte APK als App ablegen. want: erwartete Angaben aus dem Katalog. Gibt (Fassung, Pfad, Name, Paket) zurück."""
    scheme, signer, info, old = check(path, want)
    pid = info["package"]
    install_runtime()
    # das Laden der Laufzeit dauert Minuten: geprüft wird die Kopie, die wirklich installiert wird
    app = _target(info["label"], pid, old)
    if os.path.exists(app) and not old:
        raise RuntimeError(f"{app} already exists and is not this Android app")
    tmp = app + f".neu{os.getpid()}"
    res, macos = os.path.join(tmp, "Contents/Resources"), os.path.join(tmp, "Contents/MacOS")
    try:
        os.makedirs(res)
        os.makedirs(macos)
        # ATL benennt den Datenordner nach dem Dateinamen: mit dem Paketnamen bleiben die Daten über Updates erhalten
        apk = f"{pid}.apk"
        shutil.copyfile(path, os.path.join(res, apk))
        os.chmod(os.path.join(res, apk), 0o644)
        if check(os.path.join(res, apk), want)[:3] != (scheme, signer, info):
            raise RuntimeError("the APK changed during the installation; nothing was installed")
        shutil.copyfile(tux(), os.path.join(macos, "androidapp"))
        os.chmod(os.path.join(macos, "androidapp"), 0o755)
        args = ["-r", ROOT, "/usr/lib/clokeos/android-run", os.path.join(app, "Contents/Resources", apk), "--sdk-int", str(min(99, max(21, info["min_sdk"])))]
        if info["landscape"]:
            args += ["-w", "800", "-h", "480"]
        with open(os.path.join(res, "tux-command"), "w") as f:
            f.write("\n".join(args) + "\n")
        pl = {"CFBundleName": info["label"], "CFBundleDisplayName": info["label"], "CFBundleExecutable": "androidapp",
              "CFBundleIdentifier": "org.clokeos.android." + pid, "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0",
              "CFBundleShortVersionString": info["version"], "CFBundleVersion": str(info["version_code"]), MARK: pid,
              "ClokeAndroidSigner": signer, "ClokeAndroidVersionCode": info["version_code"], "ClokeAndroidSource": source}
        best = max((info["icon"], icon), key=_png_size)
        if _png_size(best):
            with open(os.path.join(res, "AppIcon.png"), "wb") as f:
                f.write(best)
            pl["CFBundleIconFile"] = "AppIcon.png"
        with open(os.path.join(tmp, "Contents/Info.plist"), "wb") as f:
            plistlib.dump(pl, f)
        if old:
            shutil.rmtree(app)
        os.rename(tmp, app)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"Signature {scheme} by {signer[0][:16]}... is valid")
    print(f"Installed {app}")
    return info["version"], app, info["label"], pid


def install_fdroid(pid):
    app = (index() or {}).get(pid)
    if not app:
        raise RuntimeError(f"'{pid}' is not in the F-Droid catalog")
    v = pick(app)
    if not v:
        abis = sorted({a for x in app["versions"] for a in x["abi"]})
        raise RuntimeError(f"{app['name']} only has native code for {', '.join(abis)}; this system needs {arch()}")
    if v["anti"]:
        print("F-Droid notes about this app: " + ", ".join(v["anti"]))
    path = C.download(REPO + v["file"], v["sha"], app["name"])
    icon = None
    if app["icon"]:
        try:
            with open(C.download(REPO + app["icon"][0], app["icon"][1], app["name"] + " icon"), "rb") as f:
                icon = f.read()
        except (OSError, RuntimeError):
            pass
    return install_apk(path, {"id": pid, "signer": v["signer"]}, icon, "fdroid")


def newer(pid):
    """Neuere Fassung im Katalog als die installierte, oder None."""
    app, have = (index() or {}).get(pid), bundles().get(pid)
    v = pick(app) if app else None
    return v if v and have and v["code"] > have["code"] else None


def remove(row):
    b = bundles().get(row["id"])
    if not b:
        C.note(f"{row['name']} is already gone")
        return 0
    if not os.access(os.path.dirname(b["path"]), os.W_OK):
        raise C.NeedRoot(f"Removing {b['path']} is not allowed for your user.")
    shutil.rmtree(b["path"])
    print(f"Removed {b['path']}")
    data = os.path.join(C.HOME, ".local/share/android_translation_layer", row["id"] + ".apk_")
    if os.path.isdir(data):
        print(f"Its data stays in {data}")
    return 0
