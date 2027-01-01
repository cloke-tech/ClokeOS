#!/usr/bin/env python3
"""Tests for overlay-desktop/usr/bin/cloke without any real package manager."""
import importlib.machinery
import importlib.util
import hashlib
import io
import json
import os
import sys
import tarfile
import tempfile
import unittest
from unittest import mock

path = os.path.join(os.path.dirname(__file__), "..", "overlay-desktop", "usr", "bin", "cloke")
loader = importlib.machinery.SourceFileLoader("cloke", path)
cloke = importlib.util.module_from_spec(importlib.util.spec_from_loader("cloke", loader))
loader.exec_module(cloke)


class Cloke(unittest.TestCase):
    def setUp(self):
        self.p = [mock.patch.object(cloke, "HOST", "macos"), mock.patch.object(cloke, "have", lambda b: b == "brew"),
                  mock.patch.object(cloke, "appimage_feed", lambda: []),
                  mock.patch.object(cloke, "layer_available", lambda l: False),
                  mock.patch.object(cloke, "OS_ORDER", ["macos", "linux", "windows"]),
                  # alle Schichten laufen (die Proben von cloke doctor gehören nicht in diese Tests)
                  mock.patch.object(cloke, "_CAPS", {k: {"ok": True, "why": ""} for k in cloke.CAPS})]
        for x in self.p:
            x.start()
        self.addCleanup(lambda: [x.stop() for x in self.p])

    def test_steam_lists_all_oses_and_recommends_windows_client(self):
        # Steam: der Windows-Client über Raven (wie CrossOver auf dem Mac), siehe BEST in cloke
        with mock.patch.object(cloke, "run", lambda *a, **k: "steam\n" if "--cask" in a[0] else ""):
            picks = cloke.find("steam")
        self.assertEqual([p.label() for p in picks], ["Steam-macOS (brew, cask)", "Steam-Linux (dnf)", "Steam-Linux (flatpak)",
                                                      "Steam-Windows (winget)", "Steam-Windows (choco)"])
        self.assertEqual(cloke.recommended(picks), 3)

    def test_window_programs_bring_bus_and_xwayland(self):
        """Ein frisches System hat keinen Sitzungsbus: ohne ihn stehen GTK-Menüs im Fenster statt in der ClokeOS-Leiste."""
        with tempfile.TemporaryDirectory() as root:
            def put(f):
                os.makedirs(os.path.dirname(root + f), exist_ok=True); open(root + f, "w").close()
            self.assertEqual(cloke.linux_desktop_missing(root), [])        # Programm fürs Terminal
            put("/usr/lib/libwayland-client.so.0")
            self.assertEqual(cloke.linux_desktop_missing(root), ["dbus"])
            put("/usr/lib/libX11.so.6")
            self.assertEqual(cloke.linux_desktop_missing(root), [*cloke.X11_BRIDGE, "dbus"])
            for f in [*cloke.X11_BRIDGE.values(), "/usr/bin/dbus-daemon"]:
                put(f)
            self.assertEqual(cloke.linux_desktop_missing(root), [])
            put("/usr/share/icons/hicolor/scalable/apps/spiel.svg")        # Symbol nur als SVG
            self.assertEqual(cloke.linux_desktop_missing(root), ["rsvg-convert"])
            put("/usr/bin/rsvg-convert")
            put("/usr/lib/libSDL2-2.0.so.0")                               # SDL lädt libpulse erst zur Laufzeit
            self.assertEqual(cloke.linux_desktop_missing(root), ["pulseaudio", "pulseaudio-utils"])
            put("/usr/lib/libasound.so.2")
            self.assertEqual(cloke.linux_desktop_missing(root), list(cloke.LINUX_SOUND))
            for f in cloke.LINUX_SOUND.values():
                put(f)
            self.assertEqual(cloke.linux_desktop_missing(root), [])

    def test_linux_gpu_packages(self):
        with tempfile.TemporaryDirectory() as root:
            def put(f, text=""):
                os.makedirs(os.path.dirname(root + f), exist_ok=True)
                open(root + f, "w").write(text)
            intel, vm = [(0x8086, 0x1916)], [(0x1af4, 0x1050)]
            self.assertEqual(cloke.linux_gpu_missing(root, intel), [])                      # nichts mit Grafik
            put("/usr/lib/libEGL.so.1")
            self.assertEqual(cloke.linux_gpu_missing(root, []), ["mesa-dri-gallium"])       # auch ohne Karte: llvmpipe
            put("/usr/lib/dri/iris_dri.so")
            put("/usr/lib/libvulkan.so.1")
            self.assertEqual(cloke.linux_gpu_missing(root, intel), ["mesa-vulkan-intel", "mesa-vulkan-swrast"])
            put("/usr/share/vulkan/icd.d/intel_icd.x86_64.json")
            put("/usr/share/vulkan/icd.d/lvp_icd.x86_64.json")
            self.assertEqual(cloke.linux_gpu_missing(root, intel), [])
            got = cloke.linux_gpu_missing(root, vm)                                          # virgl: alles aus Alpine 3.23
            self.assertTrue(got and all(p.endswith("@virgl") for p in got))
            self.assertIn("mesa-vulkan-swrast@virgl", got)
            put("/etc/apk/repositories", "https://dl-cdn.alpinelinux.org/alpine/v3.24/main\nhttps://dl-cdn.alpinelinux.org/alpine/v3.24/community\n")
            self.assertIn("@virgl https://dl-cdn.alpinelinux.org/alpine/v3.23/main", cloke.linux_gpu_repo(root)[2])
            put("/etc/apk/repositories", "@virgl https://dl-cdn.alpinelinux.org/alpine/v3.23/main\n")
            self.assertEqual(cloke.linux_gpu_repo(root), [])
            put("/usr/lib/libgallium-25.2.7.so")
            self.assertEqual(cloke.linux_gpu_missing(root, vm), [])

    def test_caps_only_probe_what_is_needed(self):
        """Ein Linux-Paket wartet nicht auf Ravens Selbsttest; 'doctor' (force) prüft alles."""
        asked = []
        def fake(group):
            def f():
                asked.append(group)
                return {k: (True, "") for k in cloke.CAPS if k == group or k.startswith(group + "-")}
            return f
        fakes = {"_probe_" + g.replace("-", "_"): fake(g) for g in cloke.CAP_GROUPS}
        with mock.patch.multiple(cloke, _CAPS=None, cache_read=lambda k: (None, 0), cache_write=lambda k, d: None, **fakes):
            self.assertTrue(cloke.caps()["linux-x11"]["ok"])
            self.assertTrue(cloke.caps().get("linux", {}).get("ok"))
            self.assertEqual(asked, ["linux"])
            self.assertEqual(set(cloke.caps(force=True)), set(cloke.CAPS))
            self.assertEqual(asked, ["linux", *cloke.CAP_GROUPS])

    def test_steam_falls_back_when_raven_does_not_run(self):
        caps = {k: {"ok": True, "why": ""} for k in cloke.CAPS}
        caps["windows"] = {"ok": False, "why": "Raven is not installed"}
        caps["linux-i386"] = {"ok": False, "why": "no 32-bit loader"}
        with mock.patch.object(cloke, "_CAPS", caps), mock.patch.object(cloke, "run", lambda *a, **k: "steam\n" if "--cask" in a[0] else ""):
            picks = cloke.find("steam")
            rec = picks[cloke.recommended(picks)]
            self.assertEqual((rec.os, rec.backend), ("macos", "brew"))   # nur der Mac-Client hat alles, was er braucht
            self.assertIn("Windows programs (Raven)", [p for p in picks if p.backend == "winget"][0].as_dict()["missing"])
        caps["mac-metal"] = {"ok": False, "why": "no Metal"}
        with mock.patch.object(cloke, "_CAPS", caps), mock.patch.object(cloke, "run", lambda *a, **k: "steam\n" if "--cask" in a[0] else ""):
            picks = cloke.find("steam")
            # nichts läuft: dann die feste beste Wahl (Windows), die Oberfläche zeigt, was fehlt
            self.assertEqual(picks[cloke.recommended(picks)].backend, "winget")

    def test_vlc_still_prefers_linux(self):
        with mock.patch.object(cloke, "run", lambda *a, **k: ""):
            picks = cloke.find("vlc")
        self.assertEqual(picks[cloke.recommended(picks)].os, "linux")

    def test_formula_beats_everything(self):
        with mock.patch.object(cloke, "run", lambda *a, **k: "git\n" if "--formula" in a[0] else ""):
            picks = cloke.find("git")
        self.assertEqual(picks[cloke.recommended(picks)].label(), "Git-macOS (brew)")

    def test_unknown_program_only_live_hits(self):
        with mock.patch.object(cloke, "run", lambda *a, **k: "figlet\nfiglet-fonts\n" if "--formula" in a[0] else ""):
            picks = cloke.find("figlet")
        self.assertEqual([p.id for p in picks], ["figlet"])

    def test_winget_table_parser(self):
        out = "Name  Id          Version Source\n-----------------------------\nSteam Valve.Steam 1.0   winget\n"
        with mock.patch.object(cloke, "run", lambda *a, **k: out):
            pk = cloke.search_winget("steam")
        self.assertEqual((pk[0].id, pk[0].version), ("Valve.Steam", "1.0"))

    def test_dnf_and_flatpak_parsers(self):
        with mock.patch.object(cloke, "run", lambda *a, **k: "steam.x86_64 : Valve client\nsteam-devices.noarch : udev\n"):
            self.assertEqual(cloke.search_dnf("steam")[0].id, "steam")
        with mock.patch.object(cloke, "run", lambda *a, **k: "com.valvesoftware.Steam\tSteam\tclient\n"):
            self.assertEqual(cloke.search_flatpak("steam")[0].id, "com.valvesoftware.Steam")

    def test_missing_layer_is_reported_not_run(self):
        pk = cloke.Pkg("dnf", "steam", "steam")
        with mock.patch.object(cloke.subprocess, "call") as call:
            self.assertEqual(cloke.do_install(pk)[0], 2)
            call.assert_not_called()


def make_tgz(path, files):
    with tarfile.open(path, "w:gz") as t:
        for name, data in files.items():
            ti = tarfile.TarInfo(name)
            ti.size = len(data)
            t.addfile(ti, io.BytesIO(data))


class Repo(unittest.TestCase):
    """App repository, cache and scopes against a local index (no network, no real HOME)."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(lambda: __import__("shutil").rmtree(self.tmp, ignore_errors=True))
        self.tgz = os.path.join(self.tmp, "dillo.tgz")
        make_tgz(self.tgz, {"Applications/Dillo.app/Contents/Info.plist": b"x"})
        sha = hashlib.sha256(open(self.tgz, "rb").read()).hexdigest()
        self.index = os.path.join(self.tmp, "index.json")
        entry = lambda i, n, cat, path, sha_: {"id": i, "name": n, "name_de": n, "path": path, "category": cat, "version": "2.8",
                                               "package": {"url": "file://" + self.tgz, "sha256": sha_, "size": 1}, "recommends": []}
        json.dump({"apps": [entry("org.dillo.dillo", "Dillo", "addon", "/Applications/Dillo.app", sha),
                            entry("com.clokeos.rechner", "Calculator", "system", "/System/Applications/Calculator.app", sha),
                            entry("org.bad.bad", "Bad", "addon", "/Applications/Bad.app", "0" * 64)],
                   "packages": []}, open(self.index, "w"))
        self.p = [mock.patch.object(cloke, "HOST", "macos"), mock.patch.object(cloke, "APPS_INDEX", self.index),
                  mock.patch.object(cloke, "CACHE", os.path.join(self.tmp, "cache")),
                  mock.patch.object(cloke, "USER_APPS", os.path.join(self.tmp, "Applications")),
                  mock.patch.object(cloke, "STATE", os.path.join(self.tmp, "state.json")),
                  mock.patch.object(cloke, "SYSTEM_STATE", os.path.join(self.tmp, "sys.json")),
                  mock.patch.object(cloke, "SCOPE", "user"), mock.patch.object(cloke, "OFFLINE", False),
                  mock.patch.object(cloke, "have", lambda b: b == "apps")]
        for x in self.p:
            x.start()
        self.addCleanup(lambda: [x.stop() for x in self.p])

    def test_search_finds_app_by_name_and_id(self):
        self.assertEqual([p.id for p in cloke.search_apps("dillo")], ["org.dillo.dillo"])
        self.assertEqual([p.id for p in cloke.search_apps("rechner")], ["com.clokeos.rechner"])

    def test_user_install_goes_to_home_applications_and_is_cached(self):
        pk = cloke.search_apps("dillo")[0]
        v, path = cloke.apps_install(pk)
        self.assertEqual((v, path), ("2.8", os.path.join(self.tmp, "Applications", "Dillo.app")))
        self.assertTrue(os.path.exists(os.path.join(path, "Contents", "Info.plist")))
        # zweite Installation ohne Netz: das Paket kommt aus dem Cache
        os.remove(self.tgz)
        with mock.patch.object(cloke, "OFFLINE", True):
            v, path = cloke.apps_install(pk)
        self.assertTrue(os.path.isdir(path))

    def test_system_app_refused_for_user_scope(self):
        pk = cloke.search_apps("rechner")[0]
        with self.assertRaises(RuntimeError) as cm:
            cloke.apps_install(pk)
        self.assertIn("--system", str(cm.exception))

    def test_bad_checksum_installs_nothing(self):
        pk = cloke.search_apps("bad")[0]
        with self.assertRaises(RuntimeError) as cm:
            cloke.apps_install(pk)
        self.assertIn("checksum", str(cm.exception))
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "Applications", "Bad.app")))

    def test_offline_search_uses_cached_index(self):
        cloke.search_apps("dillo")
        os.remove(self.index)
        with mock.patch.object(cloke, "OFFLINE", True):
            self.assertEqual(len(cloke.search_apps("dillo")), 1)

    def test_missing_index_without_cache_is_an_error_not_a_crash(self):
        os.remove(self.index)
        self.assertEqual(cloke.search_apps("dillo"), [])

    def test_state_record_forget_and_remove(self):
        pk = cloke.search_apps("dillo")[0]
        v, path = cloke.apps_install(pk)
        cloke.record({"name": "dillo", "backend": "apps", "id": pk.id, "os": "macos", "version": v, "scope": "user", "path": path})
        self.assertEqual(len(cloke.all_state()), 1)
        ns = type("A", (), {"name": "dillo"})
        self.assertEqual(cloke.cmd_remove(ns), 0)
        self.assertFalse(os.path.exists(path))
        self.assertEqual(cloke.all_state(), [])

    def test_remove_refuses_foreign_paths(self):
        self.assertEqual(cloke.apps_remove({"path": "/etc"}), 1)

    def test_apk_parser(self):
        with mock.patch.object(cloke, "layer_command", lambda l: ["tux"]), \
             mock.patch.object(cloke, "run", lambda *a, **k: "figlet-2.2.5-r3 - Program for letters\nfiglet-doc-2.2.5-r3 - docs\n"):
            r = cloke.search_apk("figlet")
        self.assertEqual((r[0].id, r[0].version, r[0].score), ("figlet", "2.2.5-r3", 3))

    def test_elevate_without_sudo_says_so(self):
        with mock.patch.object(cloke.os, "geteuid", lambda: 501), mock.patch.object(cloke.shutil, "which", lambda c: None):
            with self.assertRaises(cloke.NeedRoot) as cm:
                cloke.elevate(["apk"], "Installing Linux packages")
        self.assertIn("no sudo", str(cm.exception))

    def ios_module(self, tmp):
        """cloke_ios mit eigenem Ordner; das Netz ist ein Wörterbuch Adresse -> Inhalt."""
        spec = importlib.util.spec_from_file_location("cloke_ios", os.path.join(os.path.dirname(__file__), "..", "ios", "store", "cloke_ios.py"))
        m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
        m.C, m.BUILTIN, self.net = cloke, [("Eins", "https://eins.example/a.json")], {}
        for x in (mock.patch.object(cloke, "DATA", tmp + "/d"), mock.patch.object(cloke, "CACHE", tmp + "/c"), mock.patch.object(cloke, "_IOS", m),
                  mock.patch.object(cloke, "STATE", tmp + "/d/installed.json"), mock.patch.object(cloke, "SYSTEM_STATE", tmp + "/none"),
                  mock.patch.object(cloke, "fetch_url", lambda u, timeout=0: json.dumps(self.net[u]).encode())):
            x.start()
            self.addCleanup(x.stop)
        return m

    @staticmethod
    def ios_app(pid, name, url="https://eins.example/x.ipa", **k):
        return {"name": name, "bundleIdentifier": pid, "versions": [{"version": "1.2", "downloadURL": url, **k}]}

    def test_ios_source_rows(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = self.ios_module(tmp)
            self.net["https://eins.example/a.json"] = {"name": "Eins", "apps": [
                self.ios_app("org.a", "Alpha\x1b[31m"), self.ios_app("org.b", "Bezahlt", "https://www.patreon.com/file?h=1"),
                self.ios_app("org.c", "Unsicher", "http://eins.example/c.ipa"), self.ios_app("../böse", "Pfad"), "kein Objekt"]}
            self.assertEqual([(a["id"], a["name"], a["version"]) for a in m.apps()], [("org.a", "Alpha [31m", "1.2")])

    def test_ios_sources_add_and_remove(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = self.ios_module(tmp)
            self.net = {"https://eins.example/a.json": {"name": "Eins", "apps": []}, "https://zwei.example/b": {"name": "Zwei", "apps": []},
                        "https://falsch.example/": ["nein"]}
            self.assertEqual(m.add("zwei.example/b"), ("Zwei", 0))
            for bad in ("http://zwei.example/c", "https://zwei.example/b", "https://falsch.example/", "https://fehlt.example/"):
                with self.assertRaises(RuntimeError):
                    m.add(bad)
            m.remove("Eins")
            self.assertEqual([s["name"] for s in m.sources()], ["Zwei"])
            m.add("https://eins.example/a.json")
            m.remove("https://zwei.example/b")
            self.assertEqual([s["name"] for s in m.sources()], ["Eins"])

    def test_ios_install_checks_what_was_announced(self):
        import plistlib
        import zipfile
        with tempfile.TemporaryDirectory() as tmp:
            m = self.ios_module(tmp)
            self.net["https://eins.example/a.json"] = {"name": "Eins", "apps": [self.ios_app("org.a", "Alpha"), self.ios_app("org.falsch", "Falsch")]}

            def download(url, sha, label):
                with zipfile.ZipFile(tmp + "/x.ipa", "w") as z:
                    z.writestr("Payload/A.app/Info.plist", plistlib.dumps({"CFBundleIdentifier": "org.a"}))
                return tmp + "/x.ipa"
            tool = mock.Mock(return_value=("/Applications/Alpha.app", {"CFBundleName": "Alpha", "CFBundleShortVersionString": "1.2"}))
            with mock.patch.object(cloke, "download", download), mock.patch.object(cloke, "run_ipa_tool", tool):
                self.assertEqual(cloke.do_install(cloke.Pkg("altstore", "org.falsch", "Falsch"))[0], 1)
                tool.assert_not_called()
                self.assertEqual(cloke.do_install(cloke.Pkg("altstore", "org.a", "Alpha")), (0, "1.2", "/Applications/Alpha.app"))
            self.assertFalse(os.path.exists(tmp + "/x.ipa"))
            row = cloke.load_state()[0]
            self.assertEqual((row["backend"], row["os"], row["source"]), ("altstore", "ios", "https://eins.example/a.json"))
            self.assertIsNone(m.newer(row))
            self.net["https://eins.example/a.json"]["apps"][0]["versions"][0]["version"] = "1.10"
            with mock.patch.object(m, "TTL", 0):
                m._load.__defaults__ = (0,)
                self.assertEqual(m.newer(row)["version"], "1.10")

    def test_version_order(self):
        self.assertGreater(cloke.vkey("2.10"), cloke.vkey("2.9"))


if __name__ == "__main__":
    unittest.main()
