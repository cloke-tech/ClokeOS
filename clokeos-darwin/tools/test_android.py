#!/usr/bin/env python3
"""Tests für das Android-Backend von cloke: Signaturen, F-Droid-Katalog und Installation, mit einem nachgebauten F-Droid-Verzeichnis.
Braucht openssl; die Laufzeit (ART) wird hier nicht ausgeführt."""
import re
import base64
import contextlib
import hashlib
import importlib.machinery
import importlib.util
import io
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import zipfile
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
ANDROID = os.path.join(HERE, "..", "android")
sys.dont_write_bytecode = True
os.environ["CLOKE_ANDROID_LIB"] = ANDROID
loader = importlib.machinery.SourceFileLoader("cloke", os.path.join(HERE, "..", "overlay-desktop", "usr", "bin", "cloke"))
cloke = importlib.util.module_from_spec(importlib.util.spec_from_loader("cloke", loader))
sys.modules["cloke"] = cloke
loader.exec_module(cloke)
sys.path.insert(0, ANDROID)
import apkfile  # noqa: E402
import cloke_android as A  # noqa: E402

KEYS = tempfile.mkdtemp(prefix="cloke-android-keys")
unittest.addModuleCleanup(shutil.rmtree, KEYS, True)


def ssl(*a, data=None):
    return subprocess.run(["openssl", *a], input=data, capture_output=True, check=True).stdout


class Key:
    def __init__(self, name, *alg):
        self.key, self.pem = (os.path.join(KEYS, name + x) for x in (".key", ".pem"))
        ssl("req", "-x509", "-nodes", "-newkey", *alg, "-keyout", self.key, "-out", self.pem, "-days", "3650", "-subj", "/CN=" + name)
        self.cert = ssl("x509", "-in", self.pem, "-outform", "DER")
        self.spki = ssl("pkey", "-in", self.key, "-pubout", "-outform", "DER")
        self.fp = hashlib.sha256(self.cert).hexdigest()

    def sign(self, data, pss=False):
        opt = ["-sigopt", "rsa_padding_mode:pss", "-sigopt", "rsa_pss_saltlen:32"] if pss else []
        return ssl("dgst", "-sha256", "-sign", self.key, *opt, data=data)

    def cms(self, data, attrs=False):
        return ssl("cms", "-sign", "-binary", "-md", "sha256", "-signer", self.pem, "-inkey", self.key, "-outform", "DER", *([] if attrs else ["-noattr"]), data=data)


REPO, DEV, EVIL = Key("repo", "rsa:2048"), Key("dev", "rsa:2048"), Key("evil", "rsa:2048")
EC = Key("ec", "ec", "-pkeyopt", "ec_paramgen_curve:P-256")


# ---------------------------------------------------------------- Bausteine
def axml(pid, code, name, label="Test", launcher=True, sdk=21, orient=None):
    ids = [0x01010001, 0x01010003, 0x0101021B, 0x0101021C, 0x0101020C, 0x0101001E]
    strs = ["label", "name", "versionCode", "versionName", "minSdkVersion", "screenOrientation"]

    def s(x):
        if x not in strs[6:]:
            strs.append(x)
        return strs.index(x, 6)
    body = b""

    def start(el, **at):
        nonlocal body
        e, rows = s(el), b""
        for k, v in at.items():
            key = {"label": 0, "name": 1, "code": 2, "ver": 3, "sdk": 4, "orient": 5}.get(k)
            key = s(k) if key is None else key
            raw, t, d = (s(v), 3, s(v)) if isinstance(v, str) else (0xFFFFFFFF, 0x10, v)
            rows += struct.pack("<IIIHBBI", 0xFFFFFFFF, key, raw, 8, 0, t, d)
        body += struct.pack("<HHIII", 0x102, 16, 36 + len(rows), 1, 0xFFFFFFFF) + struct.pack("<IIHHHHHH", 0xFFFFFFFF, e, 20, 20, len(at), 0, 0, 0) + rows

    def end(el):
        nonlocal body
        body += struct.pack("<HHIIIII", 0x103, 16, 24, 1, 0xFFFFFFFF, 0xFFFFFFFF, s(el))
    start("manifest", package=pid, code=code, ver=name)
    start("uses-sdk", sdk=sdk)
    end("uses-sdk")
    start("application", label=label)
    start("activity", name="A", **({} if orient is None else {"orient": orient}))
    if launcher:
        start("category", name="android.intent.category.LAUNCHER")
        end("category")
    for x in ("activity", "application", "manifest"):
        end(x)
    data, offs = b"", []
    for x in strs:
        offs.append(len(data))
        u = x.encode("utf-16-le")
        data += struct.pack("<H", len(x)) + u + b"\0\0"
    data += b"\0" * (-len(data) % 4)
    pool = struct.pack("<HHIIIIII", 1, 28, 28 + 4 * len(strs) + len(data), len(strs), 0, 0, 28 + 4 * len(strs), 0) + struct.pack(f"<{len(strs)}I", *offs) + data
    rmap = struct.pack("<HHI", 0x180, 8, 8 + 24) + struct.pack("<6I", *ids)
    return struct.pack("<HHI", 3, 8, 8 + len(pool) + len(rmap) + len(body)) + pool + rmap + body


def apk(pid="org.test.app", code=1, name="1.0", libs=(), **kw):
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("AndroidManifest.xml", axml(pid, code, name, **kw))
        z.writestr("classes.dex", os.urandom(1500) * 900)          # über 1 MiB: mehrere Stücke im Hash
        for a in libs:
            z.writestr(f"lib/{a}/libx.so", b"x")
    return b.getvalue()


def lp(*parts):
    return b"".join(struct.pack("<I", len(p)) + p for p in parts)


def sign_v2(raw, key, alg=0x0103, block=0x7109871A, cert_key=None, attrs=b""):
    ck = cert_key or key
    eocd = raw.rfind(b"PK\5\6")
    cd = struct.unpack_from("<I", raw, eocd + 16)[0]
    f = io.BytesIO(raw)
    dig = apkfile.content_digest(f, "sha256", cd, cd, eocd)
    rng = struct.pack("<II", 24, 0x7FFFFFFF) if block == apkfile.V3 else b""
    signed = lp(lp(struct.pack("<I", alg) + lp(dig)), lp(ck.cert)) + rng + lp(attrs)
    sig = key.sign(signed, pss=alg == 0x0101)
    signer = lp(signed) + rng + lp(lp(struct.pack("<I", alg) + lp(sig)), key.spki)
    val = lp(lp(signer))
    pair = struct.pack("<QI", len(val) + 4, block) + val
    n = len(pair) + 24
    blk = struct.pack("<Q", n) + pair + struct.pack("<Q", n) + b"APK Sig Block 42"
    end = bytearray(raw[eocd:])
    struct.pack_into("<I", end, 16, cd + len(blk))
    return raw[:cd] + blk + raw[cd:eocd] + bytes(end)


def sign_jar(raw, key, attrs=False, change=None, extra=b""):
    src = zipfile.ZipFile(io.BytesIO(raw))
    d64 = lambda x: base64.b64encode(hashlib.sha256(x).digest())
    mf = b"Manifest-Version: 1.0\r\n\r\n" + b"".join(b"Name: " + n.encode() + b"\r\nSHA-256-Digest: " + d64(src.read(n)) + b"\r\n\r\n" for n in src.namelist())
    sf = b"Signature-Version: 1.0\r\nSHA-256-Digest-Manifest: " + d64(mf) + b"\r\n" + extra + b"\r\n"
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for n in src.namelist():
            z.writestr(n, (change or {}).get(n, src.read(n)))
        for n in set(change or {}) - set(src.namelist()):
            z.writestr(n, change[n])
        z.writestr("META-INF/MANIFEST.MF", mf)
        z.writestr("META-INF/T.SF", sf)
        z.writestr("META-INF/T.RSA", key.cms(sf, attrs))
    return out.getvalue()


class Signatures(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.d)

    def check(self, data):
        p = os.path.join(self.d, "x.apk")
        with open(p, "wb") as f:
            f.write(data)
        return apkfile.verify_apk(p)

    def bad(self, data, text=""):
        with self.assertRaises(apkfile.BadSignature) as e:
            self.check(data)
        self.assertIn(text, str(e.exception))

    def test_all_schemes_and_key_types(self):
        for key, alg in ((DEV, 0x0103), (DEV, 0x0101), (EC, 0x0201)):
            for block, name in ((apkfile.V2, "v2"), (apkfile.V3, "v3")):
                self.assertEqual(self.check(sign_v2(apk(), key, alg, block)), (name, [key.fp]))
        for attrs in (False, True):
            self.assertEqual(self.check(sign_jar(apk(), DEV, attrs)), ("v1", [DEV.fp]))

    def test_every_changed_byte_region_is_noticed(self):
        good = sign_v2(apk(), DEV)
        cd = struct.unpack_from("<I", good, good.rfind(b"PK\5\6") + 16)[0]
        for pos in (60, len(good) // 2, cd + 30, len(good) - 4):     # Inhalt, zweites Stück, Zentralverzeichnis, Endeintrag
            b = bytearray(good)
            b[pos] ^= 1
            with self.assertRaises(apkfile.BadSignature, msg=str(pos)):
                self.check(bytes(b))
        for key, alg in ((DEV, 0x0103), (DEV, 0x0101), (EC, 0x0201)):
            g = sign_v2(apk(), key, alg)
            i = g.find(key.cert)
            self.bad(g[:i - 60] + bytes([g[i - 60] ^ 1]) + g[i - 59:])   # im signierten Teil des Blocks

    def test_foreign_certificate_in_block(self):
        self.bad(sign_v2(apk(), EVIL, cert_key=DEV), "public key and certificate differ")

    def test_unsigned_and_stripped(self):
        self.bad(apk(), "not signed")
        self.bad(sign_jar(apk(), DEV, extra=b"X-Android-APK-Signed: 2\r\n"), "v2/v3 signature")

    def test_stripped_v3_is_noticed_in_v2(self):
        self.bad(sign_v2(apk(), DEV, attrs=lp(struct.pack("<II", 0xBEEFF00D, 3))), "v3 signature")
        self.assertEqual(self.check(sign_v2(apk(), DEV, attrs=lp(struct.pack("<II", 0x12345678, 3))))[0], "v2")

    def test_jar_changes(self):
        self.bad(sign_jar(apk(), DEV, change={"classes.dex": b"evil"}), "classes.dex does not match")
        self.bad(sign_jar(apk(), DEV, change={"extra.dex": b"evil"}), "not covered")
        raw = sign_jar(apk(), DEV)
        z = zipfile.ZipFile(io.BytesIO(raw))
        out = io.BytesIO()
        with zipfile.ZipFile(out, "w") as o:         # Signaturblock eines anderen Schlüssels über einer anderen SF
            for n in z.namelist():
                o.writestr(n, EVIL.cms(b"something else") if n.endswith(".RSA") else z.read(n))
        self.bad(out.getvalue(), "signature does not match")

    def test_garbage(self):
        self.bad(b"PK" + os.urandom(3000))
        self.bad(b"")
        good = sign_v2(apk(), DEV)
        self.bad(good[:len(good) // 2])

    def test_manifest(self):
        p = os.path.join(self.d, "x.apk")
        with open(p, "wb") as f:
            f.write(apk("org.a.b", 7, "2.5", ("x86_64",), label="Ä", sdk=26, orient=0))
        i = apkfile.read_apk(p)
        self.assertEqual((i["package"], i["version_code"], i["version"], i["label"], i["min_sdk"], i["abis"], i["landscape"], i["launchable"]),
                         ("org.a.b", 7, "2.5", "Ä", 26, ["x86_64"], True, True))


class Backend(unittest.TestCase):
    def setUp(self):
        d = self.d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        self.repo = os.path.join(d, "repo")
        os.makedirs(self.repo)
        os.makedirs(d + "/Applications")
        with open(d + "/tux-low", "w") as f:
            f.write("tux")
        os.chmod(d + "/tux-low", 0o755)
        self.packages = {}
        self.stamp = 100
        self.patches = [mock.patch.object(cloke, k, v) for k, v in {
            "HOST": "macos", "ARCH": "arm64", "HOME": d, "CACHE": d + "/cache", "STATE": d + "/state.json", "SYSTEM_STATE": d + "/none.json",
            "USER_APPS": d + "/UserApps", "OFFLINE": False, "HAVE_SSL": True, "_ANDROID": None,
            "_CAPS": {k: {"ok": True, "why": ""} for k in cloke.CAPS}}.items()]
        self.patches += [mock.patch.object(A, k, v) for k, v in {
            "C": cloke, "REPO": "file://" + self.repo, "PIN": REPO.fp, "APPS": d + "/Applications", "ROOT": d + "/root",
            "tux": lambda: d + "/tux-low", "install_runtime": lambda: None, "installed": lambda: False, "probe": lambda: (True, "")}.items()]
        for p in self.patches:
            p.start()
            self.addCleanup(p.stop)

    def put(self, data, name):
        with open(os.path.join(self.repo, name), "wb") as f:
            f.write(data)
        return {"name": "/" + name, "sha256": hashlib.sha256(data).hexdigest(), "size": len(data)}

    def add(self, pid, code, key=DEV, name="Test App", libs=(), beta=False, listed_signer=None, **kw):
        data = sign_v2(apk(pid, code, f"{code}.0", libs, **kw), key)
        p = self.packages.setdefault(pid, {"metadata": {"name": {"en-US": name}, "summary": {"en-US": "tests"}}, "versions": {}})
        v = {"file": self.put(data, f"{pid}_{code}.apk"), "manifest": {"versionCode": code, "versionName": f"{code}.0", "nativecode": list(libs),
             "usesSdk": {"minSdkVersion": 21}, "signer": {"sha256": [(listed_signer or key).fp]}}}
        if beta:
            v["releaseChannels"] = ["Beta"]
        p["versions"][str(code)] = v

    def publish(self, key=REPO, break_index=False):
        self.stamp += 1
        idx = self.put(json.dumps({"packages": self.packages}).encode(), "index-v2.json")
        if break_index:
            self.put(json.dumps({"packages": {}}).encode() + b" ", "index-v2.json")
        b = io.BytesIO()
        with zipfile.ZipFile(b, "w") as z:
            z.writestr("entry.json", json.dumps({"timestamp": self.stamp, "index": dict(idx, numPackages=len(self.packages))}))
        self.put(sign_jar(b.getvalue(), key), "entry.jar")
        shutil.rmtree(cloke.CACHE + "/fdroid-index.json", True)

    def age(self):
        """Katalog im Cache einen Tag alt machen."""
        p = cloke.cache_path("fdroid-index")
        with open(p) as f:
            d = json.load(f)
        d["time"] -= 2 * 86400
        with open(p, "w") as f:
            json.dump(d, f)

    def cloke(self, *a):
        out, errs = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(errs):
            rc = cloke.main(list(a))
        return rc, out.getvalue() + errs.getvalue()

    def test_install_list_update_remove(self):
        self.add("org.test.app", 1)
        self.publish()
        rc, out = self.cloke("install", "org.test.app", "--from", "fdroid", "-y")
        self.assertEqual(rc, 0, out)
        app = self.d + "/Applications/Test.app"
        with open(app + "/Contents/Info.plist", "rb") as f:
            i = plistlib.load(f)
        self.assertEqual((i[A.MARK], i["ClokeAndroidSigner"], i["CFBundleVersion"]), ("org.test.app", [DEV.fp], "1"))
        with open(app + "/Contents/Resources/tux-command") as f:
            c = f.read().split("\n")
        self.assertEqual(c[:4], ["-r", self.d + "/root", "/usr/lib/clokeos/android-run", app + "/Contents/Resources/org.test.app.apk"])
        self.assertTrue(os.path.exists(c[3]))
        rows = json.loads(self.cloke("list", "--json")[1])
        self.assertEqual([(r["id"], r["backend"], r["os"], r["version"]) for r in rows], [("org.test.app", "fdroid", "android", "1.0")])
        self.assertIn("up to date", self.cloke("update")[1])
        self.add("org.test.app", 2)
        self.publish()
        self.age()
        rc, out = self.cloke("update")
        self.assertEqual(rc, 0, out)
        self.assertEqual(A.bundles()["org.test.app"]["code"], 2)
        self.assertEqual(self.cloke("remove", "Test")[0], 0)
        self.assertEqual(os.listdir(self.d + "/Applications"), [])
        self.assertIn("nothing installed", self.cloke("list")[1])

    def test_untrusted_catalogs_are_refused(self):
        self.add("org.test.app", 1)
        self.publish(key=EVIL)
        rc, out = self.cloke("install", "org.test.app", "--from", "fdroid", "-y")
        self.assertNotEqual(rc, 0)
        self.assertIn("unknown key", out)
        self.publish(break_index=True)
        self.assertIn("does not match its signed checksum", self.cloke("search", "org.test.app", "--from", "fdroid")[1])
        self.publish()
        self.assertEqual(self.cloke("search", "org.test.app", "--from", "fdroid")[0], 0)
        self.stamp = 5                      # zurückgedrehter Katalog
        self.publish()
        self.age()
        self.assertIn("older than the catalog", self.cloke("search", "org.test.app", "--from", "fdroid")[1])
        self.assertEqual(os.listdir(self.d + "/Applications"), [])

    def test_changed_or_wrong_apk_is_refused(self):
        self.add("org.test.app", 1)
        self.publish()
        p = os.path.join(self.repo, "org.test.app_1.apk")
        with open(p, "ab") as f:
            f.write(b"x")
        self.assertIn("checksum mismatch", self.cloke("install", "org.test.app", "--from", "fdroid", "-y")[1])
        self.add("org.test.app", 1, key=EVIL, listed_signer=DEV)       # Hash stimmt, Unterzeichner nicht
        self.publish()
        self.age()
        self.assertIn("not the one the catalog describes", self.cloke("install", "org.test.app", "--from", "fdroid", "-y")[1])
        self.assertEqual(os.listdir(self.d + "/Applications"), [])

    def test_version_choice(self):
        self.add("org.test.app", 1, libs=("arm64-v8a",))
        self.add("org.test.app", 2, libs=("armeabi-v7a",))
        self.add("org.test.app", 3, beta=True)
        self.add("org.test.old", 1, libs=("armeabi-v7a",))
        self.publish()
        self.assertEqual(A.pick(A.index()["org.test.app"])["code"], 1)
        self.assertIn("this system needs arm64-v8a", self.cloke("install", "org.test.old", "--from", "fdroid", "-y")[1])

    def file(self, *a, **k):
        p = self.d + "/f.apk"
        with open(p, "wb") as f:
            f.write(sign_v2(apk(*a, **{x: y for x, y in k.items() if x != "key"}), k.get("key", DEV)))
        return self.cloke("install", p)

    def test_apk_file(self):
        self.assertEqual(self.file("org.f.app", 5)[0], 0)
        self.assertIn("different signing key", self.file("org.f.app", 6, key=EVIL)[1])
        self.assertIn("newer version", self.file("org.f.app", 4)[1])
        self.assertEqual(self.file("org.f.app", 6)[0], 0)
        self.assertEqual(A.bundles()["org.f.app"]["code"], 6)
        self.assertEqual(self.file("org.g.app", 1)[0], 0)             # gleicher Name, anderes Paket
        self.assertEqual(sorted(os.listdir(self.d + "/Applications")), ["Test (Android).app", "Test.app"])
        self.assertIn("nothing to open", self.file("org.h.app", 1, launcher=False)[1])
        self.assertIn("only has native code", self.file("org.h.app", 1, libs=("x86",))[1])
        self.assertEqual(self.file("org.i.app", 1, label="../../böse", orient=0)[0], 0)
        p = A.bundles()["org.i.app"]["path"]
        self.assertEqual(os.path.dirname(p), self.d + "/Applications")
        with open(p + "/Contents/Resources/tux-command") as f:
            self.assertIn("-w\n800", f.read())

    def test_not_offered_when_the_layer_does_not_run(self):
        self.add("org.test.app", 1, name="Firefox")
        self.publish()
        A.index()
        caps = {k: {"ok": k != "android", "why": "no"} for k in cloke.CAPS}
        with mock.patch.object(cloke, "have", lambda b: b in ("fdroid", "android")), mock.patch.object(cloke, "layer_available", lambda x: False):
            self.assertIn("fdroid", [p.backend for p in cloke.find("firefox")])
            with mock.patch.object(cloke, "_CAPS", caps):
                self.assertNotIn("fdroid", [p.backend for p in cloke.find("firefox")])
                self.assertEqual(cloke.find("firefox", None, "fdroid")[0].as_dict()["missing"], [cloke.CAPS["android"]])

    def test_apps_with_the_same_name_are_removed_one_by_one(self):
        self.file("org.f.app", 1)
        self.file("org.g.app", 1)
        rc, out = self.cloke("remove", "Test")
        self.assertEqual(rc, 1)
        self.assertIn("cloke remove org.g.app --from android", out)
        self.assertEqual(len(A.bundles()), 2)
        self.assertEqual(self.cloke("remove", "org.f.app", "--from", "android")[0], 0)
        self.assertEqual(list(A.bundles()), ["org.g.app"])

    def test_general_search_never_waits_for_the_catalog(self):
        self.add("org.test.app", 1, name="Notes")
        self.publish()
        with mock.patch.object(A.subprocess, "Popen") as bg:
            self.assertEqual(A.search("notes"), [])
            self.assertEqual(bg.call_args[0][0][-2:], ["cache", "refresh"])
        self.assertEqual(self.cloke("cache", "refresh")[0], 0)
        with mock.patch.object(A.subprocess, "Popen") as bg:
            self.assertEqual([r[0] for r in A.search("notes")], ["org.test.app"])
            self.assertFalse(bg.called)

    def test_file_exchanged_while_the_runtime_loads(self):
        p = self.d + "/x.apk"
        with open(p, "wb") as f:
            f.write(sign_v2(apk("org.x.app"), DEV))

        def swap():
            with open(p, "wb") as f:
                f.write(sign_v2(apk("org.x.app"), EVIL))
        with mock.patch.object(A, "install_runtime", swap):
            self.assertIn("changed during the installation", self.cloke("install", p)[1])
        self.assertEqual(os.listdir(self.d + "/Applications"), [])

    def test_search_shows_several_apps(self):
        for i, n in enumerate(("Notes", "Notes Plus", "Notesy")):
            self.add(f"org.n{i}.x", 1, name=n)
        self.publish()
        A.index()
        rows = json.loads(self.cloke("search", "notes", "--from", "fdroid", "--json")[1])
        self.assertEqual([r["name"] for r in rows], ["Notes", "Notesy", "Notes Plus"])

    def test_runtime_needs_a_writable_root(self):
        self.patches[-3].stop()       # echtes install_runtime
        try:
            with mock.patch.object(A, "writable", lambda: False), self.assertRaises(cloke.NeedRoot):
                A.install_runtime()
        finally:
            self.patches[-3].start()


class Runtime(unittest.TestCase):
    def test_two_installations_load_the_runtime_once(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        done, calls = [False], []

        def load(_):
            calls.append(1)
            time.sleep(0.3)
            done[0] = True
        with mock.patch.multiple(A, C=cloke, ROOT=d, complete=lambda: done[0], writable=lambda: True, _load_runtime=load, sync=lambda: None), \
                mock.patch.object(cloke, "OFFLINE", False), mock.patch.object(A.os, "statvfs", lambda p: mock.Mock(f_bavail=1 << 30, f_frsize=4096)), \
                contextlib.redirect_stderr(io.StringIO()):
            ts = [threading.Thread(target=A.install_runtime) for _ in range(3)]
            [t.start() for t in ts]
            [t.join() for t in ts]
        self.assertEqual(calls, [1])

    def test_incomplete_runtime_is_noticed_and_loaded_again(self):
        # apk meldet einen Fehler, die gewünschten Pakete zählen aber als installiert, nur eine Abhängigkeit fehlt
        for heals_at, tries in ((2, 2), (99, 2), (1, 1)):
            adds = []

            def run(args, tool=None, timeout=None, quiet=True):
                missing = len(adds) < heals_at
                if "--simulate" in args:
                    return (1, "ERROR: unable to select packages:\n  so:libwebkitgtk-6.0.so.4 (no such package):") if missing else (0, "OK: 1 MiB in 2 packages")
                if args[1] == "add":
                    adds.append(args)
                    return 1, ""   # auch der vollständige Lauf meldet hier einen Fehler (Skript eines Pakets)
                return 0, "android-translation-layer"
            with mock.patch.object(A, "run_root", run):
                if heals_at == 99:
                    self.assertRaises(RuntimeError, A._apk_add, A.PACKAGES)
                else:
                    A._apk_add(A.PACKAGES)
            self.assertEqual(len(adds), tries)
        with mock.patch.object(A, "run_root", lambda *a, **k: (1, "ERROR: unable to select packages:")), mock.patch.object(A, "installed", lambda: True), \
                mock.patch.object(A, "writable", lambda: True), mock.patch.object(A, "tux", lambda: "/usr/bin/tux-low"), mock.patch.object(A.os.path, "exists", lambda p: True), \
                mock.patch("builtins.open", mock.mock_open(read_data=json.dumps({"want": A.PACKAGES}))):
            self.assertFalse(A.complete())
            ok, why = A.probe()
            self.assertTrue(ok and "incomplete" in why, why)

    def test_update_never_accepts_an_incomplete_runtime(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        for heals in (True, False):
            calls = []

            def run(args, tool=None, timeout=None, quiet=True):
                calls.extend([args[1]] if "--simulate" not in args else [])
                missing = "upgrade" in calls and not (heals and "add" in calls)
                if "--simulate" in args:
                    return (1, "ERROR: unable to select packages:") if missing else (0, "OK")
                return (1 if missing else 0), "clokeos-art-ok"
            with mock.patch.multiple(A, ROOT=d, run_root=run, installed=lambda: True, writable=lambda: True, _finish=lambda: None, probe=lambda: (True, "")):
                if heals:
                    with contextlib.redirect_stdout(io.StringIO()):
                        self.assertRaisesRegex(RuntimeError, "still run", A.update_runtime)
                else:
                    with contextlib.redirect_stdout(io.StringIO()):
                        self.assertRaisesRegex(RuntimeError, "could not install", A.update_runtime)
            self.assertIn("add", calls)

    def test_a_probe_that_took_too_long_is_not_remembered_for_a_day(self):
        saved = {}
        slow = {"android": {"ok": False, "why": "ART does not run (exit -1): timed out"}}
        with mock.patch.object(cloke, "_CAPS", None), mock.patch.object(cloke, "_layer_stamp", lambda: "s"), \
                mock.patch.object(cloke, "cache_write", lambda k, v: saved.update(v)), mock.patch.object(cloke, "probe_caps", lambda *_: slow):
            cloke.caps(force=True)
            for age, again in ((60, False), (600, True)):
                cloke._CAPS = None
                with mock.patch.object(cloke, "cache_read", lambda k: (dict(saved), time.time() - age)), mock.patch.object(cloke, "probe_caps", lambda *_: {"android": {"ok": True, "why": ""}}):
                    self.assertEqual(cloke.caps()["android"]["ok"], again)

    def test_additions_go_in_front_of_the_translation_layers_classes(self):
        d, lib = tempfile.mkdtemp(), tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        self.addCleanup(shutil.rmtree, lib)
        jar = d + A.API
        os.makedirs(os.path.dirname(jar))

        def put(**files):
            with zipfile.ZipFile(jar, "w") as z:
                [z.writestr(n + ".dex", b) for n, b in files.items()]

        def ours(data):
            with open(lib + "/clokeos-api.dex", "wb") as f:
                f.write(data)

        def content():
            with zipfile.ZipFile(jar) as z:
                return {n: z.read(n) for n in z.namelist() if n.endswith(".dex")}
        with open(lib + "/clokeos-api.dex.txt", "w") as f:
            f.write("commit abc\n" + hashlib.sha256(b"atl").hexdigest() + "\n")
        with mock.patch.multiple(A, ROOT=d, LIB=lib):
            ours(b"eins")
            put(classes=b"atl")
            for _ in range(2):
                self.assertTrue(A.merge_api())
                self.assertEqual(content(), {"classes.dex": b"eins", "classes2.dex": b"atl"})
            ours(b"zwei")                       # neues ClokeOS, gleiche Laufzeit
            self.assertTrue(A.merge_api())
            self.assertEqual(content(), {"classes.dex": b"zwei", "classes2.dex": b"atl"})
            put(classes=b"neueres atl")         # `cloke update` hat ein anderes ATL geholt
            self.assertFalse(A.merge_api())
            self.assertEqual(content(), {"classes.dex": b"neueres atl"})

    def test_shipped_additions_name_the_build_they_belong_to(self):
        with open(os.path.join(ANDROID, "clokeos-api.dex"), "rb") as f:
            self.assertEqual(f.read(4), b"dex\n")
        with open(os.path.join(ANDROID, "clokeos-api.dex.txt")) as f:
            self.assertRegex(f.read(), r"(?m)^[0-9a-f]{64}$")


class Additions(unittest.TestCase):
    """Java-Seite, C-Seite und die mitgelieferte dex-Datei der ATL-Ergänzungen passen zusammen"""
    android = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "android")

    def read(self, *path, mode="r"):
        with open(os.path.join(self.android, *path), mode) as f:
            return f.read()

    def test_native_methods(self):
        natives = set(re.findall(r"static native [\w\[\]]+ (\w+)\(", self.read("api", "src", "android", "atl", "ClokeNative.java")))
        c = set(re.findall(r"Java_android_atl_ClokeNative_(\w+)\(JNI", self.read("atl-native.c") + self.read("atl-window.c")))
        self.assertTrue(natives)
        self.assertEqual(natives - c, set())

    def test_dex(self):
        spec = importlib.util.spec_from_file_location("missing", os.path.join(self.android, "api", "missing.py"))
        missing = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(missing)
        dex = self.read("clokeos-api.dex", mode="rb")
        classes, _ = missing.dex(dex)
        natives = set(re.findall(r"static native [\w\[\]]+ (\w+)\(", self.read("api", "src", "android", "atl", "ClokeNative.java")))
        self.assertEqual({m.split("(")[0] for m in classes["Landroid/atl/ClokeNative;"][1]} & natives, natives)
        # Mit d8 --min-api unter 24 verschwänden die Standardmethoden, und ATLs eigene IBinder-Klassen fielen um
        self.assertIn("isBinderAlive()Z", classes["Landroid/os/IBinder;"][1])
        self.assertIn("enqueue(Landroid/app/DownloadManager$Request;)J", classes["Landroid/app/DownloadManager;"][1])


if __name__ == "__main__":
    unittest.main()
